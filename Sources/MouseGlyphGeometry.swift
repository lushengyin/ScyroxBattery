import CoreGraphics

/// Shared vector geometry for the custom mouse indicator used in the popover
/// hero and the menu bar template icon.
///
/// The silhouette is designed in a 54×78 top-down space (mouse front at the
/// top). Callers map it into their own rect; `flipped` selects between
/// y-down (SwiftUI) and y-up (AppKit/CoreGraphics) coordinates.
enum MouseGlyphGeometry {
    static let designSize = CGSize(width: 54, height: 78)

    /// Top-down gaming-mouse body: rounded front, gentle palm taper at the
    /// back, symmetric around x = 27.
    static func bodyPath(in rect: CGRect, flipped: Bool) -> CGPath {
        let map = pointMapper(in: rect, flipped: flipped)
        let path = CGMutablePath()
        path.move(to: map(27, 1.8))
        path.addCurve(to: map(50.5, 19), control1: map(36.5, 1.8), control2: map(47, 7.5))
        path.addCurve(to: map(53, 44), control1: map(52.6, 27), control2: map(53.6, 35))
        path.addCurve(to: map(38.5, 72.8), control1: map(52.4, 58.5), control2: map(46.8, 68.5))
        path.addCurve(to: map(27, 76.2), control1: map(34.8, 74.9), control2: map(31, 76.2))
        path.addCurve(to: map(15.5, 72.8), control1: map(23, 76.2), control2: map(19.2, 74.9))
        path.addCurve(to: map(1, 44), control1: map(7.2, 68.5), control2: map(1.6, 58.5))
        path.addCurve(to: map(3.5, 19), control1: map(0.4, 35), control2: map(1.4, 27))
        path.addCurve(to: map(27, 1.8), control1: map(7, 7.5), control2: map(17.5, 1.8))
        path.closeSubpath()
        return path
    }

    /// Left/right button split plus the curved seam separating the buttons
    /// from the palm body.
    static func seamPath(in rect: CGRect, flipped: Bool) -> CGPath {
        let map = pointMapper(in: rect, flipped: flipped)
        let path = CGMutablePath()
        path.move(to: map(27, 4.2))
        path.addLine(to: map(27, 29.2))
        path.move(to: map(2.4, 26.4))
        path.addQuadCurve(to: map(51.6, 26.4), control: map(27, 31.2))
        return path
    }

    static let wheelCenter = CGPoint(x: 27, y: 13.5)
    static let wheelRecessSize = CGSize(width: 10.4, height: 17.5)
    static let wheelSize = CGSize(width: 4.6, height: 12.5)

    /// Two slim side buttons along the left flank.
    static let sideButtons: [CGRect] = [
        CGRect(x: 4.4, y: 35.2, width: 6.4, height: 2.2),
        CGRect(x: 4.0, y: 41.0, width: 6.4, height: 2.2)
    ]

    /// Classic lightning bolt in a 10×18 design space (y down).
    static func boltPath(in rect: CGRect, flipped: Bool) -> CGPath {
        let w = rect.width / 10, h = rect.height / 18
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let yy = flipped ? rect.minY + y * h : rect.maxY - y * h
            return CGPoint(x: rect.minX + x * w, y: yy)
        }
        let path = CGMutablePath()
        path.move(to: p(6.4, 0))
        path.addLine(to: p(1.2, 10.2))
        path.addLine(to: p(4.4, 10.2))
        path.addLine(to: p(3.4, 18))
        path.addLine(to: p(8.8, 7.4))
        path.addLine(to: p(5.4, 7.4))
        path.closeSubpath()
        return path
    }

    private static func pointMapper(
        in rect: CGRect,
        flipped: Bool
    ) -> (CGFloat, CGFloat) -> CGPoint {
        let sx = rect.width / designSize.width
        let sy = rect.height / designSize.height
        return { x, y in
            CGPoint(
                x: rect.minX + x * sx,
                y: flipped ? rect.minY + y * sy : rect.maxY - y * sy
            )
        }
    }
}
