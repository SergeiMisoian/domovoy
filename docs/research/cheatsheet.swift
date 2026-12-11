import AppKit
import SwiftUI
import Carbon.HIToolbox

// 1. Notch geometry -------------------------------------------------------
struct NotchGeometry: Equatable {
    var screenFrame: CGRect      // global coords, bottom-left origin
    var notchRect: CGRect        // physical cutout (or synthetic pill on notch-less screens)
    var menuBarHeight: CGFloat
    var hasNotch: Bool

    init(screen: NSScreen) {
        let f = screen.frame
        screenFrame = f
        menuBarHeight = f.maxY - screen.visibleFrame.maxY   // 0 when menu bar auto-hides
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea,
           screen.safeAreaInsets.top > 0 {
            hasNotch = true
            let h = screen.safeAreaInsets.top
            notchRect = CGRect(x: l.maxX, y: f.maxY - h, width: r.minX - l.maxX, height: h)
        } else {
            hasNotch = false
            let w: CGFloat = 180, h: CGFloat = max(menuBarHeight, 24)
            notchRect = CGRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0
    }
    var isBuiltIn: Bool { CGDisplayIsBuiltin(displayID) != 0 }
    /// Prefer the built-in notched panel; fall back to the screen with the menu bar.
    static var notchHost: NSScreen? {
        screens.first { $0.isBuiltIn && $0.safeAreaInsets.top > 0 } ?? screens.first
    }
}

// 2. Panel ------------------------------------------------------------------
final class NotchPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar strip (mainMenu 24 / statusBar 25) but BELOW pop-up menus (101),
        // so menus opened from nearby status items still draw on top of us.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false            // draw our own shadow inside the SwiftUI shape
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none    // no system zoom/fade when ordering in/out
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
    }
    // Allow a reply text field to take keyboard focus without activating our app.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that accepts the first click even though the panel is not key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// 3. Shape: concave "shoulders" where it meets the bezel, rounded bottom -----
struct NotchShape: Shape {
    var topRadius: CGFloat      // concave fillet at the top edge
    var bottomRadius: CGFloat   // convex corner at the bottom

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let t = min(topRadius, r.width / 4), b = min(bottomRadius, r.height / 2)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        // left shoulder: curve inward from the bezel edge
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t),
                       control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY),
                       control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b),
                       control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

enum Presentation: Equatable { case dormant, compact, peek, expanded }

struct IslandView: View {
    var presentation: Presentation
    var notch: CGSize
    var size: CGSize { switch presentation {
        case .dormant:  return notch
        case .compact:  return CGSize(width: notch.width + 2 * 34, height: notch.height)
        case .peek:     return CGSize(width: notch.width + 2 * 120, height: notch.height + 44)
        case .expanded: return CGSize(width: 560, height: 360)
    } }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let expanded = presentation == .expanded
        NotchShape(topRadius: expanded ? 14 : 6, bottomRadius: expanded ? 26 : 12)
            .fill(Color.black)
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(reduceMotion ? .easeOut(duration: 0.15)
                       : .spring(duration: 0.38, bounce: expanded ? 0.18 : 0.08),
                       value: presentation)
    }
}

// 4. Hover without focus or Accessibility ---------------------------------
@MainActor final class HoverSensor {
    private var monitors: [Any] = []
    var hotRect: CGRect = .zero                      // global coords
    var onChange: (Bool) -> Void = { _ in }
    private var inside = false
    func start() {
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        // Mouse-move global monitors do NOT need Accessibility (only key events do).
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: handler) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { e in handler(e); return e }) { monitors.append(l) }
    }
    private func check() {
        let now = hotRect.contains(NSEvent.mouseLocation)
        if now != inside { inside = now; onChange(now) }   // publish only on transitions
    }
}

// 5. Haptic tick (only felt when a finger is on a Force Touch trackpad) ----
func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }

// 6. Liquid Glass only for detached bubbles; keep the notch-attached body black
struct Bubble: View {
    var text: String
    var body: some View {
        if #available(macOS 26.0, *) {
            Text(text).padding(10).glassEffect(.regular, in: Capsule())
        } else {
            Text(text).padding(10).background(.ultraThinMaterial, in: Capsule())
        }
    }
}

// 7. Energy-aware sprite: animate only while visible AND working -----------
struct Sprite: View {
    var working: Bool
    var visible: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 8, paused: !(working && visible))) { ctx in
            let frame = Int(ctx.date.timeIntervalSinceReferenceDate * 8) % 4
            Image(systemName: "circle.fill").opacity(0.4 + 0.15 * Double(frame))
        }
    }
}

// 8. Global hotkey via Carbon (no Accessibility prompt) --------------------
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    init?(keyCode: UInt32, modifiers: UInt32, id: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
            guard let user else { return noErr }
            Unmanaged<HotKey>.fromOpaque(user).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, me, &handler)
        guard status == noErr else { return nil }
        let hkID = EventHotKeyID(signature: OSType(0x4E4F5443), id: id) // 'NOTC'
        // Include Cmd or Ctrl: Option/Shift-only combos failed on macOS 15.0–15.1.
        guard RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
    }
    deinit { if let ref { UnregisterEventHotKey(ref) }; if let handler { RemoveEventHandler(handler) } }
}
// e.g. HotKey(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(cmdKey | controlKey), id: 1) { ... }

// 9. Screen / sleep observers (re-layout, pause work) ----------------------
@MainActor func observeEnvironment(relayout: @escaping @MainActor () -> Void, pause: @escaping @MainActor (Bool) -> Void) -> [NSObjectProtocol] {
    let nc = NotificationCenter.default, wnc = NSWorkspace.shared.notificationCenter
    return [
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { relayout() } },
        wnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { relayout() } },
        wnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { pause(true) } },
        wnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { pause(false) } },
    ]
}
