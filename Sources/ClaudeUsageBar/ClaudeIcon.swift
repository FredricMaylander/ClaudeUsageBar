import AppKit
import SwiftUI

/// Renders a small pixel-art "orange Claude dude" icon for the menu bar.
/// Drawn with Core Graphics so the app has zero external image assets.
enum ClaudeIcon {

    /// Terracotta / salmon orange used for the body.
    private static let bodyColor = NSColor(red: 0.82, green: 0.50, blue: 0.36, alpha: 1.0)

    /// Menu bar icons render at ~18 pt tall. NSImage handles @2x/@3x automatically
    /// via its drawing handler, so we just describe the shape in logical points.
    static let menuBarIcon: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            draw(in: rect)
            return true
        }
        // Keep the orange color (otherwise macOS would tint it as a template image).
        image.isTemplate = false
        return image
    }()

    private static func draw(in rect: NSRect) {
        let W = rect.width
        let H = rect.height

        // All coordinates below are in an 18x18 grid; scale to the actual rect.
        let s = min(W, H) / 18.0
        func p(_ v: CGFloat) -> CGFloat { return v * s }

        bodyColor.setFill()

        // --- Main body (rounded rectangle) ---
        let body = NSRect(x: p(3), y: p(4), width: p(12), height: p(11))
        NSBezierPath(roundedRect: body, xRadius: p(1.2), yRadius: p(1.2)).fill()

        // --- Arms / side nubs (two tiny rectangles sticking out of the body) ---
        let armH = p(3)
        let armY = p(7.5)
        let armW = p(1.2)
        NSBezierPath(rect: NSRect(x: p(1.8), y: armY, width: armW, height: armH)).fill()
        NSBezierPath(rect: NSRect(x: p(15), y: armY, width: armW, height: armH)).fill()

        // --- Legs (two small rectangles below the body with a gap between) ---
        let legH = p(2.3)
        let legW = p(2.6)
        let legY = p(1.8)
        NSBezierPath(rect: NSRect(x: p(5), y: legY, width: legW, height: legH)).fill()
        NSBezierPath(rect: NSRect(x: p(10.4), y: legY, width: legW, height: legH)).fill()

        // --- Eyes: ">" on the left, "<" on the right ---
        NSColor.black.setStroke()
        let eyes = NSBezierPath()
        eyes.lineWidth = max(1.0, p(1.4))
        eyes.lineCapStyle = .round
        eyes.lineJoinStyle = .miter

        let eyeCY = p(10)          // vertical center of the eyes
        let eyeH  = p(1.8)         // half-height of the eye chevron
        let leftX1 = p(5.4), leftX2 = p(7.0)
        let rightX1 = p(12.6), rightX2 = p(11)

        // Left: ">"
        eyes.move(to: NSPoint(x: leftX1, y: eyeCY + eyeH))
        eyes.line(to: NSPoint(x: leftX2, y: eyeCY))
        eyes.line(to: NSPoint(x: leftX1, y: eyeCY - eyeH))

        // Right: "<"
        eyes.move(to: NSPoint(x: rightX1, y: eyeCY + eyeH))
        eyes.line(to: NSPoint(x: rightX2, y: eyeCY))
        eyes.line(to: NSPoint(x: rightX1, y: eyeCY - eyeH))

        eyes.stroke()
    }
}
