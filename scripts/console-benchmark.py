"""Run from the repository root with a CONSOLE_BENCHMARK release executable."""
import csv
import subprocess
import sys

writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["mode", "load", "trial", "first_ms", "input_ms", "response_ms", "fresh_ms", "max_gap_ms", "layout_ms", "layouts", "map_ms"])
for trial in range(1, 11):
    for mode in ("first", "reopen", "target"):
        for load in ("idle", "busy"):
            # Exclude launches in which a preparatory refresh leaked across Trial.
            for attempt in range(3):
                trace = subprocess.check_output(
                    [".build/release/DevBarApp", mode, load], text=True, timeout=20
                ).splitlines()
                events = {}
                for line in trace:
                    if line.startswith("stage "):
                        _, stamp, name = line.split()
                        if name == "Trial":
                            events.clear()
                        events.setdefault(name, []).append(int(stamp) / 1e6)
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
            writer.writerow([mode, load, trial] + [round(t, 3) for t in (*times, gap, layout, len(events["LayoutBegin"]), mapping)])
            sys.stdout.flush()
