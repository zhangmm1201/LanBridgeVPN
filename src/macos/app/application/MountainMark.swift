import AppKit

// The two ridges and sun from the app icon, redrawn for the menu bar.
func mountainMark(_ state: StateText) -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
        guard let g = NSGraphicsContext.current?.cgContext else { return false }
        g.saveGState()
        defer { g.restoreGState() }
        g.setLineCap(.round)
        g.setLineJoin(.round)
        g.setFillColor(NSColor.black.cgColor)
        g.setStrokeColor(NSColor.black.cgColor)
        let front = CGMutablePath()
        front.move(to: CGPoint(x: 1.6, y: 14.5))
        front.addLine(to: CGPoint(x: 5.65, y: 7.1))
        front.addCurve(
            to: CGPoint(x: 8.05, y: 7.1), control1: CGPoint(x: 6.45, y: 5.58),
            control2: CGPoint(x: 7.25, y: 5.58))
        front.addLine(to: CGPoint(x: 12.1, y: 14.5))
        let rear = CGMutablePath()
        rear.move(to: CGPoint(x: 7.65, y: 14.5))
        rear.addLine(to: CGPoint(x: 11.75, y: 9.9))
        rear.addCurve(
            to: CGPoint(x: 14.15, y: 9.9), control1: CGPoint(x: 12.55, y: 9),
            control2: CGPoint(x: 13.35, y: 9))
        rear.addLine(to: CGPoint(x: 18.4, y: 14.5))
        let filled = state == .online
        if filled {
            front.closeSubpath()
            rear.closeSubpath()
        }
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        g.setLineWidth(2)
        g.addPath(rear)
        g.drawPath(using: filled ? .fillStroke : .stroke)
        if filled {
            // Preserve a narrow valley of transparent space between the peaks.
            g.setBlendMode(.clear)
            g.setLineWidth(4.6)
            g.addPath(front)
            g.drawPath(using: .fillStroke)
            g.setBlendMode(.normal)
            g.setLineWidth(2)
        }
        g.addPath(front)
        g.drawPath(using: filled ? .fillStroke : .stroke)
        if state == .idle || filled {
            g.fillEllipse(in: CGRect(x: 11, y: 2.3, width: 4, height: 4))
        } else {
            for x in [11.0, 14.0, 17.0] {
                g.fillEllipse(in: CGRect(x: x - 1, y: 3.3, width: 2, height: 2))
            }
        }
        g.endTransparencyLayer()
        return true
    }
    image.isTemplate = true
    return image
}
