import SwiftUI

/// Time of the start sequence. A busy moment at launch delays it instead of skipping a part.
struct LaunchIntroClock {
    private(set) var t = 0.0
    private var last: Date?

    mutating func advance(to now: Date) -> Double {
        if let last, now > last { t += min(now.timeIntervalSince(last), 1.0 / 30) }
        last = now
        return t
    }
}

/// Start sequence, drawn from the Luxbrake logo: a bright light, four filters that each
/// take one step of it away, and the stack that unfolds like the arms of a drone. The arc
/// then closes and becomes the spot ring of the Meter tab.
///
/// A pure function of the time `t` in seconds, so every frame can be rendered and checked.
/// Draws the night background itself and clears it at the end; it goes on top of the app.
/// The light only swells once, softly and never over the whole screen.
struct LaunchIntroFrame: View {
    static let duration = 2.4
    static let reducedDuration = 1.5

    let t: Double
    /// Centre of the spot ring in the Meter tab. Without one the logo fades out in its place.
    var target: CGPoint?
    /// Reduce Motion: the logo stands and fades, nothing moves.
    var isReduced = false

    // Beats in seconds
    private static let clicks = [0.46, 0.64, 0.82, 1.00]
    private static let flight = 0.30
    private static let unfold = 1.06
    private static let name = 1.24
    private static let morph = (1.84, 2.18)
    static let uncover = (1.92, 2.32)
    /// When the logo sets off for the ring; from here on the target must not change.
    static let departure = morph.0 - 0.04
    /// Reduce Motion: when the logo and the night begin to fade.
    static let reducedUncover = 1.0
    /// A moment in which the finished logo stands still.
    private static let still = 1.80

    /// Radius and line width of the spot ring in the Meter tab.
    private static let ringRadius = 23.0, ringWidth = 2.0
    private static let logoRadius = 122.0

    private typealias RGB = (Double, Double, Double)
    private static let amber: RGB = (1, 0.690, 0.125)
    private static let light: RGB = (1, 0.93, 0.80)
    private static let warm: RGB = (1, 0.80, 0.46)
    private static let nightTop: RGB = (0.137, 0.173, 0.290), nightBottom: RGB = (0.039, 0.051, 0.094)
    /// The four filters of the logo, from light to dark, with their corners.
    private static let filters: [(color: RGB, x: Double, y: Double)] = [
        ((0.863, 0.863, 0.878), -1, -1), ((0.576, 0.580, 0.604), 1, -1),
        ((0.333, 0.341, 0.373), -1, 1), ((0.082, 0.090, 0.122), 1, 1),
    ]

    var body: some View {
        Canvas { g, size in
            if isReduced {
                Self.fading(g, 1 - smooth(ramp(Self.reducedUncover, Self.reducedDuration))) {
                    Scene(t: Self.still, target: nil).draw($0, size, appearing: smooth(ramp(0, 0.3)))
                }
            } else {
                Scene(t: t, target: target).draw(g, size, appearing: 1)
            }
        }
    }

    private func ramp(_ a: Double, _ b: Double) -> Double { Self.ramp(t, a, b) }
    private func smooth(_ x: Double) -> Double { Self.smooth(x) }

