import AppKit
import HeadroomCore

enum MenuBarIconRenderer {
    static func usageNSColor(used: Double, reserved: Bool = false) -> NSColor {
        if reserved { return NSColor(srgbRed: 0.58, green: 0.58, blue: 0.64, alpha: 0.9) }
        if used >= 90 { return NSColor(srgbRed: 1.00, green: 0.35, blue: 0.37, alpha: 1.0) }
        if used >= 75 { return NSColor(srgbRed: 1.00, green: 0.66, blue: 0.22, alpha: 1.0) }
        if used >= 45 { return NSColor(srgbRed: 0.28, green: 0.62, blue: 1.00, alpha: 1.0) }
        return NSColor(srgbRed: 0.23, green: 0.82, blue: 0.52, alpha: 1.0)
    }

    static func render(snapshot: HeadroomSnapshot, preferences: HeadroomPreferences) -> NSImage {
        let semantic = preferences.useSemanticColors
        switch preferences.iconMode {
        case .vendorRings:
            return renderVendorRings(snapshot: snapshot, semantic: semantic)
        case .microGrid2x2:
            return renderMicroGrid(snapshot: snapshot, semantic: semantic)
        case .singleConcentric:
            return renderSingleConcentric(snapshot: snapshot, semantic: semantic)
        case .ringPlusPercent:
            return renderRingPlusPercent(snapshot: snapshot, semantic: semantic)
        }
    }

    private static func renderVendorRings(snapshot: HeadroomSnapshot, semantic: Bool) -> NSImage {
        let summaries = snapshot.vendorSummaries
        let count = max(1, summaries.count)
        let d: CGFloat = 11.5
        let gap: CGFloat = 3.5
        let pad: CGFloat = 2.0
        let width = pad * 2 + CGFloat(count) * d + CGFloat(max(0, count - 1)) * gap
        let size = NSSize(width: width, height: 18)

        let image = NSImage(size: size, flipped: false) { rect in
            if summaries.isEmpty {
                drawRing(
                    center: NSPoint(x: rect.midX, y: rect.midY),
                    diameter: d,
                    lineWidth: 2.1,
                    fraction: 0,
                    color: semantic ? NSColor.secondaryLabelColor : .black,
                    trackAlpha: 0.28
                )
                return true
            }
            for (i, item) in summaries.enumerated() {
                let cx = pad + d / 2 + CGFloat(i) * (d + gap)
                let color: NSColor = semantic
                    ? usageNSColor(used: item.usedPercent, reserved: item.isReserved)
                    : .black
                drawRing(
                    center: NSPoint(x: cx, y: rect.midY),
                    diameter: d,
                    lineWidth: 2.2,
                    fraction: item.usedPercent / 100.0,
                    color: color,
                    trackAlpha: semantic ? 0.24 : 0.28
                )
            }
            return true
        }
        image.isTemplate = !semantic
        return image
    }

    private static func renderMicroGrid(snapshot: HeadroomSnapshot, semantic: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let top = snapshot.topFourSeats
        let d: CGFloat = 6.8
        let offsets: [(CGFloat, CGFloat)] = [(-4.2, 4.2), (4.2, 4.2), (-4.2, -4.2), (4.2, -4.2)]

        let image = NSImage(size: size, flipped: false) { rect in
            for (idx, off) in offsets.enumerated() {
                let center = NSPoint(x: rect.midX + off.0, y: rect.midY + off.1)
                if idx < top.count {
                    let seat = top[idx]
                    let used = seat.reading.window7d?.used ?? seat.reading.window5h?.used ?? 0
                    let color: NSColor = semantic
                        ? usageNSColor(used: used, reserved: seat.score.isReserved)
                        : .black
                    drawRing(
                        center: center,
                        diameter: d,
                        lineWidth: 1.7,
                        fraction: used / 100.0,
                        color: color,
                        trackAlpha: semantic ? 0.25 : 0.28
                    )
                } else {
                    drawRing(
                        center: center,
                        diameter: d,
                        lineWidth: 1.4,
                        fraction: 0,
                        color: semantic ? NSColor.secondaryLabelColor : .black,
                        trackAlpha: 0.16
                    )
                }
            }
            return true
        }
        image.isTemplate = !semantic
        return image
    }

    private static func renderSingleConcentric(snapshot: HeadroomSnapshot, semantic: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let seat = snapshot.bestSeat ?? snapshot.seats.first
        let w7 = seat?.reading.window7d?.used ?? 0
        let w5 = seat?.reading.window5h
        let isRes = seat?.score.isReserved ?? false

        let image = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let outerColor: NSColor = semantic ? usageNSColor(used: w7, reserved: isRes) : .black
            drawRing(
                center: center,
                diameter: 15.0,
                lineWidth: 2.2,
                fraction: w7 / 100.0,
                color: outerColor,
                trackAlpha: 0.25
            )
            if let w5, w5.isActiveShortWindow {
                let innerColor: NSColor = semantic ? usageNSColor(used: w5.used) : .black
                drawRing(
                    center: center,
                    diameter: 8.6,
                    lineWidth: 1.8,
                    fraction: w5.used / 100.0,
                    color: innerColor,
                    trackAlpha: 0.22
                )
            }
            return true
        }
        image.isTemplate = !semantic
        return image
    }

    private static func renderRingPlusPercent(snapshot: HeadroomSnapshot, semantic: Bool) -> NSImage {
        let seat = snapshot.bestSeat ?? snapshot.seats.first
        let used = seat?.reading.window7d?.used ?? seat?.reading.window5h?.used ?? 0
        let isRes = seat?.score.isReserved ?? false
        let label = seat == nil ? "—" : "\(Int(used.rounded()))%"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let textColor: NSColor = semantic ? .labelColor : .black
        let attr = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: textColor])
        let textSize = attr.size()
        let ringD: CGFloat = 12.5
        let width = 2 + ringD + 4 + ceil(textSize.width) + 2
        let size = NSSize(width: width, height: 18)

        let image = NSImage(size: size, flipped: false) { rect in
            let ringColor: NSColor = semantic ? usageNSColor(used: used, reserved: isRes) : .black
            drawRing(
                center: NSPoint(x: 2 + ringD / 2, y: rect.midY),
                diameter: ringD,
                lineWidth: 2.0,
                fraction: used / 100.0,
                color: ringColor,
                trackAlpha: 0.26
            )
            attr.draw(at: NSPoint(x: 2 + ringD + 4, y: rect.midY - textSize.height / 2))
            return true
        }
        image.isTemplate = !semantic
        return image
    }

    private static func drawRing(
        center: NSPoint,
        diameter: CGFloat,
        lineWidth: CGFloat,
        fraction: Double,
        color: NSColor,
        trackAlpha: CGFloat
    ) {
        let radius = diameter / 2 - lineWidth / 2
        let f = min(max(fraction, 0), 1)

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360, clockwise: false)
        track.lineWidth = lineWidth
        color.withAlphaComponent(trackAlpha).setStroke()
        track.stroke()

        if f > 0.005 {
            let sweep = max(f * 360.0, 18.0)
            let arc = NSBezierPath()
            arc.appendArc(
                withCenter: center,
                radius: radius,
                startAngle: 90,
                endAngle: 90 - CGFloat(min(360.0, sweep)),
                clockwise: true
            )
            arc.lineWidth = lineWidth
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
        }
    }
}
