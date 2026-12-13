"""Run with python3 scripts/test-live-console-benchmark.py."""
import pathlib
import runpy
import unittest

analyze = runpy.run_path(str(pathlib.Path(__file__).with_name("live-console-benchmark.py")))["analyze"]

TRACE = """stage 100000 Replay
sample 110000 Emit 55000 50000
sample 120000 Accept 55000 50000
stage 130000 ProducerDone
stage 500000000 BlockEnd
sample 510000000 Display 55000 123
sample 600000000 Final 55000 5000"""


STRESS = """stage 100000 Replay
sample 110000 Emit 10001 1
sample 120000 Accept 10001 1
stage 200000 StreamBegin
sample 201000 Queued 0 0
sample 210000 Emit 10002 1
sample 220000 Emit 10003 1
sample 230000 Accept 18002 1
sample 240000 Emit 10004 1
sample 250000 Accept 18003 1
sample 260000 Emit 10010 6
sample 270000 Accept 18009 6
sample 280000 CopyBytes 100 0
stage 290000 ProducerDone
sample 300000 Display 18009 0
sample 320000 Final 18009 10000"""


class ReplayChecks(unittest.TestCase):
    def test_reopen(self):
        data = analyze(STRESS, "stress", 4, 1, 10)
        self.assertEqual(data["live_acceptances"], 9)
        self.assertEqual(data["replayed_records"], 8000)
        self.assertEqual(data["emitted_without_live_ack_at_reopen"], 1)

    def test_incorrect_replay(self):
        for trace in (STRESS.replace("18002", "18003"), STRESS.replace("StreamBegin", "NotReopened"),
                      STRESS.replace("240000 Emit", "240000 Unexpected"),
                      STRESS.replace("18009 10000", "18009 -1")):
            with self.assertRaises(ValueError):
                analyze(trace, "stress", 4, 1, 10)

    def check_trace(self, trace):
        return analyze(trace, "burst", 1, 50000, 1)

    def test_display_rates(self):
        cadence = runpy.run_path(str(pathlib.Path(__file__).with_name("live-console-benchmark.py")))["cadence"]
        for hz in (60, 120):
            trace = [(i * 1000 / hz, i) for i in range(240)]
            self.assertAlmostEqual(cadence(trace, hz)["fps"], hz)
            self.assertEqual(cadence(trace, hz)["miss_pct"], 0)
            pinned = trace + [(i * 1000 / hz, 239) for i in range(240, 400)]
            self.assertEqual(cadence(pinned, hz)["moving_intervals"], 239)
            self.assertEqual(cadence(pinned, hz)["scroll_samples"], 400)
            self.assertAlmostEqual(cadence(pinned, hz)["moving_span_ms"], 239 * 1000 / hz)
            self.assertEqual(cadence(trace[::3], hz)["miss_pct"], 100)
            self.assertEqual(cadence(trace[::2], hz)["single_miss_pct"], 100)

    def test_resource_window(self):
        summarize = runpy.run_path(str(pathlib.Path(__file__).with_name("live-console-benchmark.py")))["summarize_resources"]
        data = [dict(time_ms=time, cpu_ms=time/2, interrupt_wakeups=time/10,
                     idle_wakeups=time/100, footprint_kb=time) for time in (0, 500, 1000, 1500, 2000)]
        self.assertEqual(summarize(data, 500, 1), {
            "process_cpu_pct": 50, "interrupt_wakeups_per_s": 100,
            "idle_wakeups_per_s": 10, "peak_footprint_kb": 1500
        })
        self.assertEqual(summarize([], 0, 1), {})

    def test_catchup(self):
        self.assertEqual(self.check_trace(TRACE)["catchup_ms"], 10)

    def test_incomplete(self):
        with self.assertRaisesRegex(ValueError, "Final"):
            self.check_trace(TRACE.rsplit("\n", 1)[0])

    def test_gap(self):
        with self.assertRaisesRegex(ValueError, "missing lines"):
            self.check_trace(TRACE.replace("Accept 55000 50000", "Accept 55000 49999"))

    def test_rate(self):
        with self.assertRaisesRegex(ValueError, "producer missed"):
            self.check_trace(TRACE.replace("130000 ProducerDone", "2000000000 ProducerDone"))

    def test_wrong_suffix(self):
        with self.assertRaisesRegex(ValueError, "wrong suffix"):
            self.check_trace(TRACE.replace("Final 55000 5000", "Final 55000 -1"))


if __name__ == "__main__":
    unittest.main()