    private static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    private static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
    private static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }
    private static func mix(_ a: RGB, _ b: RGB, _ p: Double) -> RGB { (mix(a.0, b.0, p), mix(a.1, b.1, p), mix(a.2, b.2, p)) }
    private static func color(_ c: RGB) -> Color { Color(red: c.0, green: c.1, blue: c.2) }
    /// A fixed random number from 0 to 1.
    private static func random(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i) * 127.1 + Double(k) * 311.7) * 43758.5453
        return v - v.rounded(.down)
    }
    /// From 0 to 1 with a little overshoot, `s` seconds after the start.
    private static func spring(_ s: Double, damping: Double, speed: Double) -> Double {
        s <= 0 ? 0 : 1 - exp(-damping * s) * (cos(speed * s) + damping / speed * sin(speed * s))
    }

    /// Fades a drawing as one picture; its parts do not shine through each other.
    private static func fading(_ g: GraphicsContext, _ opacity: Double, _ draw: (GraphicsContext) -> Void) {
        guard opacity > 0 else { return }
        guard opacity < 1 else { return draw(g) }
        var g = g
        g.opacity = opacity
        g.drawLayer { draw($0) }
    }

    /// Brightness of the light: 1 is full, every filter halves it.
    private static func level(_ t: Double) -> Double {
        clicks.reduce(smooth(ramp(t, 0, 0.36))) { $0 * (1 - 0.5 * smooth(ramp(t, $1 - 0.03, $1 + 0.07))) }
    }

    /// One moment of the sequence.
    private struct Scene {
        let t: Double
        let target: CGPoint?

        private func ramp(_ a: Double, _ b: Double) -> Double { LaunchIntroFrame.ramp(t, a, b) }

        /// - Parameter appearing: opacity of the logo and the glow of the night, for Reduce Motion.
        func draw(_ g: GraphicsContext, _ size: CGSize, appearing: Double) {
            let m = target == nil ? 0 : smooth(ramp(morph.0, morph.1))
            let fade = smooth(ramp(uncover.0, uncover.1))
            let home = CGPoint(x: size.width / 2, y: size.height * 0.43)
            let end = target ?? home
            let c = CGPoint(x: mix(home.x, end.x, m), y: mix(home.y, end.y, m))
            let r = mix(logoRadius, ringRadius, m)
            let k = r / 364
            let level = LaunchIntroFrame.level(t)

            // The night: calm once the light is tamed, gone when the app shows.
            var night = g
            night.opacity = 1 - fade
            let whole = Path(CGRect(origin: .zero, size: size))
            night.fill(whole, with: .color(color(nightBottom)))
            // Starts as one flat colour, so that a launch screen can match it.
            // With Reduce Motion `t` stands still and `appearing` follows the real time.
            night.opacity *= smooth(ramp(0, 0.3)) * appearing
            night.fill(whole, with: .radialGradient(
                Gradient(colors: [color(nightTop), color(nightBottom)]),
                center: CGPoint(x: size.width / 2, y: size.height * 0.35), startRadius: 0, endRadius: size.height * 0.62))

            fading(g, appearing * (target == nil ? 1 - fade : 1)) { logo in
                drawLight(logo, c, level: level, size: size)
                drawDust(logo, c, level: level, size: size)
                drawArc(logo, c, r, level: level, m: m)
                fading(logo, 1 - smooth(LaunchIntroFrame.ramp(m, 0.15, 0.75))) { drawFilters($0, c, k, m: m) }
                // The spot is found.
                if target != nil {
                    glow(logo, c, 70, amber, 0.45 * smooth(ramp(morph.1 - 0.1, morph.1)) * (1 - smooth(ramp(morph.1, duration))))
                }
                drawName(logo, CGPoint(x: size.width / 2, y: home.y + 184), size: size)
            }
        }

        // MARK: Light

        private func glow(_ g: GraphicsContext, _ p: CGPoint, _ radius: Double, _ tint: RGB, _ alpha: Double) {
            guard alpha > 0.003, radius > 0 else { return }
            var l = g
            l.blendMode = .plusLighter
            let stops = [(0, 1), (0.12, 0.72), (0.28, 0.38), (0.5, 0.14), (0.75, 0.035), (1, 0)].map {
                Gradient.Stop(color: color(tint).opacity(alpha * $0.1), location: $0.0)
            }
            l.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)),
                   with: .radialGradient(Gradient(stops: stops), center: p, startRadius: 0, endRadius: radius))
        }

        private func drawLight(_ g: GraphicsContext, _ c: CGPoint, level: Double, size: CGSize) {
            let rest = 1 - smooth(ramp(unfold - 0.04, unfold + 0.16)) // What is left goes into the hub.
            let strength = level * rest
            guard strength > 0.002 else { return }
            glow(g, c, 430, amber, 0.62 * strength)
            glow(g, c, 230, light, 0.55 * strength)

            // Shafts of light, turning slowly.
            var rays = g
            rays.blendMode = .plusLighter
            rays.addFilter(.blur(radius: 7))
            for i in 0..<16 {
                let a = Double(i) / 16 * 2 * .pi + 0.35 * t + 0.25 * random(i, 1)
                let width = 0.035 + 0.06 * random(i, 2), length = 190 + 260 * random(i, 3)
                var p = Path()
                p.move(to: c)
                p.addLine(to: CGPoint(x: c.x + length * cos(a - width), y: c.y + length * sin(a - width)))
                p.addLine(to: CGPoint(x: c.x + length * cos(a + width), y: c.y + length * sin(a + width)))
                p.closeSubpath()
                rays.fill(p, with: .radialGradient(
                    Gradient(colors: [color(warm).opacity(0.46 * strength), color(amber).opacity(0)]),
                    center: c, startRadius: 20, endRadius: length))
            }
            let core = 15 + 31 * smooth(ramp(0, 0.36)) - 24 * smooth(ramp(clicks[0], clicks[3] + 0.08))
            glow(g, c, core * 2.6, light, min(1, 1.6 * sqrt(level)) * rest)
            var sun = g
            sun.opacity = min(1, 1.5 * sqrt(level)) * rest
            sun.addFilter(.blur(radius: 2.5))
            sun.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: 2 * core, height: 2 * core)),
                     with: .color(color(mix(amber, (1, 0.98, 0.94), min(1, 0.25 + level)))))
        }

        /// Dust racing out of the light. Every filter brakes it; its streaks are the motion blur.
        private func drawDust(_ g: GraphicsContext, _ c: CGPoint, level: Double, size: CGSize) {
            let visible = smooth(ramp(0.04, 0.3)) * (1 - smooth(ramp(unfold + 0.1, name + 0.3)))
            guard visible > 0 else { return }
            // Way travelled so far: the sum of the speed.
            let steps = max(1, Int(t * 240)), way = (0..<steps).reduce(0.0) { $0 + LaunchIntroFrame.level(Double($1) / 240) } / 240
            var d = g
            d.blendMode = .plusLighter
            for i in 0..<230 {
                let a = random(i, 1) * 2 * .pi, start = random(i, 2)
                let depth = (start + 1.15 * way).truncatingRemainder(dividingBy: 1)
                func reach(_ q: Double) -> Double { (18 + 46 * random(i, 3)) / max(0.06, 1 - q) }
                let to = reach(depth), from = reach(max(0, depth - 0.085 * level - 0.002))
                let near = pow(depth, 1.3)
                guard to > 40 else { continue }
                var line = Path()
                line.move(to: CGPoint(x: c.x + from * cos(a), y: c.y + from * sin(a)))
                line.addLine(to: CGPoint(x: c.x + to * cos(a), y: c.y + to * sin(a)))
                d.stroke(line, with: .color(color(mix(amber, light, random(i, 4))).opacity(visible * near * (0.25 + 0.6 * sqrt(level)))),
                         style: StrokeStyle(lineWidth: 0.6 + 2.0 * near, lineCap: .round))
            }
        }

        // MARK: Logo

        /// The open arc grows by a quarter with every filter and closes to the ring at the end.
        private func drawArc(_ g: GraphicsContext, _ c: CGPoint, _ r: Double, level: Double, m: Double) {
            // A ring of light runs outwards with every click.
            for click in clicks where t > click && t < click + 0.45 {
                let p = (t - click) / 0.45, radius = 84 + 190 * (1 - pow(1 - p, 2.4))
                g.stroke(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)),
                         with: .color(color(amber).opacity(0.5 * pow(1 - p, 2))), lineWidth: 0.5 + 5 * (1 - p))
            }

            let grown = clicks.reduce(0.0) { $0 + spring(t - $1, damping: 17, speed: 15) } / 4
            let half = mix(150, 180, m), width = mix(74 * logoRadius / 364, ringWidth, m)
            func arc(_ a: Double, _ b: Double) -> Path {
                var p = Path()
                p.addArc(center: c, radius: r, startAngle: .degrees(a - 90), endAngle: .degrees(b - 90), clockwise: false)
                return p
            }
            let style = StrokeStyle(lineWidth: width, lineCap: .round)
            let track = smooth(ramp(0.2, 0.44)) * (1 - ramp(clicks[3], clicks[3] + 0.2))
            if track > 0 {
                g.stroke(arc(-half, half), with: .color(color(nightBottom).opacity(0.5 * track)), style: style)
            }
            guard grown > 0.002 else { return }
            let tip = -half + 2 * half * min(1.02, grown)
            let pulse = clicks.map { t >= $0 ? exp(-(t - $0) * 9) : 0 }.max() ?? 0
            for (blur, alpha) in [(26.0, 0.20 + 0.45 * pulse), (9.0, 0.16 + 0.4 * pulse)] {
                var b = g
                b.opacity *= alpha * (1 - 0.85 * m)
                b.addFilter(.blur(radius: blur))
                b.stroke(arc(-half, tip), with: .color(color(amber)), style: style)
            }
            g.stroke(arc(-half, tip), with: .color(color(amber)), style: style)
            // Hot tip while it is moving.
            let a = tip * .pi / 180, hot = pulse * (1 - ramp(clicks[3] + 0.1, clicks[3] + 0.4))
            let spark = CGPoint(x: c.x + r * sin(a), y: c.y - r * cos(a)), size = width * 1.1
            g.fill(Path(ellipseIn: CGRect(x: spark.x - size, y: spark.y - size, width: 2 * size, height: 2 * size)),
                   with: .radialGradient(Gradient(colors: [color((1, 0.96, 0.88)).opacity(hot), color(light).opacity(0)]),
                                         center: spark, startRadius: 0, endRadius: size))
        }

        private func drawFilters(_ g: GraphicsContext, _ c: CGPoint, _ k: Double, m: Double) {
            let open = spring(t - unfold, damping: 11, speed: 13)
            // The symbol folds up again on its way into the ring.
            let out = open * (1 - 0.75 * m), turn = (1 - open) * -1.9 - 1.2 * m
            func corner(_ x: Double, _ y: Double) -> CGPoint {
                let dx = x * 127 * k * out, dy = y * 127 * k * out
                return CGPoint(x: c.x + dx * cos(turn) - dy * sin(turn), y: c.y + dx * sin(turn) + dy * cos(turn))
            }

            if open > 0 {
                var arms = Path()
                for (a, b) in [(corner(-1, -1), corner(1, 1)), (corner(1, -1), corner(-1, 1))] {
                    arms.move(to: a)
                    arms.addLine(to: b)
                }
                g.stroke(arms, with: .color(color(amber)), lineWidth: 46 * k)
                let hub = 70 * k * min(1.1, 0.4 + 0.6 * open)
                var h = g
                h.translateBy(x: c.x, y: c.y)
                h.rotate(by: .radians(turn))
                h.fill(Path(roundedRect: CGRect(x: -hub, y: -hub, width: 2 * hub, height: 2 * hub), cornerRadius: hub * 36 / 70, style: .circular),
                       with: .color(color(amber)))
            }

            // The first filter lies at the bottom of the stack.
            for (i, filter) in filters.enumerated() {
                let q = ramp(clicks[i] - flight, clicks[i])
                guard q > 0 else { continue }
                let near = 1 - pow(q, 2.1) // 1 close to the viewer, 0 in the stack
                let since = t - clicks[i]
                let bounce = since > 0 ? -0.07 * exp(-14 * since) * cos(26 * since) : 0
                let size = mix(236, 98, min(1.05, open)) * k * (1 + 3.4 * near + bounce)
                let p = corner(filter.x, filter.y)
                let center = CGPoint(x: p.x + filter.x * 210 * near, y: p.y + filter.y * 300 * near)
                var d = g
                d.opacity *= smooth(min(1, q * 2.2))
                if near > 0.01 { d.addFilter(.blur(radius: 13 * near)) }
                let rim = mix(20, 32, min(1, open)) * k * (1 + 2.2 * near)
                let box = CGRect(x: center.x - size + rim / 2, y: center.y - size + rim / 2, width: 2 * size - rim, height: 2 * size - rim)
                let disc = Path(ellipseIn: box)
                // Glass first, the solid colour of the logo once it stands in its corner.
                if open < 1 {
                    var glass = d
                    glass.blendMode = .multiply
                    glass.opacity *= 1 - open
                    glass.fill(disc, with: .color(color((0.86, 0.66, 0.42))))
                }
                d.fill(disc, with: .color(color(filter.color).opacity(smooth(min(1, open * 1.3)))))
                if open < 1 {
                    let shine = GraphicsContext.Shading.linearGradient(
                        Gradient(stops: [.init(color: .white.opacity(0.26 * (1 - open)), location: 0), .init(color: .white.opacity(0), location: 0.45)]),
                        startPoint: CGPoint(x: box.minX, y: box.minY), endPoint: CGPoint(x: box.maxX, y: box.maxY))
                    d.fill(disc, with: shine)
                }
                d.stroke(disc, with: .color(color(amber)), lineWidth: rim)
                // The knurled rim shows how the filter is screwed on.
                let grip = 1 - smooth(min(1, max(0, open * 1.6)))
                if grip > 0 {
                    let twist = -2.6 * near - 0.5 * exp(-9 * max(0, since))
                    var notches = Path()
                    for n in 0..<44 {
                        let a = Double(n) / 44 * 2 * .pi + twist
                        let inner = size - rim * 0.72, outer = size - rim * 0.12
                        notches.move(to: CGPoint(x: center.x + inner * cos(a), y: center.y + inner * sin(a)))
                        notches.addLine(to: CGPoint(x: center.x + outer * cos(a), y: center.y + outer * sin(a)))
                    }
                    d.stroke(notches, with: .color(color((0.42, 0.25, 0.02)).opacity(0.75 * grip)), lineWidth: 1.4 * (1 + 2 * near))
                }
            }
        }

        private func drawName(_ g: GraphicsContext, _ p: CGPoint, size: CGSize) {
            let into = ramp(name, name + 0.32), gone = target == nil ? 0 : smooth(ramp(departure, morph.0 + 0.14))
            let shown = smooth(into) * (1 - gone)
            guard shown > 0 else { return }
            let rise = pow(1 - into, 3)
            var n = g
            n.opacity *= shown
            if rise > 0.01 { n.addFilter(.blur(radius: 9 * rise)) }
            n.draw(Text(verbatim: "Luxbrake").font(.system(size: 42, weight: .bold, design: .rounded)).tracking(0.5 + 9 * rise)
                .foregroundColor(.white), at: CGPoint(x: p.x, y: p.y + 14 * rise))
        }
    }
}
