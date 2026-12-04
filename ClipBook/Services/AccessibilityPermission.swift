import AppKit
import ApplicationServices
import Foundation

enum AccessibilityPermission {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// The Accessibility list in System Settings.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// Checks Accessibility trust and asks macOS to register this app in
    /// System Settings' Accessibility list when it is not yet trusted.
    @discardableResult
    static func requestPrompt(
        checkTrusted: (CFDictionary) -> Bool = { AXIsProcessTrustedWithOptions($0) }
    ) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return checkTrusted(options)
    }

    /// Registers this app with macOS Accessibility (if untrusted) so it
    /// appears in the list after a fresh install or TCC reset, then opens
    /// the Accessibility pane in System Settings.
    static func openSettings(
        promptForAccess: () -> Bool = { requestPrompt() },
        openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        _ = promptForAccess()
        _ = openURL(settingsURL)
    }
}
