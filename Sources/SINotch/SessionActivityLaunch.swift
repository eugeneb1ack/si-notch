import AppKit
import Carbon

/// Only a regular open of an accessory app may request the foreground for
/// ActivityKit. Explicitly hidden, login, service and update launches stay
/// background. LaunchServices presents a cold `open -g` without `-j` as the
/// same plain open Apple event; there is no public flag separating those two.
enum SessionActivityLaunch: String, Equatable {
    case ordinaryOpen, hidden, login, service, restore, update, other

    static let backgroundRelaunchArgument = "--background-relaunch"

    static func source(event: NSAppleEventDescriptor?, isDefault: Bool, hidden: Bool,
                       arguments: [String]) -> Self {
        if arguments.contains(backgroundRelaunchArgument) { return .update }
        if hidden { return .hidden }
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) else { return .other }
        if event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil { return .login }
        if event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsServiceItem)) != nil { return .service }
        if let restore = event.paramDescriptor(forKeyword: AEKeyword(keyAERestoreAppState)),
           restore.enumCodeValue == OSType(kAEYes) || restore.booleanValue { return .restore }
        return isDefault ? .ordinaryOpen : .other
    }

    /// On an already-running app LaunchServices supplies a public indication
    /// of whether the reopen is associated with foreground activation.
    static func expectsForegroundOnReopen(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEReopenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(kAEApplicationActivationExpected))?.booleanValue == true
    }
}
