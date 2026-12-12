import AppKit
import Carbon
import XCTest
@testable import SINotch

final class SessionActivityLaunchTests: XCTestCase {
    private func event(_ id: UInt32, eventClass: UInt32 = AEEventClass(kCoreEventClass)) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: eventClass, eventID: id, targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    func testDefaultOpenNeedsDocumentedStartupEvent() {
        let ordinary = event(AEEventID(kAEOpenApplication))
        XCTAssertEqual(SessionActivityLaunch.source(event: ordinary, isDefault: true, hidden: false, arguments: []), .ordinaryOpen)
        XCTAssertEqual(SessionActivityLaunch.source(event: ordinary, isDefault: false, hidden: false, arguments: []), .other)
        XCTAssertEqual(SessionActivityLaunch.source(event: ordinary, isDefault: true, hidden: true, arguments: []), .hidden)
        XCTAssertEqual(SessionActivityLaunch.source(event: nil, isDefault: true, hidden: false, arguments: []), .other)
        let unrelated = event(AEEventID(kAEOpenApplication), eventClass: 0)
        XCTAssertEqual(SessionActivityLaunch.source(event: unrelated, isDefault: true, hidden: false, arguments: []), .other)
    }

    func testLoginServiceAndRestoreNeverLookInteractive() {
        for (flag, descriptor, expected) in [
            (AEKeyword(keyAELaunchedAsLogInItem), NSAppleEventDescriptor(boolean: true), SessionActivityLaunch.login),
            (AEKeyword(keyAELaunchedAsServiceItem), NSAppleEventDescriptor(boolean: true), .service),
            (AEKeyword(keyAERestoreAppState), NSAppleEventDescriptor(enumCode: OSType(kAEYes)), .restore)
        ] {
            let launch = event(AEEventID(kAEOpenApplication))
            launch.setParam(descriptor, forKeyword: flag)
            XCTAssertEqual(SessionActivityLaunch.source(event: launch, isDefault: true, hidden: false, arguments: []), expected)
        }
        let suppressedRestore = event(AEEventID(kAEOpenApplication))
        suppressedRestore.setParam(NSAppleEventDescriptor(enumCode: OSType(kAENo)), forKeyword: AEKeyword(keyAERestoreAppState))
        XCTAssertEqual(SessionActivityLaunch.source(event: suppressedRestore, isDefault: true, hidden: false, arguments: []), .ordinaryOpen)
    }

    func testUpdateUsesBackgroundLaunchOptionAndFlag() {
        let arguments = UpdateInstaller.backgroundRelaunchArguments(for: URL(fileURLWithPath: "/Applications/SI Notch.app"))
        XCTAssertEqual(arguments, ["-n", "-g", "/Applications/SI Notch.app", "--args", "--background-relaunch"])
        XCTAssertEqual(SessionActivityLaunch.source(event: event(AEEventID(kAEOpenApplication)),
            isDefault: true, hidden: false, arguments: Array(arguments.suffix(1))), .update)
    }

    func testRunningAccessoryReopenRequiresPublicForegroundParameter() {
        let reopen = event(AEEventID(kAEReopenApplication))
        XCTAssertFalse(SessionActivityLaunch.expectsForegroundOnReopen(reopen))
        reopen.setParam(NSAppleEventDescriptor(boolean: false), forKeyword: AEKeyword(kAEApplicationActivationExpected))
        XCTAssertFalse(SessionActivityLaunch.expectsForegroundOnReopen(reopen))
        reopen.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: AEKeyword(kAEApplicationActivationExpected))
        XCTAssertTrue(SessionActivityLaunch.expectsForegroundOnReopen(reopen))
        let initialOpen = event(AEEventID(kAEOpenApplication))
        initialOpen.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: AEKeyword(kAEApplicationActivationExpected))
        XCTAssertFalse(SessionActivityLaunch.expectsForegroundOnReopen(initialOpen))
    }
}
