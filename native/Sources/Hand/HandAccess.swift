import AppKit
import ApplicationServices

struct HandHit: Sendable {
    var bounds: CGRect?
    var blocked = false
    var editable = false

    /// Hover can expand a control or expose a different child. Keep the outline the user saw.
    func preservingOutline(_ marked: HandHit?) -> HandHit {
        guard !blocked, marked?.blocked != true else { return HandHit(blocked: true) }
        guard let outline = marked?.bounds else { return self }
        return HandHit(bounds: outline, editable: editable && bounds == outline)
    }
}

/// One actor per gesture. AX messaging can stall in other applications. Never perform it on the UI thread.
/// The original AX reference stays here, so a later insert cannot silently switch to the focused field.
actor HandAccess {
    private let primaryHeight: CGFloat
    private let startedTrusted = AXIsProcessTrusted()
    private var field: AXUIElement?
    private var originalBounds: CGRect?

    init(primaryHeight: CGFloat) { self.primaryHeight = primaryHeight }

    /// A chat or browser can keep the same AX element when the user changes channel or page.
    /// Only enable a write for a supported document editor with a window-bound empty document.
    nonisolated static func supportsInsertion(bundle: String?, role: String?) -> Bool {
        bundle == "com.apple.TextEdit" && role == kAXTextAreaRole
    }

    nonisolated static func canFill(role: String?, subrole: String?, value: String?, writable: Bool) -> Bool {
        (role == kAXTextFieldRole || role == kAXTextAreaRole) && subrole != kAXSecureTextFieldSubrole &&
            value == "" && writable
    }

    enum Failure: Error { case unresponsive, revoked }

    /// Starting without AX permits the visible dashed fallback. Losing it during a selection
    /// invalidates the selection, including retries and subsequent checks before storing an image.
    nonisolated static func access(startedTrusted: Bool, trusted: Bool) throws -> Bool {
        if startedTrusted && !trusted { throw Failure.revoked }
        return trusted
    }

    nonisolated func hasAccess() throws -> Bool {
        try Self.access(startedTrusted: startedTrusted, trusted: AXIsProcessTrusted())
    }

    /// An unsupported attribute can legitimately have no value. A timed-out request cannot tell
    /// us anything about the element (or its privacy), and must never authorize a window capture.
    nonisolated static func checked(_ result: AXError) throws -> AXError {
        switch result {
        case .cannotComplete, .failure, .invalidUIElement, .apiDisabled: throw Failure.unresponsive
        default: return result
        }
    }

    private func value(_ element: AXUIElement, _ key: String) throws -> CFTypeRef? {
        var result: CFTypeRef?
        guard try Self.checked(AXUIElementCopyAttributeValue(element, key as CFString, &result)) == .success else { return nil }
        return result
    }

    private func frame(_ element: AXUIElement) throws -> CGRect? {
        guard let p = try value(element, kAXPositionAttribute), let s = try value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &position),
              AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return WindowList.toCG(CGRect(origin: position, size: size), primaryHeight: primaryHeight)
    }

    private func element(at p: CGPoint, in window: HandWindow) throws -> AXUIElement? {
        guard try hasAccess(), window.frame.contains(p) else { return nil }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var candidate: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(app, Float(p.x), Float(primaryHeight - p.y), &candidate)
        guard try Self.checked(result) == .success, let candidate else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(candidate, &pid) == .success, pid == window.pid else { return nil }
        AXUIElementSetMessagingTimeout(candidate, 0.12)
        return candidate
    }

    private func writable(_ el: AXUIElement) -> Bool {
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &flag) == .success && flag.boolValue
    }

    /// Check the same control we will read or write. Treat communication failures differently from absent attributes.
    private func protected(_ el: AXUIElement) throws -> Bool {
        var node = el
        for _ in 0..<4 {
            guard !Task.isCancelled else { return true }
            for key in [kAXSubroleAttribute, "AXProtectedContent"] {
                var result: CFTypeRef?
                switch try Self.checked(AXUIElementCopyAttributeValue(node, key as CFString, &result)) {
                case .success:
                    if result as? String == kAXSecureTextFieldSubrole || result as? Bool == true { return true }
                case .attributeUnsupported, .noValue: break
                default: return true
                }
            }
            guard let parent = try value(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            node = parent as! AXUIElement
            AXUIElementSetMessagingTimeout(node, 0.12)
        }
        return false
    }

    /// Capture uses only geometry and secure-field metadata. Never request AX text, titles or placeholders.
    func inspect(_ p: CGPoint, window: HandWindow, prepareInsert: Bool = false) async throws -> HandHit {
        do {
            return try sample(p, window: window, prepareInsert: prepareInsert)
        } catch Failure.unresponsive {
            try await Task.sleep(for: .milliseconds(25))
            return try sample(p, window: window, prepareInsert: prepareInsert)
        }
    }

    private func sample(_ p: CGPoint, window: HandWindow, prepareInsert: Bool) throws -> HandHit {
        try Task.checkCancellation()
        guard let el = try element(at: p, in: window) else { return HandHit() }
        if try protected(el) { return HandHit(blocked: true) }
        guard let bounds = try frame(el), bounds.contains(p), window.frame.intersects(bounds),
              let role = try value(el, kAXRoleAttribute) as? String,
              ![kAXWindowRole, kAXApplicationRole, kAXScrollAreaRole, "AXWebArea"].contains(role) else { return HandHit() }
        let box = bounds.intersection(window.frame)
        guard prepareInsert, !Task.isCancelled,
              Self.supportsInsertion(bundle: NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier,
                                     role: role),
              let count = try value(el, kAXNumberOfCharactersAttribute) as? NSNumber, count.intValue == 0,
              writable(el) else { return HandHit(bounds: box) }
        field = el
        originalBounds = bounds
        return HandHit(bounds: box, editable: true)
    }

    func insert(_ text: String, at p: CGPoint, window: HandWindow) throws -> Bool {
        guard !Task.isCancelled, !text.isEmpty, let field,
              Self.supportsInsertion(bundle: NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier,
                                     role: try value(field, kAXRoleAttribute) as? String),
              let fresh = try element(at: p, in: window), CFEqual(field, fresh),
              try originalBounds == frame(fresh), try !protected(fresh),
              Self.canFill(role: try value(fresh, kAXRoleAttribute) as? String,
                           subrole: try value(fresh, kAXSubroleAttribute) as? String,
                           value: try value(fresh, kAXValueAttribute) as? String, writable: writable(fresh)),
              !Task.isCancelled else { return false }
        // Set text only. Never synthesize a keystroke, click a control, or submit the surrounding form.
        return AXUIElementSetAttributeValue(fresh, kAXValueAttribute as CFString, text as CFString) == .success
    }
}
