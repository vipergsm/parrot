import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Snapshot of where dictated text is meant to land, captured when the
/// hotkey goes DOWN — not when the transcript arrives. Between those two
/// moments the user can switch windows, a dialog can steal focus, or the
/// target app can quit; injecting synthesized keystrokes "into whatever is
/// focused now" then types the transcript into the wrong place, in the
/// worst case into a password field.
///
/// Pattern borrowed from Talkify's TextInsertionService (capture target →
/// verify still focused → refuse secure fields), adapted to parrot's
/// CGEvent-based injection.
enum InsertionTarget {
    struct Snapshot {
        let element: AXUIElement?
        let processIdentifier: pid_t
        let isSecure: Bool
    }

    /// Capture the currently focused UI element. Returns nil when
    /// accessibility can't see a focused element — callers treat that as
    /// "no snapshot", falling back to blind injection (parrot's historic
    /// behaviour) rather than refusing to work in apps with poor AX support.
    static func capture() -> Snapshot? {
        guard let element = focusedElement() else { return nil }

        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)

        return Snapshot(
            element: element,
            processIdentifier: pid,
            isSecure: isSecureField(element)
        )
    }

    /// Whether it is still safe to inject into the captured target:
    /// the process is alive and the same element still has focus.
    static func isStillValid(_ snapshot: Snapshot) -> Bool {
        if let app = NSRunningApplication(
            processIdentifier: snapshot.processIdentifier
        ), app.isTerminated {
            return false
        }
        guard let captured = snapshot.element else { return true }
        guard let current = focusedElement() else { return false }
        return CFEqual(captured, current)
    }

    private static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &value
        )
        guard result == .success, let value else { return nil }
        return (value as! AXUIElement)
    }

    /// Secure text fields report AXSecureTextField as their role (password
    /// inputs in native apps and WebKit). Dictating into one would put the
    /// transcript where typed characters are deliberately hidden.
    private static func isSecureField(_ element: AXUIElement) -> Bool {
        var role: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &role
        )
        guard result == .success, let role = role as? String else {
            return false
        }
        if role == "AXSecureTextField" { return true }
        // WebKit exposes secure inputs via subrole on some pages.
        var subrole: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element,
            kAXSubroleAttribute as CFString,
            &subrole
        ) == .success, let subrole = subrole as? String,
            subrole == "AXSecureTextField" {
            return true
        }
        return false
    }
}
