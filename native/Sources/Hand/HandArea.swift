import AppKit

/// Temporary selection surface on one display. It owns the drag, so the target app never receives a click.
final class HandArea: NSView {
    var finished: (CGRect?) -> Void = { _ in }
    var hint = ""
    private var start: CGPoint?
    private var crop: CGRect?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        crop = nil
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        crop = HandLayout.area(from: start, to: convert(event.locationInWindow, from: nil), within: bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        start = nil
        finished(crop.flatMap { window?.convertToScreen(convert($0, to: nil)) })
    }
    override func rightMouseDown(with event: NSEvent) { finished(nil) }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.option) ? 1 : 12
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch event.keyCode {
        case KeyRouter.Code.left: dx = -step
        case KeyRouter.Code.right: dx = step
        case KeyRouter.Code.up: dy = step
        case KeyRouter.Code.down: dy = -step
        case KeyRouter.Code.ret:
            if let crop { finished(window?.convertToScreen(convert(crop, to: nil))) }
            return
        default: super.keyDown(with: event); return
        }
        let size = CGSize(width: min(240, bounds.width), height: min(60, bounds.height))
        var rect = crop ?? CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                  width: size.width, height: size.height)
        if event.modifierFlags.contains(.shift) {
            rect.size.width = min(max(12, rect.width + dx), bounds.maxX - rect.minX)
            rect.size.height = min(max(10, rect.height + dy), bounds.maxY - rect.minY)
        } else {
            rect.origin.x = min(max(bounds.minX, rect.minX + dx), bounds.maxX - rect.width)
            rect.origin.y = min(max(bounds.minY, rect.minY + dy), bounds.maxY - rect.height)
        }
        crop = rect
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shade = NSBezierPath(rect: bounds)
        if let crop { shade.append(NSBezierPath(rect: crop)); shade.windingRule = .evenOdd }
        Tokens.Hand.dim.nsColor.setFill()
        shade.fill()
        if let crop {
            Tokens.Hand.mint.nsColor.setStroke()
            let border = NSBezierPath(rect: crop)
            border.lineWidth = Tokens.Hand.border
            border.stroke()
        } else if start == nil {
            let title = NSAttributedString(string: hint, attributes: [
                .font: NSFont.systemFont(ofSize: Tokens.Hand.hintSize, weight: .medium), .foregroundColor: NSColor.white
            ])
            let box = CGRect(x: bounds.midX - title.size().width / 2, y: bounds.midY - 8,
                             width: title.size().width, height: title.size().height)
            Tokens.Hand.hintBackground.nsColor.setFill()
            NSBezierPath(roundedRect: box.insetBy(dx: -Tokens.Hand.edge, dy: -Tokens.Hand.buttonRadius), xRadius: Tokens.Hand.buttonX, yRadius: Tokens.Hand.buttonX).fill()
            title.draw(in: box)
        }
    }
}
