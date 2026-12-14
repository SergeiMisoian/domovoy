import AppKit
import ApplicationServices

struct HandHit: Sendable {
    var bounds: CGRect?
    var text = ""
    var blocked = false
    var editable = false
}

/// One actor per gesture. AX messaging can stall in other applications. Never perform it on the UI thread.
/// The original AX reference stays here, so a later insert cannot silently switch to the focused field.
actor HandAccess {
    private let primaryHeight: CGFloat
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

    private func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), let s = value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &position),
              AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return WindowList.toCG(CGRect(origin: position, size: size), primaryHeight: primaryHeight)
    }

    private func element(at p: CGPoint, in window: HandWindow) -> AXUIElement? {
        guard AXIsProcessTrusted(), window.frame.contains(p) else { return nil }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var candidate: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(primaryHeight - p.y), &candidate) == .success,
              let candidate else { return nil }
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
    private func protected(_ el: AXUIElement) -> Bool {
        var node = el
        for _ in 0..<4 {
            guard !Task.isCancelled else { return true }
            for key in [kAXSubroleAttribute, "AXProtectedContent"] {
                var result: CFTypeRef?
                switch AXUIElementCopyAttributeValue(node, key as CFString, &result) {
                case .success:
                    if result as? String == kAXSecureTextFieldSubrole || result as? Bool == true { return true }
                case .attributeUnsupported, .noValue: break
                default: return true
                }
            }
            guard let parent = value(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            node = parent as! AXUIElement
            AXUIElementSetMessagingTimeout(node, 0.12)
        }
        return false
    }

    /// Inspect only geometry / roles during drag. Read the text once, at release, after checking for secure controls.
    func inspect(_ p: CGPoint, window: HandWindow, read: Bool) -> HandHit {
        guard !Task.isCancelled, let el = element(at: p, in: window) else { return HandHit() }
        if protected(el) { return HandHit(blocked: true) }
        guard let bounds = frame(el), bounds.contains(p), window.frame.intersects(bounds),
              let role = value(el, kAXRoleAttribute) as? String,
              ![kAXWindowRole, kAXApplicationRole, kAXScrollAreaRole, "AXWebArea"].contains(role) else { return HandHit() }
        let box = bounds.intersection(window.frame)
        guard read, !Task.isCancelled else { return HandHit(bounds: box) }
        let text = value(el, kAXValueAttribute) as? String
        let canWrite = Self.supportsInsertion(bundle: NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier,
                                               role: role) &&
            Self.canFill(role: role, subrole: value(el, kAXSubroleAttribute) as? String, value: text, writable: writable(el))
        if canWrite {
            field = el
            originalBounds = bounds
        }
        let label = [text, value(el, kAXTitleAttribute) as? String, value(el, kAXDescriptionAttribute) as? String,
                     value(el, kAXPlaceholderValueAttribute) as? String]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.count <= HandRequest.contextLimit } ?? ""
        return HandHit(bounds: box, text: label, editable: canWrite)
    }

    func insert(_ text: String, at p: CGPoint, window: HandWindow) -> Bool {
        guard !Task.isCancelled, !text.isEmpty, let field,
              Self.supportsInsertion(bundle: NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier,
                                     role: value(field, kAXRoleAttribute) as? String),
              let fresh = element(at: p, in: window), CFEqual(field, fresh),
              originalBounds == frame(fresh), !protected(fresh),
              Self.canFill(role: value(fresh, kAXRoleAttribute) as? String,
                           subrole: value(fresh, kAXSubroleAttribute) as? String,
                           value: value(fresh, kAXValueAttribute) as? String, writable: writable(fresh)),
              !Task.isCancelled else { return false }
        // Set text only. Never synthesize a keystroke, click a control, or submit the surrounding form.
        return AXUIElementSetAttributeValue(fresh, kAXValueAttribute as CFString, text as CFString) == .success
    }
}
