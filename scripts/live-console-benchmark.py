"""Release console replay. Pass one executable for baseline or two for paired trials."""
import argparse
import bisect
import collections
import json
import math
import pathlib
import os
import statistics
import subprocess
import time


def require(value, message):
    if not value:
        raise ValueError(message)


def percentiles(label, values):
    require(values, f"missing {label}")
    values = sorted(values)
    return {f"{label}_p{p}": values[math.ceil(len(values) * p / 100) - 1] for p in (50, 95, 99)}


def cadence(samples, hz):
    movements = [samples[0]] if samples else []
    for sample in samples[1:]:
        if sample[1] != movements[-1][1]:
            movements.append(sample)
    require(len(movements) > 2, "no movement")
    intervals = [b[0]-a[0] for a,b in zip(movements, movements[1:])]
    return {"moving_intervals": len(intervals),
            "moving_span_ms": movements[-1][0]-movements[0][0],
            "scroll_samples": len(samples),
            "fps": 1000/statistics.mean(intervals),
            "single_miss_pct": 100 * sum(d > 1500/hz for d in intervals) / len(intervals),
            "miss_pct": 100 * sum(d > 2004/hz for d in intervals) / len(intervals),
            "worst_gap_ms": max(intervals), **percentiles("scroll_ms", intervals)}


