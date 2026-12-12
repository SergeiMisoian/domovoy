import SwiftUI

struct Hero: View {
    let signal: Signal
    let stale: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let attention = signal.alert && !stale && !signal.quiet
        Image(attention ? "jump" : "hero")
            .resizable().interpolation(.none).frame(width: 23, height: 20)
            .offset(y: attention && !reduced ? -2 : 0)
            .animation(reduced || signal.quiet ? nil : .spring(response: 0.32, dampingFraction: 0.7), value: attention)
            .opacity(stale ? 0.55 : 1)
            .accessibilityLabel(stale ? "Данные устарели" : signal.summary)
    }
}

struct Strips: View {
    let signal: Signal
    let stale: Bool
    let compact: Bool

    private func color(_ code: Character) -> Color {
        switch code {
        case "q": return Color(red: 1, green: 0.855, blue: 0.333)
        case "f": return Color(red: 1, green: 0.337, blue: 0.36)
        case "d": return Color(red: 0.325, green: 0.906, blue: 0.565)
        default: return .white
        }
    }

    var body: some View {
        Group {
            if stale || signal.codes.isEmpty {
                Image(systemName: stale ? "clock" : "minus").foregroundStyle(.secondary)
            } else {
                // A single gradient keeps the view hierarchy small even with many simultaneous requests.
                let count = CGFloat(signal.codes.count)
                let gap: CGFloat = count == 1 ? 0 : min(0.45/count, compact ? 0.035 : 0.008)
                let pitch = (1 + gap) / count
                let stops = signal.codes.enumerated().flatMap { index, code -> [Gradient.Stop] in
                    let left = CGFloat(index) * pitch
                    let right = min(1, left + pitch - gap)
                    return [.init(color: .clear, location: left), .init(color: color(code), location: left),
                            .init(color: color(code), location: right), .init(color: .clear, location: right)]
                }
                LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
                    .frame(height: compact ? 7 : 5)
            }
        }
        .accessibilityLabel(stale ? "Данные устарели" : signal.summary)
    }
}

struct Detail: View {
    let signal: Signal
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(stale ? "Открой Домового для обновления" : signal.summary)
                .font(.subheadline).lineLimit(2).minimumScaleFactor(0.85)
            if !stale && !signal.codes.isEmpty {
                Strips(signal: signal, stale: false, compact: false).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
