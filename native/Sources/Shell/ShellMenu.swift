import AppKit

// The ⋯ menu (SPEC §4.7 band, §5.1 «Right-click → ⋯ menu» in every state): Тишина ▸ (На 1 час · До утра · Выключить
// тишину) · Режим показа · Не закрывать · Открыть bb. Every item leaves as a contract intent through the bus, except
// «Персонаж» (local appearance) and «Открыть bb» (activation only).
// «Пересобрать помощник» and «Журнал» need a contract intent the plugin does not have yet (see the WP-3 report), so
// they are not offered in P0.

@MainActor
final class ShellMenu: NSObject {
    struct Actions {
        var send: @MainActor (Intent) -> Void = { _ in }
        var openBB: @MainActor () -> Void = {}
    }

    private let store: Store
    private let strings: Strings
    private let actions: Actions

    init(store: Store, strings: Strings, actions: Actions) {
        self.store = store
        self.strings = strings
        self.actions = actions
    }

    /// The menu for the current state (built fresh each time, so checkmarks and quiet state are current).
    func build() -> NSMenu {
        handlers.removeAll()
        let state = store.snap.state
        let menu = NSMenu()
        menu.autoenablesItems = false

        let quiet = NSMenuItem(title: strings.t("menu.quiet"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.addItem(item(strings.t("quiet.hour")) { $0.actions.send(.quiet(until: .oneHour)) })
        sub.addItem(item(strings.t("quiet.morning")) { $0.actions.send(.quiet(until: .morning)) })
        let off = item(strings.t("quiet.off")) { $0.actions.send(.quiet(until: .off)) }
        off.isEnabled = state.isQuiet(at: Date())
        sub.addItem(off)
        quiet.submenu = sub
        menu.addItem(quiet)

        let presenting = item(strings.t("menu.present")) { menu in
            menu.actions.send(.presenting(on: !menu.store.snap.state.presenting))
        }
        presenting.state = state.presenting ? .on : .off
        menu.addItem(presenting)

        let pin = item(strings.t("menu.pin")) { menu in menu.actions.send(.pin(on: !menu.store.snap.state.pinned)) }
        pin.state = state.pinned ? .on : .off
        menu.addItem(pin)

        menu.addItem(.separator())
        let character = NSMenuItem(title: strings.t("menu.character"), action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for option in IslandCharacter.allCases {
            let entry = item(strings.t(option.titleKey)) { $0.store.character = option }
            entry.state = store.character == option ? .on : .off
            choices.addItem(entry)
        }
        character.submenu = choices
        menu.addItem(character)
        menu.addItem(item(strings.t("menu.openBb")) { $0.actions.openBB() })
        return menu
    }

    /// Pops the menu at a window location (right-click on the stage or the hot zone).
    func show(for event: NSEvent, in view: NSView) {
        NSMenu.popUpContextMenu(build(), with: event, for: view)
    }

    /// Pops the menu at a point in `view` (the band's ⋯ button).
    func show(at point: CGPoint, in view: NSView) {
        build().popUp(positioning: nil, at: point, in: view)
    }

    private var handlers: [Int: @MainActor (ShellMenu) -> Void] = [:]

    private func item(_ title: String, _ handler: @escaping @MainActor (ShellMenu) -> Void) -> NSMenuItem {
        let tag = handlers.count + 1
        handlers[tag] = handler
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        return item
    }

    @objc private func run(_ sender: NSMenuItem) {
        handlers[sender.tag]?(self)
    }
}
