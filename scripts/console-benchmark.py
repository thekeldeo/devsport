"""Run from the repository root with a CONSOLE_BENCHMARK release executable."""
import argparse
import csv
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("binaries", nargs="*", default=[".build/release/DevBarApp"])
parser.add_argument("--trials", type=int, default=10)
args = parser.parse_args()
paired = len(args.binaries) > 1
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["mode", "load", "trial", "first_ms", "input_ms", "response_ms", "fresh_ms", "max_gap_ms", "layout_ms", "layouts", "map_ms", "first_log_ms", "post_gap_ms", "retries"] + (["binary"] if paired else []))
for trial in range(1, args.trials + 1):
    for mode in ("first", "reopen", "ordinary", "target"):
        for load in ("idle", "busy"):
            order = list(enumerate(args.binaries))
            for index, binary in order if trial % 2 else reversed(order):
                # Exclude launches in which a preparatory refresh leaked across Trial.
                for attempt in range(3):
                    trace = subprocess.check_output(
                        [binary, mode, load], text=True, timeout=20
                    ).splitlines()
                    events = {}
                    post_gap = None
                    for line in trace:
                        if line.startswith("stage "):
                            _, stamp, name = line.split()
                            if name == "Trial":
                                events.clear()
                            events.setdefault(name, []).append(int(stamp) / 1e6)
                        elif line.startswith("postWorst "):
                            post_gap = float(line.split()[1])
                        elif line.startswith("worst "):
                            gap = float(line.split()[1])
                    if ("MapBegin" in events and "ScanBegin" in events
                            and events["ScanBegin"][0] < events["MapBegin"][0] < events["MapEnd"][0]
                            and events["Publish"][0] <= events["FreshDisplay"][0]):
                        break
                else:
                    raise RuntimeError("No complete refresh trace")
                origin = events["Trial"][0]
                times = [events[k][0] - origin for k in ("FirstDisplay", "InputDisplay", "FreshDisplay")]
                times.insert(2, events["InputDisplay"][0] - events["Input"][0])
                assert events["InputUpdate"][0] <= events["InputDisplay"][0]
                assert events["Publish"][0] <= events["FreshDisplay"][0]
                layout = sum(end - begin for begin, end in zip(events["LayoutBegin"], events["LayoutEnd"]))
                mapping = events["MapEnd"][0] - events["MapBegin"][0]
                log = round(events["FirstLogDraw"][0] - origin, 3) if "FirstLogDraw" in events else None
                writer.writerow([mode, load, trial] + [round(t, 3) for t in (*times, gap, layout, len(events["LayoutBegin"]), mapping)] + [log, round(post_gap, 3) if post_gap is not None else None, attempt] + ([index] if paired else []))
                sys.stdout.flush()
