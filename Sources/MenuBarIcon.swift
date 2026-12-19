import AppKit
import CoreGraphics

/// Menu bar template icon: a top-down mouse silhouette whose interior fill
/// reflects the battery percentage, with a bolt for charging states.
///
/// Everything is drawn as vector paths (no SF Symbols, no system battery
/// glyph), so it stays crisp at both 1x and 2x menu bar scales and never
/// resembles the Mac's own battery indicator. As a template image, the system
/// tints its alpha mask for light/dark menu bars automatically.
enum MenuBarIcon {
    static let canvasHeight: CGFloat = 18

    static func image(
        percent: Int?,
        charging: Bool,
        inferredCharging: Bool,
        active: Bool
    ) -> NSImage {
        let hasBolt = charging || inferredCharging
        let margin: CGFloat = 0.8
        let bodyWidth: CGFloat = 11.4
        let boltGap: CGFloat = hasBolt ? 1.4 : 0
        let boltWidth: CGFloat = hasBolt ? 4.6 : 0
        let trailing: CGFloat = hasBolt ? 0.7 : margin
        let canvasSize = NSSize(
            width: margin + bodyWidth + boltGap + boltWidth + trailing,
            height: canvasHeight
        )

        let fraction: CGFloat
        if active, let percent {
            fraction = CGFloat(max(0, min(100, percent))) / 100
        } else {
            fraction = 0
        }

        let boltRect = CGRect(
            x: margin + bodyWidth + boltGap,
            y: (canvasHeight - 9.0) / 2,
            width: boltWidth,
            height: 9.0
        )

        let image = NSImage(size: canvasSize, flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            draw(
                in: cg,
                bodyRect: CGRect(
                    x: margin,
                    y: margin,
                    width: bodyWidth,
                    height: canvasHeight - margin * 2
                ),
                boltRect: boltRect,
                fraction: fraction,
                charging: charging,
                inferredCharging: inferredCharging,
                active: active
            )
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "鼠标电量"
        return image
    }

    private static func draw(
        in cg: CGContext,
        bodyRect: CGRect,
        boltRect: CGRect,
        fraction: CGFloat,
        charging: Bool,
        inferredCharging: Bool,
        active: Bool
    ) {
        let baseAlpha: CGFloat = active ? (inferredCharging ? 0.84 : 1.0) : 0.4
        let tint = NSColor.black

        let bodyPath = MouseGlyphGeometry.bodyPath(in: bodyRect, flipped: false)

        // Battery fill rises from the bottom of the mouse body. Kept as a
        // translucent alpha so the unfilled upper part stays visually lighter.
        if fraction > 0 {
            cg.saveGState()
            cg.addPath(bodyPath)
            cg.clip()
            let fillAlpha = baseAlpha * (inferredCharging ? 0.34 : 0.46)
            cg.setFillColor(tint.withAlphaComponent(fillAlpha).cgColor)
            cg.fill(CGRect(
                x: bodyRect.minX,
                y: bodyRect.minY,
                width: bodyRect.width,
                height: bodyRect.height * fraction
            ))
            cg.restoreGState()
        }

        let top = bodyRect.maxY
        let midX = bodyRect.midX
        let seamY = bodyRect.minY + bodyRect.height * 0.64
        let wheelSize = CGSize(width: 2.1, height: 3.0)
        let wheelCenterY = seamY + (top - seamY) * 0.46
        let wheelRect = CGRect(
            x: midX - wheelSize.width / 2,
            y: wheelCenterY - wheelSize.height / 2,
            width: wheelSize.width,
            height: wheelSize.height
        )
        let wheelPath = CGPath(
            roundedRect: wheelRect,
            cornerWidth: wheelSize.width / 2,
            cornerHeight: wheelSize.width / 2,
            transform: nil
        )

        // Button split (two short segments framing the wheel) + curved seam.
        cg.setStrokeColor(tint.withAlphaComponent(baseAlpha).cgColor)
        cg.setLineWidth(1.2)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.move(to: CGPoint(x: midX, y: top - 0.55))
        cg.addLine(to: CGPoint(x: midX, y: wheelRect.maxY + 0.5))
        cg.move(to: CGPoint(x: midX, y: wheelRect.minY - 0.5))
        cg.addLine(to: CGPoint(x: midX, y: seamY + 0.2))

        let seamPath = CGMutablePath()
        seamPath.move(to: CGPoint(x: bodyRect.minX + 0.8, y: seamY + 0.15))
        seamPath.addQuadCurve(
            to: CGPoint(x: bodyRect.maxX - 0.8, y: seamY + 0.15),
            control: CGPoint(x: midX, y: seamY - 0.65)
        )
        cg.addPath(seamPath)
        cg.strokePath()

        // Scroll wheel: solid capsule so it stays legible at 16–18pt.
        cg.setFillColor(tint.withAlphaComponent(baseAlpha * (inferredCharging ? 0.74 : 1.0)).cgColor)
        cg.addPath(wheelPath)
        cg.fillPath()

        // Body outline drawn last for a crisp silhouette.
        cg.setStrokeColor(tint.withAlphaComponent(baseAlpha).cgColor)
        cg.setLineWidth(1.5)
        cg.setLineJoin(.round)
        cg.setLineCap(.round)
        cg.addPath(bodyPath)
        cg.strokePath()

        if charging || inferredCharging {
            let boltPath = MouseGlyphGeometry.boltPath(in: boltRect, flipped: false)
            if charging {
                cg.setFillColor(tint.withAlphaComponent(baseAlpha).cgColor)
                cg.addPath(boltPath)
                cg.fillPath()
            } else {
                // Inferred dock charging: outlined bolt, matching the popover.
                cg.setStrokeColor(tint.withAlphaComponent(baseAlpha * 0.92).cgColor)
                cg.setLineWidth(1.15)
                cg.setLineJoin(.round)
                cg.setLineCap(.round)
                cg.addPath(boltPath)
                cg.strokePath()
            }
        }
    }
}