def stress_sequence(stages, start, cap, sources, seconds):
    """Account for verified per-source replay each time the window reopens."""
    restarts = [t for t, in stages["StreamBegin"] if t >= start]
    require(len(restarts) == seconds // 10, "wrong reopen count")
    # StreamBegin is an intent on the main actor. The old subscriber can
    # still accept a write before the service publishes its empty revision.
    resets = [t for t,seq,count in stages["Queued"] if t >= start and seq == count == 0]
    require(len(resets) == len(restarts), "missing or duplicate reset")
    require(all(a <= b for a,b in zip(restarts, resets)), "reset before reopen")
    emits = [(t,n) for t,_,n in stages["Emit"] if t >= start]
    emitted = 0
    accepted = 0
    previous = cap
    seed = sources * 2000
    epoch = 0
    for time_ms, sequence, count in stages["Accept"]:
        if time_ms < start:
            continue
        # The harness awaits each write. Each uninterrupted write has exactly
        # one corresponding acceptance before the next write can start.
        first = emitted
        while emitted < len(emits) and emits[emitted][0] <= time_ms:
            emitted += 1
        require(first < emitted and emits[emitted-1][1] == count, "unmatched acceptance")
        if epoch < len(resets) and resets[epoch] <= time_ms:
            previous += seed
            epoch += 1
        else:
            require(emitted == first + 1, "missing live write outside reopen")
        require(sequence == previous + count and count > 0, "wrong replay or live sequence")
        accepted += count
        previous = sequence
    require(epoch == len(restarts) and emitted == len(emits), "incomplete stress stream")
    return previous, {"reopens": epoch, "replayed_records": epoch*seed,
                      "live_acceptances": accepted,
                      "emitted_without_live_ack_at_reopen": sum(n for _,n in emits)-accepted}


def analyze(trace, case, sources, rate, seconds, hz=None):
    stages = collections.defaultdict(list)
    for line in trace.splitlines():
        if line.startswith(("sample ", "stage ")):
            kind, stamp, name, *fields = line.split()
            require(len(fields) == (2 if kind == "sample" else 0), "malformed trace")
            stages[name].append((int(stamp) / 1e6, *map(int, fields)))
    def one(name):
        require(len(stages[name]) == 1, f"missing or duplicate {name}")
        return stages[name][0]
    start = one("Replay")[0]
    stats = {}
    if hz:
        _, request, maximum = one("Screen")
        require(request == hz, "different rate")
        cal = cadence(stages["Calibration"], hz)
        stats.update(screen_max=maximum, requested=hz, calibration_fps=cal["fps"],
                     verified=abs(cal["fps"]/hz - 1) < 0.1)
    if case == "search":
        require(one("WarmEnd")[1] == 10001500, "wrong navigation checksum")
        require([r[1] for r in stages["Result"]] == [0, 1, 20000], "wrong query counts")
        require(one("Filter")[1] == one("Expanded")[1] == 1, "filter/expansion error")
        return {**stats, "navigation_ms": one("WarmEnd")[0]-one("WarmBegin")[0],
                **percentiles("search_ms", [b[0]-a[0] for a,b in zip(stages["Edit"], stages["Result"], strict=True)])}
    cap = 5000 if sources == 1 else 10000
    expected = cap + rate * seconds
    for stage in (("Emit",) if case == "stress" else ("Emit", "Accept")):
        previous = cap
        for t, seq, count in stages[stage]:
            if t >= start:
                require(seq == previous + count and count > 0, "missing lines")
                previous = seq
        require(previous == expected, f"incomplete {stage}")
    if case == "stress":
        expected, counts = stress_sequence(stages, start, cap, sources, seconds)
        stats.update(counts)
    # The executable checks every retained message ordinal before reporting cap.
    require(one("Final")[1:] == (expected, cap), "wrong suffix")
    elapsed = one("ProducerDone")[0] - start
    require(0 < elapsed <= seconds * 1010, "producer missed rate by over 1%")
    displays = stages["Display"]
    require(displays and displays[-1][1] == expected, "missing final display")
    stats["achieved_lps"] = rate * seconds * 1000 / elapsed
    if stages["MainCPU"]:
        cpu = one("MainCPU")[1] / 1e6
        stats["main_cpu_ms"] = cpu
        if case != "stress":
            stats["main_cpu_ms_per_mb"] = cpu / (rate * seconds * 160 / 1e6)
    if stages["Rows"]:
        _, stats["rows_configured"], stats["height_queries"] = one("Rows")
    if case == "burst":
        after = max(one("BlockEnd")[0], stages["Accept"][-1][0])
        stats["catchup_ms"] = next(t for t,s,_ in displays if s >= expected) - after
        return stats
    if case == "stress":
        require(len(stages["CopyBytes"]) == seconds // 10, "incomplete stress")
        return stats
    require(len(stages["Input"]) == len(stages["InputDisplay"]) == 11, "missing input")
    stats.update(percentiles("typing_ms", [b[0]-a[0] for a,b in zip(stages["Input"], stages["InputDisplay"])]))
    scroll = stages["Scroll"]
    stats.update(cadence(scroll, hz or 60))
    # The oldest retained row can be reached earlier by an anchored reader.
    # Also publish a fixed shared interval without changing full-run gates.
    prefix = [row for row in scroll if row[0] < one("Pause")[0] + 4000]
    if len({row[1] for row in prefix}) > 2:
        stats.update({"first4s_" + key: value for key, value in cadence(prefix, hz or 60).items()})
    stats.update(percentiles("callback_ms", [b[0]-a[0] for a,b in zip(displays, displays[1:])]))
    emitted = [t for t,_,_ in stages["Emit"]]
    drawn = [s for _,s,_ in displays]
    delays = []
    for offset in range(50, seconds * 1000, 50):
        stamp = start + offset
        if one("Pause")[0] <= stamp < one("Resume")[0]:
            continue
        i = bisect.bisect_right(emitted, stamp) - 1
        if i >= 0:
            j = bisect.bisect_left(drawn, stages["Emit"][i][1])
            delays.append(displays[j][0] - emitted[i])
    stats.update(percentiles("display_proxy_ms", delays))
    return stats


def resource_sampler():
    """Read macOS rusage_info_v2 counters for the benchmark child only."""
    import ctypes
    import sys
    if sys.platform != "darwin":
        return lambda pid: None
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    scale = (ctypes.c_uint32 * 2)()
    if ctypes.CDLL(None).mach_timebase_info(ctypes.byref(scale)) != 0:
        raise RuntimeError("mach_timebase_info failed")
    ms_per_tick = scale[0] / scale[1] / 1e6
    # Two 64-bit words for the UUID followed by 18 UInt64 counters.
    raw = (ctypes.c_uint64 * 20)()
    def sample(pid):
        if lib.proc_pid_rusage(pid, 2, ctypes.byref(raw)) != 0:
            return None
        return {"time_ms": time.monotonic_ns()/1e6, "cpu_ms": (raw[2]+raw[3])*ms_per_tick,
                "idle_wakeups": raw[4], "interrupt_wakeups": raw[5],
                "rss_kb": raw[8]//1024, "footprint_kb": raw[9]//1024}
    return sample


def summarize_resources(samples, origin, duration):
    active = [row for row in samples if origin <= row["time_ms"] <= origin + duration*1000]
    if len(active) < 2:
        return {}
    delta = {key: active[-1][key] - active[0][key] for key in active[0]}
    return {"process_cpu_pct": 100*delta["cpu_ms"]/delta["time_ms"],
            "interrupt_wakeups_per_s": 1000*delta["interrupt_wakeups"]/delta["time_ms"],
            "idle_wakeups_per_s": 1000*delta["idle_wakeups"]/delta["time_ms"],
            "peak_footprint_kb": max(row["footprint_kb"] for row in active)}


def run(binary, directory, case, sources, rate, seconds, hz):
    path = directory.with_suffix(".trace")
    sample = resource_sampler()
    resources = []
    rss = []
    with path.open("w") as output:
        with subprocess.Popen([binary, "live", str(sources), str(rate), str(seconds), case], stdout=output, env=dict(os.environ, REPLAY_HZ=str(hz))) as proc:
            deadline = time.monotonic() + seconds + 600
            try:
                while proc.poll() is None:
                    require(time.monotonic() < deadline, "timeout")
                    row = sample(proc.pid)
                    if row:
                        resources.append(row)
                        if case == "stress":
                            rss.append((row["time_ms"], row["rss_kb"]))
                    elif case == "stress":
                        data = subprocess.run(["ps", "-o", "rss=", "-p", str(proc.pid)], text=True, capture_output=True)
                        if data.stdout.strip():
                            rss.append((time.monotonic_ns()/1e6, int(data.stdout)))
                    time.sleep(1 if case == "stress" else 0.1)
            finally:
                if proc.poll() is None:
                    proc.kill()
            require(proc.wait() == 0, "benchmark failed")
    if resources:
        directory.with_suffix(".resources").write_text(json.dumps(resources))
    if rss:
        directory.with_suffix(".rss").write_text(json.dumps(rss))
    return summarize_run(directory, case, sources, rate, seconds, hz)


def summarize_run(directory, case, sources, rate, seconds, hz):
    trace = directory.with_suffix(".trace").read_text()
    def samples(ext):
        path = directory.with_suffix(ext)
        return json.loads(path.read_text()) if path.exists() else []
    resources, rss = samples(".resources"), samples(".rss")
    stats = analyze(trace, case, sources, rate, seconds, hz)
    origin = next(int(x.split()[1])/1e6 for x in trace.splitlines() if x.endswith(" Replay"))
    if case in ("stress", "live", "ramp"):
        stats.update(summarize_resources(resources, origin, seconds))
    if rss:
        medians = [statistics.median(v for t,v in rss if 0 <= origin + m * 60000 - t < 60000) for m in (3, 10)]
        stats.update(peak_kb=max(v for t,v in rss), growth_pct=100*(medians[1]/medians[0]-1))
    return stats


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=pathlib.Path)
    parser.add_argument("binaries", nargs="+")
    parser.add_argument("--hz", choices=(60,120), type=int, required=True)
    parser.add_argument("--trials", type=int, default=10)
    parser.add_argument("--first-trial", type=int, default=0,
                        help="Zero-based trial offset when splitting alternating pairs across sessions")
    parser.add_argument("--cases", nargs="+", default=["live","search","burst","ramp","stress"])
    parser.add_argument("--sources", nargs="+", type=int, choices=(1,4), default=(1,4))
    parser.add_argument("--rates", nargs="+", type=int)
    args = parser.parse_args()
    if args.trials < 1 or args.first_trial < 0:
        parser.error("trials must be positive and first-trial nonnegative")
    args.output.mkdir(parents=True, exist_ok=False)
    workloads = [("live",s,r,60) for s in (1,4) for r in (200,2000)]
    workloads += [("search",4,200,1), ("burst",1,50000,1), ("stress",4,2000,600)]
    workloads += [("ramp",4,r,30) for r in (2000,5000,10000,20000,50000)]
    for case,s,r,d in workloads:
        if case not in args.cases or s not in args.sources or (args.rates and r not in args.rates):
            continue
        name = f"{args.hz}Hz-{case}-{s}-{r}"
        trials = []
        for trial in range(args.first_trial, args.first_trial + args.trials):
            results = {}
            order = list(enumerate(args.binaries))
            for index,binary in order[::-1] if trial % 2 else order:
                stats = run(binary, args.output / f"{name}-{trial}-{index}", case,s,r,d,args.hz)
                results[index] = stats
                print(name,trial,index,json.dumps(stats),flush=True)
            trials.append(results)
            # Preserve validated pairs even if a later extended run is interrupted.
            report = {"first_trial": args.first_trial, "trials": trials}
            if len(args.binaries) == 2 and all(t[i]["verified"] for t in trials for i in t):
                report["paired_baseline_over_candidate"] = {
                    key: statistics.median(t[0][key]/t[1][key] for t in trials)
                    for key in trials[0][0]
                    if "_ms" in key and all(t[1].get(key, 0) > 0 for t in trials)
                }
            (args.output / f"{name}.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
