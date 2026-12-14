import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A frame owns only its latest pixels. Committing a mask removes the pixels underneath it.
struct HandFrame: Identifiable, Sendable {
    let id: UUID
    let app: String
    let image: CGImage
    let manual: Bool

    init(_ image: CGImage, app: String, manual: Bool = true, id: UUID = UUID()) {
        self.id = id
        self.image = image
        self.app = app
        self.manual = manual
    }

    func png() throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw HandOCR.Failure.unavailable
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw HandOCR.Failure.unavailable }
        return data as Data
    }

    func applying(_ marks: [HandMark]) throws -> Self {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw HandOCR.Failure.unavailable
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.draw(image, in: bounds)
        for mark in marks { mark.draw(in: ctx, size: bounds.size) }
        guard let result = ctx.makeImage() else { throw HandOCR.Failure.unavailable }
        return Self(result, app: app, manual: manual, id: id)
    }
}

enum HandTool: String, CaseIterable, Sendable {
    case ellipse, arrow, strike, mask
    var symbol: String {
        switch self {
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .strike: "strikethrough"
        case .mask: "rectangle.fill"
        }
    }
}

/// Unit coordinates from the top left. Preview and full-resolution output share this drawing path.
struct HandMark: Sendable {
    let tool: HandTool
    let start: CGPoint
    let end: CGPoint

    func draw(in ctx: CGContext, size: CGSize, original: CGSize? = nil) {
        let pixels = original ?? size
        func pixel(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * pixels.width, y: (1 - p.y) * pixels.height)
        }
        let a = pixel(start), b = pixel(end)
        let box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: size.width / pixels.width, y: size.height / pixels.height)
        if tool == .mask {
            ctx.setShouldAntialias(false)
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(box.integral)
            return
        }
        let width = max(1, max(pixels.width, pixels.height) * Tokens.Hand.inkWidth / Tokens.Hand.frame.width)
        ctx.setStrokeColor(Tokens.Hand.ink.nsColor.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if tool == .ellipse { ctx.strokeEllipse(in: box); return }
        ctx.move(to: a)
        ctx.addLine(to: b)
        if tool == .arrow {
            let dx = b.x - a.x, dy = b.y - a.y
            let angle = atan2(dy, dx), length = min(hypot(dx, dy) * 0.45, width * 5)
            for offset in [-0.52, 0.52] {
                ctx.move(to: b)
                ctx.addLine(to: CGPoint(x: b.x - length * cos(angle + offset), y: b.y - length * sin(angle + offset)))
            }
        }
        ctx.strokePath()
    }
}
