import AppKit
import SwiftUI

/// Monochrome Porthole aperture-and-colon mark for the menu bar and popover header.
struct PortholeMark: View {
    var size: CGFloat = 16

    var body: some View {
        let scale = size / 18.0
        let ringDiameter = 13.5 * scale
        let strokeWidth = 2.0 * scale
        let dotDiameter = 2.9 * scale
        let dotOffset = 2.25 * scale

        ZStack {
            Circle()
                .stroke(lineWidth: strokeWidth)
                .frame(width: ringDiameter, height: ringDiameter)

            Circle()
                .frame(width: dotDiameter, height: dotDiameter)
                .offset(y: -dotOffset)

            Circle()
                .frame(width: dotDiameter, height: dotDiameter)
                .offset(y: dotOffset)
        }
        .frame(width: size, height: size)
    }

    /// Loads `MenuBarIconTemplate` as an 18×18 template `NSImage` from `Bundle.main`,
    /// falling back to programmatic vector drawing when running unbundled (`swift run`).
    @MainActor
    static let menuBarTemplateImage: NSImage = {
        if let bundled = Bundle.main.image(forResource: NSImage.Name("MenuBarIconTemplate")) {
            let image = (bundled.copy() as? NSImage) ?? bundled
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            return image
        }

        let fallback = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let ring = NSBezierPath(ovalIn: NSRect(x: 9.0 - 6.75, y: 9.0 - 6.75, width: 13.5, height: 13.5))
            ring.lineWidth = 2.0
            ring.stroke()

            let dotRadius: CGFloat = 1.45
            let topDot = NSBezierPath(
                ovalIn: NSRect(x: 9.0 - dotRadius, y: 11.25 - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
            )
            let bottomDot = NSBezierPath(
                ovalIn: NSRect(x: 9.0 - dotRadius, y: 6.75 - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
            )
            topDot.fill()
            bottomDot.fill()
            return true
        }
        fallback.isTemplate = true
        return fallback
    }()
}
