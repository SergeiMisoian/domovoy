import AppKit
import Carbon.HIToolbox

// Global hotkey (SPEC §5.3): Carbon RegisterEventHotKey, default ⌃⌥K, reported to the plugin as contract
// `HotkeyReport` (status / doctor). Owned by WP-3 (native-window-shell); adapted by WP-0 from the foundation:
// chord format "ctrl+option+k" (the setting's format), reserved chords refused, report for hello / presence.

/// A parsed global chord. `keyCode` is a physical key (kVK_*), so it works the same on Russian and English layouts.
struct HotKeySpec: Equatable, Sendable {
    var keyCode: UInt32
    /// Carbon modifier mask (cmdKey | optionKey | controlKey | shiftKey).
    var modifiers: UInt32
    /// Normalised form in the setting's format, e.g. "ctrl+option+k".
    var normalized: String

    /// Human-readable, e.g. "⌃⌥Space".
    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        let key = normalized.split(separator: "+").last.map(String.init) ?? ""
        return s + (key.count == 1 ? key.uppercased() : key.prefix(1).uppercased() + key.dropFirst())
    }
}

/// Parses chords like "ctrl+option+k", "ctrl+opt+k", "cmd+shift+;", "⌃⌥K", "Ctrl-Alt-J".
/// Normal form (the setting's): lowercase, '+'-joined modifiers in the order ctrl, option, shift, cmd, then one key.
enum HotKeyParser {
    static func parse(_ text: String) -> HotKeySpec? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        var modifiers: UInt32 = 0
        var rest = ""
        // Glyph modifiers may be glued to the key ("⌥space").
        for ch in trimmed {
            switch ch {
            case "⌘": modifiers |= UInt32(cmdKey)
            case "⌥": modifiers |= UInt32(optionKey)
            case "⌃": modifiers |= UInt32(controlKey)
            case "⇧": modifiers |= UInt32(shiftKey)
            default: rest.append(ch)
            }
        }
        // Split on '+', '-', or spaces, but keep a literal "+"/"-" key at the end ("cmd++", "ctrl+-").
        var tokens: [String] = []
        var current = ""
        for ch in rest {
            if ch == "+" || ch == "-" || ch == " " {
                if current.isEmpty, ch != " " {
                    tokens.append(String(ch))
                } else if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        // A separator token followed by nothing was the key itself only if it is last; otherwise drop separators.
        let filtered = tokens.enumerated().filter { index, token in
            (token != "+" && token != "-") || index == tokens.count - 1
        }.map(\.element)
        guard let keyToken = filtered.last else { return nil }
        var modifierNames: [String] = []
        for token in filtered.dropLast() {
            switch token {
            case "cmd", "command", "super", "meta": modifiers |= UInt32(cmdKey)
            case "opt", "option", "alt": modifiers |= UInt32(optionKey)
            case "ctrl", "control", "ctl": modifiers |= UInt32(controlKey)
            case "shift": modifiers |= UInt32(shiftKey)
            default: return nil
            }
            modifierNames.append(token)
        }
        guard let (code, name) = keyCode(for: keyToken) else { return nil }
        let isFunctionKey = name.hasPrefix("f") && name.count > 1 && Int(name.dropFirst()) != nil
        guard modifiers != 0 || isFunctionKey else { return nil }

        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("ctrl") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("cmd") }
        parts.append(name)
        return HotKeySpec(keyCode: code, modifiers: modifiers, normalized: parts.joined(separator: "+"))
    }

