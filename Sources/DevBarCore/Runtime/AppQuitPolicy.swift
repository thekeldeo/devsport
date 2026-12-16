import CoreServices
import Foundation

public enum AppQuitDisposition: Equatable, Sendable {
    case quitDesktopOnly
    case terminateApplication
}

public enum MenuBarClickAction: Equatable, Sendable {
    case togglePopover
    case showContextMenu
}

public struct AppQuitPolicy: Equatable, Sendable {
    public private(set) var isExplicitFullQuitRequested: Bool
    public private(set) var isSystemTerminationRequested: Bool

    public init(
        isExplicitFullQuitRequested: Bool = false,
        isSystemTerminationRequested: Bool = false
    ) {
        self.isExplicitFullQuitRequested = isExplicitFullQuitRequested
        self.isSystemTerminationRequested = isSystemTerminationRequested
    }

    public mutating func requestExplicitFullQuit() {
        isExplicitFullQuitRequested = true
    }

    public mutating func cancelExplicitFullQuit() {
        isExplicitFullQuitRequested = false
    }

    public mutating func markSystemTermination() {
        isSystemTerminationRequested = true
    }

    public func resolve(quitReason: OSType? = nil) -> AppQuitDisposition {
        let systemTermination = Self.isSystemTermination(
            quitReason: quitReason,
            willPowerOff: isSystemTerminationRequested
        )
        return Self.resolve(
            explicitFullQuit: isExplicitFullQuitRequested,
            isSystemTermination: systemTermination
        )
    }

    public static func resolve(
        explicitFullQuit: Bool,
        isSystemTermination: Bool
    ) -> AppQuitDisposition {
        if explicitFullQuit || isSystemTermination {
            return .terminateApplication
        }
        return .quitDesktopOnly
    }

    public static func isSystemTermination(
        quitReason: OSType?,
        willPowerOff: Bool = false
    ) -> Bool {
        if willPowerOff {
            return true
        }
        guard let quitReason else {
            return false
        }
        return systemTerminationQuitReasons.contains(quitReason)
    }

    public static func quitReason(from appleEvent: NSAppleEventDescriptor?) -> OSType? {
        guard let appleEvent,
              let descriptor = appleEvent.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason))
        else {
            return nil
        }
        let enumCode = descriptor.enumCodeValue
        if enumCode != 0 {
            return enumCode
        }
        let typeCode = descriptor.typeCodeValue
        return typeCode != 0 ? typeCode : nil
    }

    public static func isWholeAppQuitShortcut(
        charactersIgnoringModifiers: String?,
        commandPressed: Bool,
        shiftPressed: Bool,
        optionPressed: Bool = false,
        controlPressed: Bool = false
    ) -> Bool {
        commandPressed
            && shiftPressed
            && !optionPressed
            && !controlPressed
            && charactersIgnoringModifiers?.lowercased() == "q"
    }

    public static func menuBarClickAction(
        isRightClick: Bool,
        isControlPressed: Bool
    ) -> MenuBarClickAction {
        (isRightClick || isControlPressed) ? .showContextMenu : .togglePopover
    }

    private static let systemTerminationQuitReasons: Set<OSType> = [
        OSType(kAELogOut),
        OSType(kAEReallyLogOut),
        OSType(kAERestart),
        OSType(kAEShutDown),
        OSType(kAEQuitAll),
    ]
}
