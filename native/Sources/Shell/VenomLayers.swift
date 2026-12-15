import AppKit
import QuartzCore

/// Retained vector layers on the same non-interactive panels as the glove.
/// Paths use desktop coordinates. Only the gradient's mask uses a local bounding box.
@MainActor
final class VenomLayers {
    private typealias V = Tokens.Venom
    let root = CALayer()
    private let outline = CAShapeLayer()
    private let halo = CAShapeLayer()
    private let anchor = CAShapeLayer()
    private let bead = CAShapeLayer()
    private let body = CALayer()
    private let edge = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private let mask = CAShapeLayer()
    private let band = CAShapeLayer()
    private let shine = CAShapeLayer()
    private let groove = CAShapeLayer()
    private let teeth = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let chip = CAShapeLayer()
    private let upper = VenomArt.Mouth(.aiming(.zero)).teeth(top: true)

    init() {
        for layer in [halo, outline, anchor, bead, body] { root.addSublayer(layer) }
        for layer in [ring, edge, gradient, band, groove, shine, chip, teeth] { body.addSublayer(layer) }
        root.name = "venom"
        gradient.name = "tongue"
        gradient.colors = V.tongue.map(\.cg)
        gradient.locations = V.stops.map { NSNumber(value: Double($0)) }
        gradient.mask = mask
        edge.fillColor = V.tongue[2].cg
        edge.strokeColor = V.edge.cg
        edge.lineWidth = 1.4
        edge.lineJoin = .round
        edge.shadowColor = Tokens.Palette.black.cg
        edge.shadowRadius = 3.2
        edge.shadowOffset = CGSize(width: 0, height: -1.6)
        band.fillColor = V.band.cg
        shine.fillColor = V.shine.cg
        groove.fillColor = nil
        groove.strokeColor = V.groove.cg
        groove.lineCap = .round
        groove.lineWidth = 0.6
        teeth.fillColor = V.tooth.cg
        halo.fillColor = nil
        halo.lineWidth = 6
        outline.lineWidth = 2
        anchor.fillColor = Tokens.Hand.mint.cg
        anchor.strokeColor = Tokens.Palette.black.opacity(0.35).cg
        anchor.lineWidth = 0.8
        bead.fillColor = V.eye.cg
        ring.fillColor = nil
        ring.strokeColor = V.eye.cg
        ring.lineWidth = 1.2
        chip.strokeColor = Tokens.Hand.mint.cg
        chip.fillColor = Tokens.Hand.background.cg
        chip.lineWidth = 1.4
    }

    func apply(_ stroke: VenomStroke, selection: HandOverlayFrame.Outline?, offset: CGPoint, scale: CGFloat) {
        guard let mouth = stroke.points.first, let tip = stroke.points.last else { root.isHidden = true; return }
        root.isHidden = false
        root.position = CGPoint(x: -offset.x, y: -offset.y)
        if root.contentsScale != scale {
            for layer in [root, halo, outline, anchor, bead, body, ring, edge, gradient, mask, band, groove, shine, chip, teeth] {
                layer.contentsScale = scale
            }
        }
        drawSelection(selection, stroke)
        body.opacity = Float(stroke.alpha)
        let ribbon = VenomRibbon(stroke.points, width: stroke.width)
        let path = ribbon.path()
        edge.path = path
        edge.shadowPath = path
        edge.shadowOpacity = stroke.contrast ? 0 : 0.4
        let box = path.boundingBoxOfPath.insetBy(dx: -1, dy: -1).integral
        gradient.isHidden = box.isEmpty || stroke.contrast || mouth == tip
        if !gradient.isHidden {
            var local = CGAffineTransform(translationX: -box.minX, y: -box.minY)
            mask.path = path.copy(using: &local)
            mask.frame = CGRect(origin: .zero, size: box.size)
            gradient.frame = box
            gradient.startPoint = CGPoint(x: (mouth.x - box.minX) / box.width, y: (mouth.y - box.minY) / box.height)
            gradient.endPoint = CGPoint(x: (tip.x - box.minX) / box.width, y: (tip.y - box.minY) / box.height)
        }
        for layer in [band, groove, shine] { layer.isHidden = stroke.contrast }
        if !stroke.contrast {
            band.path = ribbon.path(0.5, shift: 0.2, range: 0.02...0.98, power: 0.3, flipped: true)
            let highlights = CGMutablePath()
            for range: ClosedRange<CGFloat> in [0.05...0.24, 0.33...0.5, 0.6...0.78, 0.88...0.965] {
                highlights.addPath(ribbon.path(0.17, shift: 0.29, range: range, flipped: true))
            }
            shine.path = highlights
            let furrow = CGMutablePath()
            furrow.addLines(between: ribbon.samples.filter { (0.03...0.46).contains($0.u) }.map(\.center))
            groove.path = furrow
        }
        let gaze = VenomPose.aiming(stroke.gaze)
        var transform = CGAffineTransform(translationX: mouth.x, y: mouth.y)
            .scaledBy(x: stroke.faceScale, y: -stroke.faceScale)
            .translatedBy(x: 0, y: 16 - V.mouthY).rotated(by: gaze.tilt).translatedBy(x: -14, y: -16)
        teeth.path = upper.copy(using: &transform)
        if let t = stroke.ring {
            ring.path = VenomArt.dot(tip, 3 + 5 * t)
            ring.opacity = Float(0.6 * (1 - t))
        } else { ring.path = nil }
        if let t = stroke.chip {
            let k = 1 - 0.55 * VenomArt.smooth(t, 0.3, 1)
            let box = CGRect(x: tip.x - 5.5 * k, y: tip.y - 4.2 * k, width: 11 * k, height: 8.4 * k)
            chip.path = CGPath(roundedRect: box, cornerWidth: 2.4 * k, cornerHeight: 2.4 * k, transform: nil)
            chip.opacity = Float(1 - VenomArt.smooth(t, 0.8, 1))
        } else { chip.path = nil }
    }

    private func drawSelection(_ selection: HandOverlayFrame.Outline?, _ stroke: VenomStroke) {
        anchor.path = stroke.anchor.map { VenomArt.dot($0, 3.3) }
        bead.path = stroke.anchor.map { VenomArt.dot(CGPoint(x: $0.x - 0.8, y: $0.y + 0.9), 1) }
        guard let selection else {
            halo.path = nil
            outline.path = nil
            return
        }
        let color = stroke.blocked ? V.blocked : (selection.precise ? Tokens.Hand.mint : Tokens.Hand.ice)
        let radius: CGFloat = selection.precise ? 7 : 12
        let r = min(radius, min(selection.rect.width, selection.rect.height) * 0.5)
        let path = CGPath(roundedRect: selection.rect, cornerWidth: r, cornerHeight: r, transform: nil)
        let fade = stroke.flash.map { 1 - VenomArt.smooth($0, 0.4, 1) } ?? 1
        let alpha = Float(fade * (0.4 + 0.6 * VenomArt.smooth(stroke.outlineAge)))
        halo.path = path
        halo.opacity = alpha
        halo.strokeColor = Tokens.Palette.black.opacity(stroke.contrast ? 0.75 : 0.32).cg
        outline.path = path
        outline.lineDashPattern = selection.precise ? nil : Tokens.Hand.windowDash
        outline.opacity = alpha
        outline.strokeColor = color.cg
        let intensity = stroke.flash.map { (1 - $0) * 0.22 } ?? 0
        outline.fillColor = color.opacity((selection.precise ? 0.09 : 0.05) + intensity).cg
    }
}