    private static let letters: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5,
        "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave, "+": kVK_ANSI_Equal,
    ]

    private static let named: [String: (Int, String)] = [
        "space": (kVK_Space, "space"), "spacebar": (kVK_Space, "space"),
        "return": (kVK_Return, "return"), "enter": (kVK_Return, "return"),
        "tab": (kVK_Tab, "tab"), "esc": (kVK_Escape, "esc"), "escape": (kVK_Escape, "esc"),
        "delete": (kVK_Delete, "delete"), "backspace": (kVK_Delete, "delete"),
        "up": (kVK_UpArrow, "up"), "down": (kVK_DownArrow, "down"),
        "left": (kVK_LeftArrow, "left"), "right": (kVK_RightArrow, "right"),
        "minus": (kVK_ANSI_Minus, "-"), "equal": (kVK_ANSI_Equal, "="), "comma": (kVK_ANSI_Comma, ","),
        "period": (kVK_ANSI_Period, "."), "slash": (kVK_ANSI_Slash, "/"), "semicolon": (kVK_ANSI_Semicolon, ";"),
        "quote": (kVK_ANSI_Quote, "'"), "grave": (kVK_ANSI_Grave, "`"), "backslash": (kVK_ANSI_Backslash, "\\"),
        "f1": (kVK_F1, "f1"), "f2": (kVK_F2, "f2"), "f3": (kVK_F3, "f3"), "f4": (kVK_F4, "f4"),
        "f5": (kVK_F5, "f5"), "f6": (kVK_F6, "f6"), "f7": (kVK_F7, "f7"), "f8": (kVK_F8, "f8"),
        "f9": (kVK_F9, "f9"), "f10": (kVK_F10, "f10"), "f11": (kVK_F11, "f11"), "f12": (kVK_F12, "f12"),
        "f13": (kVK_F13, "f13"), "f14": (kVK_F14, "f14"), "f15": (kVK_F15, "f15"),
    ]

    /// Chords that switch the input source on this Mac (symbolic hotkeys 60/61) or belong to island (SPEC §5.3).
    static let reserved: Set<String> = ["ctrl+space", "ctrl+option+space", "option+space"]

    /// Why a chord cannot be the global hotkey: "reserved", "noCtrlOrCmd", "invalid"; nil = fine.
    static func problem(_ text: String) -> String? {
        guard let spec = parse(text) else { return "invalid" }
        if reserved.contains(spec.normalized) { return "reserved" }
        if spec.modifiers & UInt32(controlKey | cmdKey) == 0 { return "noCtrlOrCmd" }
        return nil
    }

    static func keyCode(for token: String) -> (UInt32, String)? {
        if let (code, name) = named[token] { return (UInt32(code), name) }
        if token.count == 1, let ch = token.first, let code = letters[ch] {
            return (UInt32(code), ch == "+" ? "=" : String(ch))
        }
        return nil
    }
}

/// Global hotkey through Carbon `RegisterEventHotKey`: needs no Accessibility / Input Monitoring permission.
/// One chord at a time; `register` replaces the previous one.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    enum Status: Equatable, Sendable {
        case off
        case registered(HotKeySpec)
        case invalid(String)
        /// The chord is taken by another app (eventHotKeyExistsErr) or registration failed.
        case failed(String, OSStatus)
    }

    private(set) var status: Status = .off

    /// The registration as the plugin wants to hear it (client hello / presence).
    var report: HotkeyReport? {
        switch status {
        case .off: return nil
        case .registered(let spec): return HotkeyReport(chord: spec.normalized, ok: true, error: nil)
        case .invalid(let text): return HotkeyReport(chord: text, ok: false, error: HotKeyParser.problem(text) ?? "invalid")
        case .failed(let chord, let code):
            return HotkeyReport(chord: chord, ok: false, error: code == OSStatus(eventHotKeyExistsErr) ? "taken" : "os \(code)")
        }
    }
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var action: (() -> Void)?
    private let hotKeyID: UInt32 = 1

    private init() {}

    @discardableResult
    func register(_ text: String, action: @escaping () -> Void) -> Status {
        unregister()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            status = .off
            return status
        }
        guard let spec = HotKeyParser.parse(trimmed), HotKeyParser.problem(trimmed) == nil else {
            status = .invalid(trimmed)
            Log.warn("hotkey", "refusing \"\(trimmed)\" (\(HotKeyParser.problem(trimmed) ?? "invalid"))")
            return status
        }
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(Brand.hotKeySignature), id: hotKeyID)
        let err = RegisterEventHotKey(spec.keyCode, spec.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard err == noErr, let ref else {
            status = .failed(spec.normalized, err)
            Log.warn("hotkey", "\(spec.normalized) unavailable (OSStatus \(err))")
            return status
        }
        hotKeyRef = ref
        self.action = action
        status = .registered(spec)
        Log.info("hotkey", "\(spec.normalized) registered")
        return status
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        action = nil
        if case .registered = status { status = .off }
    }

    fileprivate func fire(id: UInt32) {
        guard id == hotKeyID else { return }
        action?()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, 1, &spec, nil, &handlerRef)
        if status != noErr { Log.warn("hotkey", "InstallEventHandler failed (\(status))") }
    }
}

/// Carbon dispatches application-target events on the main thread.
private func hotKeyEventHandler(_ call: EventHandlerCallRef?, _ event: EventRef?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard err == noErr, id.signature == OSType(Brand.hotKeySignature) else { return OSStatus(eventNotHandledErr) }
    let hotKeyID = id.id
    MainActor.assumeIsolated { HotKeyCenter.shared.fire(id: hotKeyID) }
    return noErr
}
