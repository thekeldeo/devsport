import CoreServices
import Foundation
import Testing
@testable import DevBarCore

@Test func standardQuitResolvesToDesktopOnly() {
    #expect(AppQuitPolicy.resolve(explicitFullQuit: false, isSystemTermination: false) == .quitDesktopOnly)

    let policy = AppQuitPolicy()
    #expect(policy.resolve() == .quitDesktopOnly)
    #expect(policy.resolve(quitReason: nil) == .quitDesktopOnly)
}

@Test func explicitFullQuitResolvesToTerminateApplication() {
    #expect(AppQuitPolicy.resolve(explicitFullQuit: true, isSystemTermination: false) == .terminateApplication)

    var policy = AppQuitPolicy()
    policy.requestExplicitFullQuit()
    #expect(policy.isExplicitFullQuitRequested)
    #expect(policy.resolve() == .terminateApplication)
}

@Test func canceledExplicitFullQuitResetsToDesktopOnlyForSubsequentStandardQuit() {
    var policy = AppQuitPolicy()
    policy.requestExplicitFullQuit()
    #expect(policy.resolve() == .terminateApplication)

    policy.cancelExplicitFullQuit()
    #expect(!policy.isExplicitFullQuitRequested)
    #expect(policy.resolve() == .quitDesktopOnly)
}

@Test func systemLogoutRestartShutdownAndPowerOffResolveToTerminateApplication() {
    #expect(AppQuitPolicy.resolve(explicitFullQuit: false, isSystemTermination: true) == .terminateApplication)
    #expect(AppQuitPolicy.resolve(explicitFullQuit: true, isSystemTermination: true) == .terminateApplication)

    let policy = AppQuitPolicy()
    let systemReasons: [OSType] = [
        OSType(kAELogOut),
        OSType(kAEReallyLogOut),
        OSType(kAERestart),
        OSType(kAEShutDown),
        OSType(kAEQuitAll),
    ]
    for reason in systemReasons {
        #expect(AppQuitPolicy.isSystemTermination(quitReason: reason))
        #expect(policy.resolve(quitReason: reason) == .terminateApplication)
    }

    var powerOffPolicy = AppQuitPolicy()
    powerOffPolicy.markSystemTermination()
    #expect(powerOffPolicy.isSystemTerminationRequested)
    #expect(powerOffPolicy.resolve() == .terminateApplication)
}

@Test func appleEventQuitReasonExtractionHandlesPresentAndMissingDescriptor() {
    let emptyEvent = NSAppleEventDescriptor.appleEvent(
        withEventClass: AEEventClass(kCoreEventClass),
        eventID: AEEventID(kAEQuitApplication),
        targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID)
    )
    #expect(AppQuitPolicy.quitReason(from: nil) == nil)
    #expect(AppQuitPolicy.quitReason(from: emptyEvent) == nil)

    let logoutEvent = NSAppleEventDescriptor.appleEvent(
        withEventClass: AEEventClass(kCoreEventClass),
        eventID: AEEventID(kAEQuitApplication),
        targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID)
    )
    logoutEvent.setParam(
        NSAppleEventDescriptor(enumCode: OSType(kAEReallyLogOut)),
        forKeyword: AEKeyword(kAEQuitReason)
    )
    let extractedReason = AppQuitPolicy.quitReason(from: logoutEvent)
    #expect(extractedReason == OSType(kAEReallyLogOut))

    let policy = AppQuitPolicy()
    #expect(policy.resolve(quitReason: extractedReason) == .terminateApplication)
}

@Test func wholeAppQuitShortcutMatchesOnlyCmdShiftQ() {
    #expect(
        AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: "q",
            commandPressed: true,
            shiftPressed: true
        )
    )
    #expect(
        AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: "Q",
            commandPressed: true,
            shiftPressed: true
        )
    )

    // Standard Cmd+Q must not match whole-app quit shortcut
    #expect(
        !AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: "q",
            commandPressed: true,
            shiftPressed: false
        )
    )
    // Extra modifiers (e.g. macOS immediate logout Cmd+Option+Shift+Q) must not match
    #expect(
        !AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: "q",
            commandPressed: true,
            shiftPressed: true,
            optionPressed: true
        )
    )
    #expect(
        !AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: "q",
            commandPressed: true,
            shiftPressed: true,
            controlPressed: true
        )
    )
    // Other keys must not match
    #expect(
        !AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: "w",
            commandPressed: true,
            shiftPressed: true
        )
    )
    #expect(
        !AppQuitPolicy.isWholeAppQuitShortcut(
            charactersIgnoringModifiers: nil,
            commandPressed: true,
            shiftPressed: true
        )
    )
}

@Test func menuBarClickActionRoutesLeftClickToPopoverAndRightOrControlClickToContextMenu() {
    #expect(
        AppQuitPolicy.menuBarClickAction(isRightClick: false, isControlPressed: false) == .togglePopover
    )
    #expect(
        AppQuitPolicy.menuBarClickAction(isRightClick: true, isControlPressed: false) == .showContextMenu
    )
    #expect(
        AppQuitPolicy.menuBarClickAction(isRightClick: false, isControlPressed: true) == .showContextMenu
    )
    #expect(
        AppQuitPolicy.menuBarClickAction(isRightClick: true, isControlPressed: true) == .showContextMenu
    )
}
