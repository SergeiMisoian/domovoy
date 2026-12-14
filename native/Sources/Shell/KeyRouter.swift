import AppKit
import Carbon.HIToolbox

// SEAM: owned by WP-3 (native-window-shell) — implement here.
// In-panel keys are matched by PHYSICAL key code (kVK_ANSI_*), so they work in the Russian and Georgian layouts
// without switching (SPEC §5.3). ⏎ never approves anything. WP-0 froze `KeyCommand` and the code table; WP-3 wires
// it to the stage panel's keyDown (and suppresses letters while a text field has focus).

/// Everything a key can ask the presenter / views to do.
enum KeyCommand: Hashable, Sendable {
    /// j / ↓
    case next
    /// k / ↑
    case prev
    /// l / → on a family row
    case expand
    /// h / ← on a child row or family
    case collapse
    /// ⇧Tab / Tab — lanes Все → Ждут → В работе → Готово
    case lanePrev, laneNext
    /// ← / → in a card: pager
    case pagePrev, pageNext
    /// ↩ / Space on a row: open its card. In a card ↩ submits / «Далее» — never approves.
    case open
    /// y: allow once / approve plan / retry
    case yes
    /// ⇧Y: allow for the session (only if offered)
    case yesSession
    /// n: deny / keep planning / «Позже» / close a result
    case no
    /// ⇧N: deny with a reason / revise the plan
    case noReason
    /// 1–9: pick an option
    case option(Int)
    /// r: reply field
    case reply
    /// o: open in bb
    case openInBb
    /// e: mark read
    case markRead
    /// ⇧E: archive with the cascade
    case archive
    /// ⌘Z
    case undo
    /// ⌘. (twice within 2 s confirms)
    case stop
    /// /
    case search
    /// ? (⇧/)
    case help
    /// Esc: peel one layer
    case escape

    var allowsRepeat: Bool {
        switch self {
        case .next, .prev, .expand, .collapse, .pageNext, .pagePrev: return true
        default: return false
        }
    }
}

/// Context the key arrives in (row vs card changes ← / →).
enum KeyContext: Hashable, Sendable {
    case panel, card
}

enum KeyRouter {
    /// Physical key codes (SPEC §5.3 table). The RU-layout letter is in the comment.
    enum Code {
        static let y = UInt16(kVK_ANSI_Y)          // 16, Н
        static let n = UInt16(kVK_ANSI_N)          // 45, Т
        static let r = UInt16(kVK_ANSI_R)          // 15, К
        static let o = UInt16(kVK_ANSI_O)          // 31, Щ
        static let e = UInt16(kVK_ANSI_E)          // 14, У
        static let j = UInt16(kVK_ANSI_J)          // 38, О
        static let k = UInt16(kVK_ANSI_K)          // 40, Л
        static let l = UInt16(kVK_ANSI_L)          // 37, Д
        static let h = UInt16(kVK_ANSI_H)          // 4, Р
        static let z = UInt16(kVK_ANSI_Z)          // 6, Я
        static let period = UInt16(kVK_ANSI_Period) // 47, Ю
        static let slash = UInt16(kVK_ANSI_Slash)  // 44, .
        static let tab = UInt16(kVK_Tab)           // 48
        static let ret = UInt16(kVK_Return)        // 36
        static let space = UInt16(kVK_Space)       // 49
        static let escape = UInt16(kVK_Escape)     // 53
        static let left = UInt16(kVK_LeftArrow)    // 123
        static let right = UInt16(kVK_RightArrow)  // 124
        static let down = UInt16(kVK_DownArrow)    // 125
        static let up = UInt16(kVK_UpArrow)        // 126
        /// 1…9 → 18 19 20 21 23 22 26 28 25
        static let digits: [UInt16] = [
            UInt16(kVK_ANSI_1), UInt16(kVK_ANSI_2), UInt16(kVK_ANSI_3), UInt16(kVK_ANSI_4), UInt16(kVK_ANSI_5),
            UInt16(kVK_ANSI_6), UInt16(kVK_ANSI_7), UInt16(kVK_ANSI_8), UInt16(kVK_ANSI_9),
        ]
    }

    struct Modifiers: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let shift = Modifiers(rawValue: 1)
        static let command = Modifiers(rawValue: 2)
        static let option = Modifiers(rawValue: 4)
        static let control = Modifiers(rawValue: 8)

        init(rawValue: Int) { self.rawValue = rawValue }

        init(_ flags: NSEvent.ModifierFlags) {
            var m: Modifiers = []
            if flags.contains(.shift) { m.insert(.shift) }
            if flags.contains(.command) { m.insert(.command) }
            if flags.contains(.option) { m.insert(.option) }
            if flags.contains(.control) { m.insert(.control) }
            self = m
        }
    }

    /// The accessory app has no Edit menu. Route its shortcuts only to the panel's current text responder.
    @MainActor static func performEdit(_ event: NSEvent, in responder: NSResponder?) -> Bool {
        guard event.type == .keyDown, let editor = responder as? NSTextView,
              editor.isSelectable, !editor.hasMarkedText() else { return false }
        switch (Modifiers(event.modifierFlags), Int(event.keyCode)) {
        case (.command, kVK_ANSI_A): editor.selectAll(nil)
        case (.command, kVK_ANSI_C): editor.copy(nil)
        case _ where !editor.isEditable: return false
        case (.command, kVK_ANSI_X): editor.cut(nil)
        case (.command, kVK_ANSI_V), ([.command, .shift], kVK_ANSI_V),
             ([.command, .option, .shift], kVK_ANSI_V): editor.pasteAsPlainText(nil)
        case (.command, kVK_ANSI_Z): editor.undoManager?.undo()
        case ([.command, .shift], kVK_ANSI_Z): editor.undoManager?.redo()
        default: return false
        }
        return true
    }

    /// The command for a physical key, or nil (the key is not ours). Layout-independent by construction.
    static func command(keyCode: UInt16, modifiers: Modifiers, context: KeyContext = .panel) -> KeyCommand? {
        let shift = modifiers.contains(.shift)
        let cmd = modifiers.contains(.command)
        if modifiers.contains(.control) || modifiers.contains(.option) { return nil }
        if cmd {
            switch keyCode {
            case Code.z: return .undo
            case Code.period: return .stop
            default: return nil
            }
        }
        if let index = Code.digits.firstIndex(of: keyCode), !shift { return .option(index + 1) }
        switch keyCode {
        case Code.y: return shift ? .yesSession : .yes
        case Code.n: return shift ? .noReason : .no
        case Code.e: return shift ? .archive : .markRead
        case Code.r: return shift ? nil : .reply
        case Code.o: return shift ? nil : .openInBb
        case Code.j, Code.down: return .next
        case Code.k, Code.up: return .prev
        case Code.l: return .expand
        case Code.h: return .collapse
        case Code.right: return context == .card ? .pageNext : .expand
        case Code.left: return context == .card ? .pagePrev : .collapse
        case Code.tab: return shift ? .lanePrev : .laneNext
        case Code.ret, Code.space: return .open
        case Code.slash: return shift ? .help : .search
        case Code.escape: return .escape
        default: return nil
        }
    }
}
