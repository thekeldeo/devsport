import Foundation
import os

/// Static names only. Never send targets, queries, paths or log messages to signposts.
public enum ConsoleTrace {
    private static let log = OSLog(subsystem: "DevBar", category: "Console")
    public static func event(_ name: StaticString) {
        os_signpost(.event, log: log, name: name)
        #if CONSOLE_BENCHMARK
        print("stage", DispatchTime.now().uptimeNanoseconds, name)
        #endif
    }
}
