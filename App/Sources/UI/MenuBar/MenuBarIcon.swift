import AppKit

/// Draws the menu bar icon as an 18 pt template image, so it follows the menu bar's
/// appearance. At rest it is the brand artwork (Design/MenubarIcon.svg): a half-strength ring
/// around the looping voice line. While dictating, that line morphs into the live voice line.
enum MenuBarIcon {
    static let size = NSSize(width: 18, height: 18)

    // Artwork geometry, on its 460 pt artboard: a ring (radius 215, 30 pt stroke at 50%)
    // around the voice line (35 pt stroke).
    private static let artboard: CGFloat = 460
    private static let artRingRadius: CGFloat = 215
    private static let artRingStroke: CGFloat = 30
    private static let artLineStroke: CGFloat = 35
    private static let artLine = "M75.9559 183.47C82.4539 171.167 90.1039 159.296 98.4649 148.793C106.826 138.29 115.898 129.164 125.114 122.153C134.339 115.142 143.708 110.255 152.663 107.897C161.609 105.548 170.141 105.728 177.728 108.491C185.315 111.254 191.966 116.591 197.312 124.151C202.658 131.702 206.69 141.476 209.246 152.78C211.811 164.075 212.882 176.891 212.54 190.31C212.189 203.729 210.425 217.742 207.491 231.341C204.566 244.94 200.489 258.107 195.701 269.915C190.913 281.714 185.414 292.145 179.771 300.452C174.119 308.768 168.314 314.96 162.941 318.605C157.559 322.259 152.609 323.375 148.586 321.908C144.572 320.45 141.494 316.418 139.721 310.154C137.948 303.899 137.48 295.43 138.497 285.431C139.505 275.432 141.998 263.912 145.922 251.798C149.837 239.675 155.183 226.958 161.681 214.664C168.179 202.37 175.829 190.499 184.19 179.996C192.551 169.493 201.614 160.367 210.839 153.356C220.055 146.345 229.433 141.449 238.379 139.1C247.334 136.742 255.857 136.931 263.444 139.694C271.04 142.457 277.682 147.794 283.028 155.345C288.374 162.905 292.415 172.679 294.971 183.974C297.527 195.278 298.607 208.094 298.256 221.513C297.914 234.932 296.141 248.945 293.216 262.544C290.291 276.134 286.205 289.31 281.417 301.109C276.629 312.917 271.139 323.339 265.487 331.655C259.835 339.962 254.039 346.154 248.657 349.808C243.275 353.462 238.325 354.578 234.302 353.111C230.288 351.653 227.21 347.612 225.437 341.357C223.664 335.102 223.196 326.633 224.213 316.634C225.23 306.635 227.723 295.115 231.638 282.992C235.553 270.878 240.899 258.161 247.397 245.867C253.895 233.564 261.545 221.693 269.906 211.19C278.267 200.687 287.33 191.561 296.555 184.55C305.78 177.539 315.149 172.652 324.104 170.294C333.05 167.945 341.573 168.134 349.169 170.897C356.756 173.66 363.407 178.988 368.753 186.548C374.099 194.108 378.131 203.873 380.687 215.177C383.243 226.472 384.323 239.288 383.981 252.707C383.63 266.135 381.857 280.139 378.932 293.738"

    /// The in-app voice line's shapes fill this fraction of the ring (see VoiceLine).
    static let liveScale: CGFloat = 0.84

    /// The artwork's line, resampled to evenly spaced points in ring units (1 = the ring's
    /// radius, y up), matching the live line's point count so the two can morph.
    static let restPoints: [CGPoint] = {
        let center = artboard / 2
        let points = SVGPath.flatten(SVGPath.parse(artLine)).map {
            CGPoint(x: ($0.x - center) / artRingRadius, y: -($0.y - center) / artRingRadius)
        }
        return SVGPath.resample(points, count: 97)
    }()

    /// Converts live voice-line points (its unit disc) to ring units.
    static func ringUnits(_ points: [CGPoint]) -> [CGPoint] {
        points.map { CGPoint(x: $0.x * liveScale, y: $0.y * liveScale) }
    }

