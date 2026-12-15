import AppKit
import SwiftUI

extension Tokens {
    /// Detached hand surfaces use their own palette and never contribute to the compact notch geometry.
    enum Hand {
        static let ice = RGBA(hex: 0xB5E6FF)
        static let mint = RGBA(hex: 0x87FFD9)
        static let background = RGBA(hex: 0x0E1116)
        static let silver = RGBA(hex: 0xF4F8FF)
        // The drag is visible over arbitrary app colours. A light edge and a graphite edge share one path.
        static let graphite = RGBA(hex: 0x343434, alpha: 0.77)
        static let paper = RGBA(hex: 0xCACACA, alpha: 0.80)
        static let thread = RGBA(hex: 0x858585)
        static let threadWidth: CGFloat = 1.5
        static let selectionWidth: CGFloat = 2
        static let selectionCore: CGFloat = 1
        static let selectionRadius: CGFloat = 3
        static let gripReach: CGFloat = 112
        static let gripRetention: CGFloat = 128
        static let gripResponse: CGFloat = 32
        static let cursorGap: CGFloat = 4
        static let windowDash: [NSNumber] = [6, 4]
        static let gripPixel: CGFloat = 2
        static let caption = RGBA.white(0.80)
        static let input = RGBA.white(0.065)
        static let chip = RGBA.white(0.09)
        static let dim = RGBA(hex: 0, alpha: 0.27)
        static let hintBackground = RGBA(hex: 0, alpha: 0.92)
        static let frame = CGSize(width: 468, height: 334)
        static let expandedHeight: CGFloat = 510
        static let surface = RGBA(hex: 0x1B1C20)
        static let well = RGBA(hex: 0x27282D)
        static let subtle = RGBA(hex: 0xB1B3BE)
        static let edge: CGFloat = 16
        static let gap: CGFloat = 10
        static let compact: CGFloat = 6
        static let header: CGFloat = 7
        static let radius: CGFloat = 19
        static let fieldRadius: CGFloat = 10
        static let buttonRadius: CGFloat = 9
        static let fieldX: CGFloat = 5
        static let fieldY: CGFloat = 7
        static let padding: CGFloat = 8
        static let buttonX: CGFloat = 12
        static let fragmentHeight: CGFloat = 60
        static let thumbnailWidth: CGFloat = 110
        static let ink = RGBA(hex: 0xFF523C)
        static let inkWidth: CGFloat = 3
        static let taskFont = Font.system(size: 15)
        static let title = Font.system(size: 16, weight: .semibold)
        static let prominent = Font.system(size: 17, weight: .semibold)
        static let body = Font.system(size: 13)
        static let label = Font.system(size: 12)
        static let small = Font.system(size: 11)
        static let action = Font.system(size: 12, weight: .semibold)
        static let chipText = Font.system(size: 12, weight: .medium)
        static let hintSize: CGFloat = 13
        static let border: CGFloat = 2

        static func rim(increased: Bool) -> Color { RGBA.white(increased ? 0.45 : 0.2).color }
    }
}
