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
        static let dim = RGBA(hex: 0, alpha: 0.27)
        static let hintBackground = RGBA(hex: 0, alpha: 0.92)
        static let hintSize: CGFloat = 13
        static let edge: CGFloat = 16
        static let ink = RGBA(hex: 0xFF523C)
        static let inkWidth: CGFloat = 3

        // Keep room for the prompt, even with six images and a queue notice.
        static let frame = CGSize(width: 468, height: 258)
        static let expandedHeight: CGFloat = 510
        static let narrowWidth: CGFloat = 420
        static let radius: CGFloat = 19
        static let cardInset: CGFloat = 14
        static let cardEdge: CGFloat = 12
        static let gap: CGFloat = 10
        static let padding: CGFloat = 8
        static let compact: CGFloat = 6
        static let fieldX: CGFloat = 5
        static let menuInset: CGFloat = 4
        static let border: CGFloat = 2
        static let hairlineWidth: CGFloat = 1

        // Text sits directly on the island. Fills only mark the dock, fields and hover.
        static let caption = RGBA.white(0.80)
        static let subtle = RGBA(hex: 0xB1B3BE)
        static let faint = RGBA.white(0.60)
        static let input = RGBA.white(0.065)
        static let chip = RGBA.white(0.09)
        static let dock = RGBA.white(0.06)
        static let hairline = RGBA.white(0.10)

        // Header tools and destination crumbs.
        enum Symbol {
            static let protectedField = "lock.shield"
            static let accessibility = "accessibility"
            static let addArea = "plus.viewfinder"
            static let capture = "viewfinder"
            static let locked = "lock.fill"
            static let close = "xmark"
            static let send = "arrow.up"
            static let queue = "clock"
            static let thread = "bubble.left"
            static let project = "folder"
            static let newThread = "plus"
        }

        static let toolSize: CGFloat = 26
        static let hoverRadius: CGFloat = 7
        static let fieldRadius: CGFloat = 10

        // Attachments and the two drafts.
        static let fragmentHeight: CGFloat = 48
        static let thumbnailWidth: CGFloat = 84
        static let previewWidth: CGFloat = 132
        static let previewHeight: CGFloat = 78
        static let previewCaption: CGFloat = 23
        static let thumbnailRadius: CGFloat = 7
        static let removeSize: CGFloat = 14
        static let removeInset: CGFloat = 3
        static let quoteHeight: CGFloat = 44
        static let minPrompt: CGFloat = 38
        static let minTextArea: CGFloat = 92
        static let minImageArea: CGFloat = 96

        // The dock: model, reasoning and speed choosers and the launch key.
        static let dockRadius: CGFloat = 12
        static let dockInset: CGFloat = 4
        static let menuHeight: CGFloat = 28
        static let menuGap: CGFloat = 6
        static let optionInset: CGFloat = 7
        static let keyHeight: CGFloat = 32
        static let buttonX: CGFloat = 12
        static let buttonRadius: CGFloat = 9
        static let keyInk = RGBA(hex: 0x04130E)
        static let keyLip = RGBA(hex: 0, alpha: 0.24)
        static let keyHint = 0.62
        static let pressed = 0.72
        static let disabled = 0.55

        // Pixel accents share the notch strip's grammar: crisp equal cells, lit from the leading edge.
        static let pixel: CGFloat = 2
        static let meterHeight: CGFloat = 10
        static let pixelOff = RGBA.white(0.30)
        static let pixelOffContrast = RGBA.white(0.5)

        static let taskFont = Font.system(size: 15)
        static let destination = Font.system(size: 13, weight: .medium)
        static let option = Font.system(size: 12, weight: .medium)
        static let chevron = Font.system(size: 8, weight: .semibold)
        static let sendIcon = Font.system(size: 13, weight: .bold)
        static let removeIcon = Font.system(size: 7, weight: .bold)
        static let prominent = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let label = Font.system(size: 12)
        static let small = Font.system(size: 11)
        static let action = Font.system(size: 12, weight: .semibold)
        static let keyCaps = Font.system(size: 11, weight: .medium)
        static let counter = Font.system(size: 11, weight: .medium).monospacedDigit()
        static let chipText = Font.system(size: 12, weight: .medium)

        static func rim(increased: Bool) -> Color { RGBA.white(increased ? 0.45 : 0.2).color }
        /// The island's own edge is quieter than the rims of the images it holds.
        static func outline(increased: Bool) -> Color { RGBA.white(increased ? 0.45 : 0.14).color }
    }
}
