import Foundation
import os

/// Static names only. Never send targets, queries, paths or log messages to signposts.
public enum ConsoleTrace {
    #if CONSOLE_BENCHMARK
    // Restrict replay telemetry to static stage names and numeric counters.
    public static func sample(_ stage: StaticString, _ value: UInt64, _ count: Int = 0) {
        print("sample", DispatchTime.now().uptimeNanoseconds, stage, value, count)
    }
    #endif

    private static let log = OSLog(subsystem: "DevBar", category: "Console")
    public static func event(_ name: StaticString) {
        os_signpost(.event, log: log, name: name)
        #if CONSOLE_BENCHMARK
        print("stage", DispatchTime.now().uptimeNanoseconds, name)
        #endif
    }
}
