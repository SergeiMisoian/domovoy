import AppKit

/// Only a move from the actual hero pad arms the hand. Once armed it cannot fall back to a click.
struct HandDrag {
    let start: CGPoint
    let geometry: StageGeometry
    private(set) var dragging = false

    init(start: CGPoint, in geometry: StageGeometry) {
        self.start = start
        self.geometry = geometry
    }

    mutating func move(to point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) >= 6 { dragging = true }
    }

    static func origin(in g: StageGeometry) -> CGPoint {
        let x = g.hasNotch ? g.notchRect.minX - Tokens.Pixel.ear / 2 : g.cx
        let y = g.hasNotch ? g.notch.height * 0.62 : g.compactBottom - Tokens.Geometry.capsuleHeight / 2
        return CGPoint(x: x, y: g.screen.frame.maxY - y)
    }

    static func canStart(at point: CGPoint, in g: StageGeometry) -> Bool {
        guard let frame = g.hotZone(ear: Tokens.Pixel.ear, capsuleWidth: Tokens.Pixel.capsuleWidth),
              frame.containsScreenPoint(point) else { return false }
        if g.hasNotch { return point.x < g.notchRect.minX }
        return abs(point.x - g.cx) < Tokens.Pixel.heroWidth / 2 &&
            g.stagePoint(point).y < g.compactBottom - Tokens.Pixel.capsuleBand
    }
}