    /// - Parameters:
    ///   - points: the line in ring units (y up).
    ///   - arc: the visible part of the line as (start, length) fractions, for the working spinner.
    ///   - dot: 0…1 size of the exclamation dot.
    static func image(points: [CGPoint], arc: (start: Double, length: Double)? = nil, dot: Double = 0) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = rect.width / artboard
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let ringRadius = artRingRadius * scale
            let lineWidth = artLineStroke * scale

            context.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            context.setLineWidth(artRingStroke * scale)
            context.strokeEllipse(in: CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))

            var visible = points
            if let arc, points.count > 1 {
                let count = points.count - 1
                let start = Int((arc.start.truncatingRemainder(dividingBy: 1)) * Double(count))
                let length = max(2, Int(arc.length * Double(count)))
                visible = (0...length).map { points[(start + $0) % count] }
            }
            let path = CGMutablePath()
            for (index, p) in visible.enumerated() {
                let point = CGPoint(x: center.x + p.x * ringRadius, y: center.y + p.y * ringRadius)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.addPath(path)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()

            if dot > 0.01 {
                let radius = lineWidth * 0.9 * dot
                let dotCenter = CGPoint(x: center.x, y: center.y - 0.52 * liveScale * ringRadius)
                context.setFillColor(NSColor.black.cgColor)
                context.fillEllipse(in: CGRect(x: dotCenter.x - radius, y: dotCenter.y - radius, width: radius * 2, height: radius * 2))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    static func blend(_ a: [CGPoint], _ b: [CGPoint], _ t: Double) -> [CGPoint] {
        guard t > 0.001 else { return a }
        guard t < 0.999 else { return b }
        return zip(a, b).map { VoiceLineShapes.mix($0, $1, t) }
    }
}

/// The small subset of SVG path data the brand artwork uses: absolute M, L, C and Z.
enum SVGPath {
    enum Segment {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
    }

    static func parse(_ data: String) -> [Segment] {
        var segments: [Segment] = []
        let scanner = Scanner(string: data)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n\t")
        var command: Character = "M"
        func point() -> CGPoint { CGPoint(x: scanner.scanDouble() ?? 0, y: scanner.scanDouble() ?? 0) }
        while !scanner.isAtEnd {
            let mark = scanner.currentIndex
            if let letter = scanner.scanCharacter(), letter.isLetter {
                command = letter
                if letter == "Z" || letter == "z" { continue }
            } else {
                scanner.currentIndex = mark
            }
            switch command {
            case "M": segments.append(.move(point())); command = "L"
            case "L": segments.append(.line(point()))
            case "C": segments.append(.curve(point(), point(), point()))
            default: return segments
            }
        }
        return segments
    }

    /// Points along the path (curves sampled finely).
    static func flatten(_ segments: [Segment], samplesPerCurve: Int = 24) -> [CGPoint] {
        var points: [CGPoint] = []
        var current = CGPoint.zero
        for segment in segments {
            switch segment {
            case .move(let p), .line(let p):
                points.append(p)
                current = p
            case .curve(let c1, let c2, let end):
                for i in 1...samplesPerCurve {
                    let t = CGFloat(i) / CGFloat(samplesPerCurve), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    points.append(CGPoint(
                        x: a * current.x + b * c1.x + c * c2.x + d * end.x,
                        y: a * current.y + b * c1.y + c * c2.y + d * end.y))
                }
                current = end
            }
        }
        return points
    }

    /// `count` points evenly spaced by arc length along a polyline.
    static func resample(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard points.count > 1, count > 1 else { return points }
        var lengths: [CGFloat] = [0]
        for i in 1..<points.count {
            lengths.append(lengths[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y))
        }
        let total = lengths.last ?? 0
        var result: [CGPoint] = []
        var j = 1
        for k in 0..<count {
            let target = total * CGFloat(k) / CGFloat(count - 1)
            while j < points.count - 1, lengths[j] < target { j += 1 }
            let span = max(lengths[j] - lengths[j - 1], .ulpOfOne)
            let t = min(max((target - lengths[j - 1]) / span, 0), 1)
            result.append(VoiceLineShapes.mix(points[j - 1], points[j], Double(t)))
        }
        return result
    }
}
