import SwiftUI

// Hold to allow (§5.3 «Holds», §6.7 «Dangerous»; WP-6): a dangerous approval's «Разрешить» acts only after 600 ms of
// holding the mouse on it, or holding `y` (the card's key map drives `keyboardHolding`). A ring fills around the button
// while it is held; releasing early shows «Удерживайте y».

struct HoldButton: View {
    let title: String
    let key: String
    /// Primary (Разрешить) or secondary (На сессию) look.
    var primary = true
    /// A keyboard hold in progress (y / ⇧Y held).
    let keyboardHolding: Bool
    let reduceMotion: Bool
    let onComplete: () -> Void
    let onEarlyRelease: () -> Void

    @State private var progress: CGFloat = 0
    @State private var pressing = false
    @State private var completed = false

    @Environment(\.deckKeyHints) private var hints
    @Environment(\.deckOffline) private var offline

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
        HStack(spacing: 6) {
            Image(systemName: Tokens.State.dangerSymbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DeckColor.coral)
            Text(verbatim: title).lineLimit(1)
            if hints { ShortcutHint(label: key, onLight: primary) }
        }
        .font(Tokens.Typography.button.font)
        .foregroundStyle(primary ? Tokens.Palette.buttonPrimaryText.color : DeckColor.primary)
        .padding(.horizontal, 14)
        .frame(height: DeckMetrics.buttonLarge)
        .background(shape.fill(primary ? Tokens.Palette.buttonPrimary.color : Tokens.Palette.buttonSecondary.color))
        .overlay(
            shape.inset(by: -3)
                .trim(from: 0, to: progress)
                .stroke(DeckColor.coral, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        )
        .overlay(shape.inset(by: -3).stroke(Tokens.Palette.coral.opacity(0.25).color, lineWidth: 1))
        .contentShape(shape)
        .fixedSize()
        .opacity(offline ? 0.4 : 1)
        .onLongPressGesture(minimumDuration: Tokens.Timing.dangerHold, maximumDistance: 24) {
            completed = true
            onComplete()
        } onPressingChanged: { isPressing in
            pressing = isPressing
            if isPressing {
                completed = false
                fill()
            } else {
                if !completed { onEarlyRelease() }
                reset()
            }
        }
        .onChange(of: keyboardHolding) {
            if keyboardHolding { fill() } else if !pressing { reset() }
        }
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(.isButton)
    }

    private func fill() {
        progress = 0
        withAnimation(.linear(duration: Tokens.Timing.dangerHold)) { progress = 1 }
    }

    private func reset() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { progress = 0 }
    }
}
