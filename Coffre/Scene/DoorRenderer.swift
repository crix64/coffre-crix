// Coffre/Scene/DoorRenderer.swift
import SwiftUI

/// Dessine tout l'écran d'ouverture : cases du code, porte blindée, battants, carte « Accès autorisé ».
/// Tout est vectoriel (aucune image), donc net sur tous les iPhone. Aucun flou : reste fluide sur iPhone 11.
struct DoorRenderer {
    // MARK: Couleurs

    struct RGB {
        var r: Double, g: Double, b: Double
        func color(_ alpha: Double = 1) -> Color { Color(red: r, green: g, blue: b).opacity(alpha) }
        func mix(_ o: RGB, _ p: Double) -> RGB { RGB(r: r + (o.r - r) * p, g: g + (o.g - g) * p, b: b + (o.b - b) * p) }
        static func gray(_ v: Double) -> RGB { RGB(r: v, g: v * 1.02, b: v * 1.12) }
        static let cyan = RGB(r: 0.12, g: 0.85, b: 0.95)
        static let red = RGB(r: 0.90, g: 0.13, b: 0.22)
        static let green = RGB(r: 0.10, g: 0.78, b: 0.36)
        static let ink = RGB(r: 0.06, g: 0.07, b: 0.09)
        /// Fond de l'intérieur du coffre, partagé avec l'écran suivant pour une transition invisible.
        static let interior = RGB(r: 0.024, g: 0.075, b: 0.050)
    }

    struct Layout {
        var size: CGSize
        var top: CGFloat          // zone de sécurité haute
        var keypadHeight: CGFloat // place réservée en bas

        var wordmarkY: CGFloat { top + 16 }
        var titleY: CGFloat { top + 48 }
        var subtitleY: CGFloat { top + 75 }
        var boxesY: CGFloat { top + 128 }
        var doorTop: CGFloat { boxesY + 44 }
        var doorBottom: CGFloat { size.height - keypadHeight - 12 }
        var radius: CGFloat { max(40, min(size.width * 0.41, (doorBottom - doorTop) / 2 / 1.1)) }
        var center: CGPoint { CGPoint(x: size.width / 2, y: (doorTop + doorBottom) / 2) }
        // Pendant l'ouverture le clavier disparaît : la porte prend sa place.
        var openRadius: CGFloat { size.width * 0.435 }
        var openCenter: CGPoint { CGPoint(x: size.width / 2, y: doorTop + openRadius * 1.1 + 34) }
    }

    let scene: DoorScene
    let layout: Layout
    let t: TimeInterval

    private let latchCount = 8

    // MARK: Image complète

    func draw(in ctx: inout GraphicsContext) {
        let size = layout.size
        let opening = scene.openingTime(at: t)
        let zoom = opening.map { Ease.step($0, DoorScene.Opening.zoom.start, DoorScene.Opening.zoom.duration) } ?? 0

        drawBackground(&ctx)

        let grow = opening.map { Ease.smooth(Ease.step($0, 0.35, 0.7)) } ?? 0
        let r = layout.radius + (layout.openRadius - layout.radius) * grow
        let center = CGPoint(x: layout.center.x, y: layout.center.y + (layout.openCenter.y - layout.center.y) * grow)

        var header = ctx
        header.opacity = 1 - Ease.step(zoom, 0, 0.4)
        drawHeader(&header)

        var door = ctx
        door.translateBy(x: center.x, y: center.y)
        let scale = 1 + 3.2 * zoom * zoom
        door.scaleBy(x: scale, y: scale)
        drawDoor(&door, r)

        if zoom > 0 {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(RGB.interior.color(Ease.smooth(zoom))))
        }
    }

    // MARK: Fond et en-tête

    private func drawBackground(_ ctx: inout GraphicsContext) {
        let s = layout.size
        ctx.fill(Path(CGRect(origin: .zero, size: s)),
                 with: .linearGradient(Gradient(colors: [RGB(r: 0.83, g: 0.86, b: 0.90).color(), RGB(r: 0.94, g: 0.955, b: 0.975).color(), RGB(r: 0.90, g: 0.93, b: 0.965).color()]),
                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
        var grid = Path()
        for x in stride(from: CGFloat(14), to: s.width, by: 28) { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: s.height)) }
        for y in stride(from: CGFloat(14), to: s.height, by: 28) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: s.width, y: y)) }
        ctx.stroke(grid, with: .color(RGB(r: 0.35, g: 0.45, b: 0.6).color(0.05)), lineWidth: 0.5)
    }

    private var isDeniedNow: Bool { scene.deniedTime(at: t).map { $0 < DoorScene.Denied.end - 0.1 } ?? false }

    private func drawHeader(_ ctx: inout GraphicsContext) {
        let x = layout.size.width / 2
        let opened = (scene.openingTime(at: t) ?? -1) >= 0
        text("C O F F R E", 12, .heavy, RGB.ink.color(0.55), CGPoint(x: x, y: layout.wordmarkY), &ctx)

        let title = opened ? "Coffre déverrouillé" : isDeniedNow ? "Accès refusé" : scene.title
        text(title, 24, .bold, (isDeniedNow ? RGB(r: 0.72, g: 0.06, b: 0.16) : RGB.ink).color(), CGPoint(x: x, y: layout.titleY), &ctx)

        var checking = false
        if case .checking = scene.phase { checking = true }
        let subtitle = opened ? "Bienvenue dans votre coffre." : checking ? "Authentification…" : scene.subtitle
        let error = scene.subtitleIsError && !opened && !checking
        text(subtitle, 14, .regular, (error ? RGB(r: 0.72, g: 0.06, b: 0.16) : RGB.ink).color(error ? 1 : 0.62), CGPoint(x: x, y: layout.subtitleY), &ctx)
        drawBoxes(&ctx)
    }

    private func drawBoxes(_ ctx: inout GraphicsContext) {
        let w: CGFloat = 42, h: CGFloat = 52, gap: CGFloat = 8
        let total = 6 * w + 5 * gap
        let left = (layout.size.width - total) / 2
        let y = layout.boxesY
        let accent = accentColor(ringPosition: 0)
        let denied = scene.deniedTime(at: t)
        let opening = scene.openingTime(at: t)

        for i in 0..<6 {
            let rect = CGRect(x: left + CGFloat(i) * (w + gap), y: y - h / 2, width: w, height: h)
            let digit = i < scene.digits.count ? scene.digits[i] : nil
            let age = digit.map { Ease.step(t, $0.time, 0.18) } ?? 0
            // Après un refus, les chiffres tombent l'un après l'autre en partant de la droite.
            let fall = denied.map { Ease.step($0, DoorScene.Denied.hold + DoorScene.Denied.fall * Double(5 - i), 0.18) } ?? 0
            let isCaret = scene.phase == .entry && i == scene.digits.count
            let lit = isCaret ? 1 : age * (1 - fall)

            for k in 1...4 {   // halo
                let d = CGFloat(k) * 1.6
                ctx.fill(Path(roundedRect: rect.insetBy(dx: -d, dy: -d), cornerRadius: 11 + d), with: .color(accent.color(0.055 * lit + 0.008)))
            }
            let box = Path(roundedRect: rect, cornerRadius: 11)
            ctx.fill(box, with: .linearGradient(Gradient(colors: [Color.white, RGB(r: 0.965, g: 0.975, b: 0.985).color()]),
                                                startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
            ctx.stroke(box, with: .color(accent.color(0.22 + 0.68 * lit)), lineWidth: 1.3)

            if isCaret {
                ctx.fill(Path(roundedRect: CGRect(x: rect.midX - 1, y: rect.midY - 11, width: 2, height: 22), cornerRadius: 1), with: .color(accent.color()))
            } else if let digit {
                var c = ctx
                c.opacity = ctx.opacity * age * (1 - fall)
                let offset = (1 - Ease.out(age)) * 12 + fall * 16
                if scene.masked {
                    c.fill(circle(CGPoint(x: rect.midX, y: rect.midY + offset), 5.5), with: .color(RGB.ink.color()))
                } else {
                    text("\(digit.value)", 25, .bold, RGB.ink.color(), CGPoint(x: rect.midX, y: rect.midY + offset), &c)
                }
            }
        }

        // Coins de visée et trait de lecture
        let focus: Double
        if let denied { focus = 1 - Ease.step(denied, 0.95, 0.25) }
        else if opening != nil { focus = 1 }
        else if case .checking(let start) = scene.phase { focus = Ease.step(t, start, 0.2) }
        else { focus = 0 }
        guard focus > 0 else { return }
        let f = CGRect(x: left - 11, y: y - h / 2 - 11, width: total + 22, height: h + 22).insetBy(dx: -8 * (1 - focus), dy: -8 * (1 - focus))
        var corners = Path()
        for (cx, cy, sx, sy) in [(f.minX, f.minY, 1.0, 1.0), (f.maxX, f.minY, -1.0, 1.0), (f.minX, f.maxY, 1.0, -1.0), (f.maxX, f.maxY, -1.0, -1.0)] {
            corners.move(to: CGPoint(x: cx, y: cy + 13 * sy))
            corners.addLine(to: CGPoint(x: cx, y: cy + 4 * sy))
            corners.addQuadCurve(to: CGPoint(x: cx + 4 * sx, y: cy), control: CGPoint(x: cx, y: cy))
            corners.addLine(to: CGPoint(x: cx + 13 * sx, y: cy))
        }
        ctx.stroke(corners, with: .color(accent.color(focus)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

        if let time = denied ?? opening, time < 0.5 {
            let alpha = 1 - Ease.step(time, 0.25, 0.25)
            for (height, strength) in [(26.0, 0.10), (14.0, 0.14), (5.0, 0.25), (1.4, 0.9)] {
                ctx.fill(Path(CGRect(x: 0, y: y - height / 2, width: layout.size.width, height: height)),
                         with: .linearGradient(Gradient(colors: [accent.color(0), accent.color(strength * alpha), accent.color(strength * alpha), accent.color(0)]),
                                               startPoint: .zero, endPoint: CGPoint(x: layout.size.width, y: 0)))
            }
        }
    }

    // MARK: Porte

    /// Couleur lumineuse du moment. `ringPosition` (0…1) sert à la vague verte qui parcourt l'anneau.
    private func accentColor(ringPosition: Double) -> RGB {
        if let denied = scene.deniedTime(at: t) {
            return RGB.red.mix(.cyan, Ease.step(denied, 0.95, 0.25))
        }
        if let opening = scene.openingTime(at: t) {
            return RGB.cyan.mix(.green, Ease.step(opening, DoorScene.Opening.sweep * ringPosition, 0.08))
        }
        return .cyan
    }

    private func drawDoor(_ ctx: inout GraphicsContext, _ r: CGFloat) {
        let opening = scene.openingTime(at: t) ?? 0
        let o = DoorScene.Opening.self
        let accent = accentColor(ringPosition: 0)
        let swing = scene.openingTime(at: t) == nil ? 0 : Ease.smooth(Ease.step(opening, o.doors.start, o.doors.duration))

        // Ombre et lueur au sol
        ctx.fill(circle(.zero, r * 1.22), with: .radialGradient(Gradient(stops: [.init(color: Color.black.opacity(0.32), location: 0.80), .init(color: Color.black.opacity(0), location: 1)]),
                                                                center: .zero, startRadius: 0, endRadius: r * 1.20))
        var floor = ctx
        floor.translateBy(x: 0, y: r * 1.12)
        floor.scaleBy(x: 1, y: 0.13)
        floor.fill(circle(.zero, r * 0.9), with: .radialGradient(Gradient(colors: [accent.color(0.30), accent.color(0)]), center: .zero, startRadius: 0, endRadius: r * 0.9))

        drawFrame(&ctx, r, accent)
        if swing > 0 { drawInterior(&ctx, r, opening) }

        let doorRadius = r * 0.83
        if swing == 0 {
            drawDoorFace(&ctx, r, opening, accent)
            var seam = Path()
            seam.move(to: CGPoint(x: 0, y: -doorRadius)); seam.addLine(to: CGPoint(x: 0, y: doorRadius))
            ctx.stroke(seam, with: .color(Color.black.opacity(0.85)), lineWidth: max(1, r * 0.008))
        } else {
            for side in [-1.0, 1.0] { drawLeaf(&ctx, r, doorRadius, side: side, swing: swing, opening: opening, accent: accent) }
        }
        for i in 0..<latchCount { drawLatch(&ctx, r, i, opening) }

        let card = Ease.step(opening, o.card.start, o.card.duration)
        if card > 0 { drawCard(&ctx, r, card, opening) }
    }

    private func drawFrame(_ ctx: inout GraphicsContext, _ r: CGFloat, _ accent: RGB) {
        for i in 0..<8 {   // pattes de fixation
            var c = ctx
            c.rotate(by: .degrees(Double(i) * 45))
            let rect = CGRect(x: -r * 0.092, y: -r * 1.09, width: r * 0.184, height: r * 0.16)
            c.fill(Path(roundedRect: rect, cornerRadius: r * 0.025), with: .linearGradient(Gradient(colors: [RGB.gray(0.30).color(), RGB.gray(0.13).color()]), startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
            c.stroke(Path(roundedRect: rect, cornerRadius: r * 0.025), with: .color(Color.black.opacity(0.8)), lineWidth: r * 0.008)
            for x in [-0.05, 0.05] { screw(&c, CGPoint(x: r * x, y: -r * 1.042), r * 0.013) }
        }
        ctx.fill(circle(.zero, r), with: .linearGradient(Gradient(colors: [RGB.gray(0.36).color(), RGB.gray(0.17).color(), RGB.gray(0.055).color()]), startPoint: CGPoint(x: -r * 0.2, y: -r), endPoint: CGPoint(x: r * 0.2, y: r)))
        ctx.stroke(circle(.zero, r * 0.995), with: .linearGradient(Gradient(colors: [Color.white.opacity(0.45), Color.white.opacity(0.04)]), startPoint: CGPoint(x: 0, y: -r), endPoint: CGPoint(x: 0, y: r * 0.6)), lineWidth: r * 0.009)
        for i in 0..<8 { for d in [-7.5, 7.5] { screw(&ctx, polar(r * 0.955, Double(i) * 45 + d), r * 0.012) } }

        ctx.fill(circle(.zero, r * 0.905), with: .linearGradient(Gradient(colors: [RGB.gray(0.10).color(), RGB.gray(0.035).color()]), startPoint: CGPoint(x: 0, y: -r), endPoint: CGPoint(x: 0, y: r)))
        glowStroke(&ctx, circle(.zero, r * 0.892), accent, r * 0.007, 0.75)
        glowStroke(&ctx, circle(.zero, r * 0.868), accent, r * 0.005, 0.5)
        ctx.fill(circle(.zero, r * 0.845), with: .color(Color.black.opacity(0.85)))
    }

    /// Un des 8 verrous métalliques. Il rentre dans le cadre à l'ouverture.
    private func drawLatch(_ ctx: inout GraphicsContext, _ r: CGFloat, _ i: Int, _ opening: Double) {
        let retract = scene.openingTime(at: t) == nil ? 0 : Ease.smooth(Ease.step(opening, DoorScene.Opening.latch(i), DoorScene.Opening.latchDuration))
        guard retract < 1 else { return }
        var c = ctx
        c.rotate(by: .degrees(22.5 + Double(i) * 45))
        c.opacity = ctx.opacity * (1 - Ease.step(retract, 0.6, 0.4))
        let length = r * 0.135 * (1 - 0.7 * retract)
        let rect = CGRect(x: -r * 0.034, y: -r * 0.945, width: r * 0.068, height: length)
        c.fill(Path(roundedRect: rect.offsetBy(dx: r * 0.012, dy: r * 0.014), cornerRadius: r * 0.018), with: .color(Color.black.opacity(0.45)))
        c.fill(Path(roundedRect: rect, cornerRadius: r * 0.018), with: .linearGradient(Gradient(colors: [RGB.gray(0.52).color(), RGB.gray(0.92).color(), RGB.gray(0.62).color(), RGB.gray(0.40).color()]), startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
        if let denied = scene.deniedTime(at: t) {
            let tip = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: r * 0.028)
            c.fill(Path(roundedRect: tip, cornerRadius: r * 0.012), with: .color(RGB.red.color(1 - Ease.step(denied, 0.95, 0.25))))
        }
    }

    /// Face avant de la porte : anneau lumineux, cadran gradué, volant, cadenas.
    private func drawDoorFace(_ ctx: inout GraphicsContext, _ r: CGFloat, _ opening: Double, _ accent: RGB) {
        ctx.fill(circle(.zero, r * 0.83), with: .linearGradient(Gradient(colors: [RGB.gray(0.62).color(), RGB.gray(0.16).color(), RGB.gray(0.10).color(), RGB.gray(0.34).color()]), startPoint: CGPoint(x: -r * 0.5, y: -r * 0.7), endPoint: CGPoint(x: r * 0.5, y: r * 0.7)))
        ctx.fill(circle(.zero, r * 0.813), with: .linearGradient(Gradient(colors: [RGB.gray(0.13).color(), RGB.gray(0.05).color()]), startPoint: CGPoint(x: 0, y: -r * 0.8), endPoint: CGPoint(x: 0, y: r * 0.8)))
        drawRing(&ctx, r)

        // Cadran
        ctx.fill(circle(.zero, r * 0.72), with: .color(RGB.gray(0.045).color()))
        ctx.fill(circle(.zero, r * 0.685), with: .linearGradient(Gradient(colors: [RGB.gray(0.13).color(), RGB.gray(0.19).color(), RGB.gray(0.30).color()]), startPoint: CGPoint(x: -r * 0.5, y: -r * 0.5), endPoint: CGPoint(x: r * 0.5, y: r * 0.5)))
        ctx.stroke(circle(.zero, r * 0.685), with: .linearGradient(Gradient(colors: [Color.white.opacity(0.06), Color.white.opacity(0.55)]), startPoint: CGPoint(x: -r * 0.5, y: -r * 0.5), endPoint: CGPoint(x: r * 0.5, y: r * 0.4)), lineWidth: r * 0.006)

        var dial = ctx
        dial.rotate(by: .degrees(scene.dial.value(at: t)))
        var minor = Path(), major = Path()
        for i in 0..<50 {
            let a = Double(i) * 7.2
            if i % 5 == 0 { major.move(to: polar(r * 0.665, a)); major.addLine(to: polar(r * 0.632, a)) }
            else { minor.move(to: polar(r * 0.665, a)); minor.addLine(to: polar(r * 0.648, a)) }
        }
        dial.stroke(minor, with: .color(Color.white.opacity(0.28)), lineWidth: r * 0.005)
        dial.stroke(major, with: .color(Color.white.opacity(0.85)), lineWidth: r * 0.008)
        for n in 0..<10 {
            var c = dial
            c.rotate(by: .degrees(Double(n) * 36))
            text("\(n)", r * 0.066, .medium, Color.white.opacity(0.88), CGPoint(x: 0, y: -r * 0.592), &c)
        }

        // Repère
        var pointer = Path()
        pointer.move(to: CGPoint(x: -r * 0.028, y: -r * 0.725)); pointer.addLine(to: CGPoint(x: r * 0.028, y: -r * 0.725))
        pointer.addLine(to: CGPoint(x: 0, y: -r * 0.685)); pointer.closeSubpath()
        ctx.fill(pointer, with: .color(accent.color()))

        // Plateau central
        ctx.fill(circle(.zero, r * 0.555), with: .linearGradient(Gradient(colors: [RGB.gray(0.27).color(), RGB.gray(0.14).color(), RGB.gray(0.09).color()]), startPoint: CGPoint(x: -r * 0.3, y: -r * 0.5), endPoint: CGPoint(x: r * 0.3, y: r * 0.5)))
        ctx.stroke(circle(.zero, r * 0.555), with: .color(Color.black.opacity(0.7)), lineWidth: r * 0.01)
        drawWheel(&ctx, r, opening)
        drawHub(&ctx, r, opening, accent)
    }

    private func drawRing(_ ctx: inout GraphicsContext, _ r: CGFloat) {
        let radius = r * 0.768
        let progress = scene.ring.value(at: t)
        let gap = 2.4   // degrés de chaque côté d'une séparation
        for i in 0..<6 {
            let start = Double(i) * 60 - 30
            ctx.stroke(arc(radius, start + gap, start + 60 - gap), with: .color(Color.black.opacity(0.75)), style: StrokeStyle(lineWidth: r * 0.034, lineCap: .round))
            let fill = min(max(progress * 6 - Double(i), 0), 1)
            let accent = accentColor(ringPosition: Double(i) / 6)
            if fill > 0.02 {
                let path = arc(radius, start + gap, start + gap + (60 - 2 * gap) * fill)
                for (width, alpha) in [(0.085, 0.07), (0.060, 0.12), (0.040, 0.25)] {
                    ctx.stroke(path, with: .color(accent.color(alpha)), style: StrokeStyle(lineWidth: r * width, lineCap: .round))
                }
                ctx.stroke(path, with: .color(accent.color()), style: StrokeStyle(lineWidth: r * 0.024, lineCap: .round))
                ctx.stroke(path, with: .color(Color.white.opacity(0.30)), style: StrokeStyle(lineWidth: r * 0.007, lineCap: .round))
            } else {   // témoin éteint : petit point lumineux
                let p = polar(radius, start + 60 - gap)
                ctx.fill(circle(p, r * 0.022), with: .color(accent.color(0.25)))
                ctx.fill(circle(p, r * 0.010), with: .color(accent.color()))
            }
        }
    }

    private func drawWheel(_ ctx: inout GraphicsContext, _ r: CGFloat, _ opening: Double) {
        let w = DoorScene.Opening.wheel
        let turn = scene.openingTime(at: t) == nil ? 0 : Ease.smooth(Ease.step(opening, w.start, w.duration)) * 240
        let angle = turn
        for i in 0..<6 {
            var c = ctx
            c.rotate(by: .degrees(30 + Double(i) * 60 + angle))
            c.fill(Path(roundedRect: CGRect(x: -r * 0.022, y: -r * 0.47, width: r * 0.075, height: r * 0.30), cornerRadius: r * 0.02), with: .color(Color.black.opacity(0.28)))
            c.fill(Path(CGRect(x: -r * 0.034, y: -r * 0.47, width: r * 0.068, height: r * 0.30)), with: .linearGradient(Gradient(colors: [RGB.gray(0.26).color(), RGB.gray(0.74).color(), RGB.gray(0.42).color(), RGB.gray(0.66).color(), RGB.gray(0.20).color()]), startPoint: CGPoint(x: -r * 0.034, y: 0), endPoint: CGPoint(x: r * 0.034, y: 0)))
        }
        for i in 0..<6 {   // boules : l'éclairage reste fixe quand le volant tourne
            let p = polar(r * 0.485, 30 + Double(i) * 60 + angle)
            ctx.fill(circle(CGPoint(x: p.x + r * 0.014, y: p.y + r * 0.020), r * 0.066), with: .color(Color.black.opacity(0.35)))
            ctx.fill(circle(p, r * 0.063), with: .radialGradient(Gradient(colors: [RGB.gray(0.89).color(), RGB.gray(0.62).color(), RGB.gray(0.30).color()]), center: CGPoint(x: p.x + r * 0.012, y: p.y - r * 0.018), startRadius: 0, endRadius: r * 0.075))
        }
    }

    private func drawHub(_ ctx: inout GraphicsContext, _ r: CGFloat, _ opening: Double, _ accent: RGB) {
        ctx.fill(circle(CGPoint(x: 0, y: r * 0.02), r * 0.245), with: .color(Color.black.opacity(0.35)))
        ctx.fill(circle(.zero, r * 0.232), with: .linearGradient(Gradient(colors: [RGB.gray(0.40).color(), RGB.gray(0.17).color(), RGB.gray(0.10).color()]), startPoint: CGPoint(x: 0, y: -r * 0.23), endPoint: CGPoint(x: 0, y: r * 0.23)))
        ctx.stroke(circle(.zero, r * 0.228), with: .color(Color.white.opacity(0.18)), lineWidth: r * 0.006)
        for i in 0..<8 { screw(&ctx, polar(r * 0.198, 22.5 + Double(i) * 45), r * 0.009) }
        ctx.fill(circle(.zero, r * 0.165), with: .color(RGB.gray(0.03).color()))
        ctx.fill(circle(.zero, r * 0.165), with: .radialGradient(Gradient(colors: [accent.color(0.32), accent.color(0.02)]), center: .zero, startRadius: 0, endRadius: r * 0.165))
        glowStroke(&ctx, circle(.zero, r * 0.152), accent, r * 0.009, 0.95)

        // Cadenas : l'anse pivote quand le coffre s'ouvre
        let s = DoorScene.Opening.shackle
        let lift = scene.openingTime(at: t) == nil ? 0 : Ease.back(Ease.step(opening, s.start, s.duration))
        let body = CGRect(x: -r * 0.062, y: -r * 0.012, width: r * 0.124, height: r * 0.100)
        glowStroke(&ctx, Path(roundedRect: body, cornerRadius: r * 0.018), accent, r * 0.014, 1)
        var c = ctx
        c.translateBy(x: r * 0.040, y: -r * 0.012 - r * 0.012 * lift)
        c.rotate(by: .degrees(28 * lift))
        c.translateBy(x: -r * 0.040, y: 0)
        var shackle = Path()
        shackle.move(to: CGPoint(x: -r * 0.040, y: 0))
        shackle.addLine(to: CGPoint(x: -r * 0.040, y: -r * 0.040))
        shackle.addArc(center: CGPoint(x: 0, y: -r * 0.040), radius: r * 0.040, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        shackle.addLine(to: CGPoint(x: r * 0.040, y: 0))
        glowStroke(&c, shackle, accent, r * 0.014, 1)
        ctx.fill(circle(CGPoint(x: 0, y: r * 0.038), r * 0.010), with: .color(accent.color()))
    }

    // MARK: Ouverture

    private func drawInterior(_ ctx: inout GraphicsContext, _ r: CGFloat, _ opening: Double) {
        let radius = r * 0.845
        ctx.fill(circle(.zero, radius), with: .radialGradient(Gradient(colors: [RGB(r: 0.05, g: 0.30, b: 0.16).color(), RGB(r: 0.02, g: 0.12, b: 0.07).color()]), center: .zero, startRadius: 0, endRadius: radius))
        for k in 1...5 { ctx.stroke(circle(.zero, radius * CGFloat(k) / 5.4), with: .color(RGB.green.color(0.16)), lineWidth: r * 0.006) }
        // Éclat de lumière au moment où les battants se séparent
        let flash = 1 - 0.75 * Ease.step(opening, DoorScene.Opening.doors.start + 0.25, 0.6)
        ctx.fill(circle(.zero, radius), with: .radialGradient(Gradient(colors: [RGB(r: 0.75, g: 1, b: 0.85).color(0.95 * flash), RGB(r: 0.15, g: 0.85, b: 0.42).color(0.65 * flash), RGB.green.color(0)]), center: .zero, startRadius: 0, endRadius: radius * 0.8))
    }

    /// Un battant : la moitié de la porte, écrasée vers sa charnière, avec sa tranche épaisse.
    private func drawLeaf(_ ctx: inout GraphicsContext, _ r: CGFloat, _ doorRadius: CGFloat, side: Double, swing: Double, opening: Double, accent: RGB) {
        let angle = swing * 74 * Double.pi / 180
        let squeeze = cos(angle)
        let hinge = side * doorRadius
        let grow = 1 + 0.06 * sin(angle)          // le bord libre s'approche de nous
        let edge = hinge * (1 - squeeze)          // position du bord libre

        var face = ctx
        face.translateBy(x: hinge, y: 0)
        face.scaleBy(x: squeeze, y: grow)
        face.translateBy(x: -hinge, y: 0)
        let half = CGRect(x: side < 0 ? -r : 0, y: -r, width: r, height: 2 * r)
        face.clip(to: Path(half))
        drawDoorFace(&face, r, opening, accent)
        face.fill(circle(.zero, doorRadius), with: .color(Color.black.opacity(0.45 * swing)))

        // Tranche, côté ouverture
        let thickness = r * 0.17 * sin(angle)
        let tall = doorRadius * grow, short = doorRadius * (grow - 0.035)
        let inner = edge - side * thickness
        var slab = Path()
        slab.move(to: CGPoint(x: edge, y: -tall)); slab.addLine(to: CGPoint(x: inner, y: -short))
        slab.addLine(to: CGPoint(x: inner, y: short)); slab.addLine(to: CGPoint(x: edge, y: tall)); slab.closeSubpath()
        ctx.fill(slab, with: .linearGradient(Gradient(colors: [RGB.gray(0.34).color(), RGB.gray(0.17).color(), RGB.gray(0.09).color()]), startPoint: CGPoint(x: 0, y: -tall), endPoint: CGPoint(x: 0, y: tall)))
        ctx.fill(slab, with: .linearGradient(Gradient(colors: [Color.black.opacity(0), Color.black.opacity(0.45)]), startPoint: CGPoint(x: edge, y: 0), endPoint: CGPoint(x: inner, y: 0)))
        var rim = Path()
        rim.move(to: CGPoint(x: inner, y: -short)); rim.addLine(to: CGPoint(x: inner, y: short))
        ctx.stroke(rim, with: .color(RGB.green.color(0.55)), lineWidth: r * 0.008)
    }

    private func drawCard(_ ctx: inout GraphicsContext, _ r: CGFloat, _ p: Double, _ opening: Double) {
        var c = ctx
        let s = 0.72 + 0.28 * Ease.back(p)
        c.translateBy(x: 0, y: r * 0.22 * (1 - Ease.out(p)))
        c.scaleBy(x: s, y: s)
        c.opacity = ctx.opacity * Ease.step(p, 0, 0.5)

        let rect = CGRect(x: -r * 0.76, y: -r * 0.60, width: r * 1.52, height: r * 1.20)
        let corner = r * 0.085
        for k in 1...6 {
            let d = r * 0.014 * CGFloat(k)
            c.fill(Path(roundedRect: rect.insetBy(dx: -d, dy: -d).offsetBy(dx: 0, dy: r * 0.03), cornerRadius: corner + d), with: .color(Color.black.opacity(0.07)))
        }
        let card = Path(roundedRect: rect, cornerRadius: corner)
        c.fill(card, with: .linearGradient(Gradient(colors: [RGB(r: 0.055, g: 0.20, b: 0.125).color(), RGB(r: 0.025, g: 0.10, b: 0.062).color()]), startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
        c.stroke(card, with: .color(RGB.green.color(0.45)), lineWidth: r * 0.007)
        for i in 0..<3 { c.fill(circle(CGPoint(x: rect.minX + r * (0.09 + 0.06 * CGFloat(i)), y: rect.minY + r * 0.09), r * 0.017), with: .color(RGB.green.color(0.55))) }

        // Bouclier
        let y = -r * 0.32
        var shield = Path()
        shield.move(to: CGPoint(x: 0, y: y - r * 0.150))
        shield.addQuadCurve(to: CGPoint(x: r * 0.125, y: y - r * 0.095), control: CGPoint(x: r * 0.060, y: y - r * 0.100))
        shield.addLine(to: CGPoint(x: r * 0.125, y: y + r * 0.010))
        shield.addQuadCurve(to: CGPoint(x: 0, y: y + r * 0.150), control: CGPoint(x: r * 0.115, y: y + r * 0.105))
        shield.addQuadCurve(to: CGPoint(x: -r * 0.125, y: y + r * 0.010), control: CGPoint(x: -r * 0.115, y: y + r * 0.105))
        shield.addLine(to: CGPoint(x: -r * 0.125, y: y - r * 0.095))
        shield.addQuadCurve(to: CGPoint(x: 0, y: y - r * 0.150), control: CGPoint(x: -r * 0.060, y: y - r * 0.100))
        shield.closeSubpath()
        c.fill(shield, with: .color(RGB.green.color(0.20)))
        glowStroke(&c, shield, .green, r * 0.014, 1)
        let tick = Ease.out(Ease.step(opening, DoorScene.Opening.card.start + 0.30, 0.28))
        if tick > 0 {
            let a = CGPoint(x: -r * 0.052, y: y + r * 0.005), b = CGPoint(x: -r * 0.012, y: y + r * 0.045), d = CGPoint(x: r * 0.060, y: y - r * 0.045)
            var check = Path()
            check.move(to: a)
            let first = min(tick / 0.4, 1), second = max(0, (tick - 0.4) / 0.6)
            check.addLine(to: CGPoint(x: a.x + (b.x - a.x) * first, y: a.y + (b.y - a.y) * first))
            if second > 0 { check.addLine(to: CGPoint(x: b.x + (d.x - b.x) * second, y: b.y + (d.y - b.y) * second)) }
            c.stroke(check, with: .color(.white), style: StrokeStyle(lineWidth: r * 0.024, lineCap: .round, lineJoin: .round))
        }

        text("Accès autorisé", r * 0.128, .bold, .white, CGPoint(x: 0, y: -r * 0.075), &c)
        text("Contenu de votre coffre", r * 0.074, .regular, RGB(r: 0.62, g: 0.80, b: 0.70).color(), CGPoint(x: 0, y: r * 0.050), &c)

        for (i, tile) in [("Photos", scene.photos), ("Vidéos", scene.videos), ("Documents", scene.documents)].enumerated() {
            let pop = Ease.back(Ease.step(opening, DoorScene.Opening.card.start + 0.28 + 0.08 * Double(i), 0.28))
            guard pop > 0.01 else { continue }
            var g = c
            g.translateBy(x: r * 0.465 * CGFloat(i - 1), y: r * 0.330)
            g.scaleBy(x: 0.8 + 0.2 * pop, y: 0.8 + 0.2 * pop)
            g.opacity = c.opacity * min(1, pop)
            let box = Path(roundedRect: CGRect(x: -r * 0.215, y: -r * 0.165, width: r * 0.43, height: r * 0.33), cornerRadius: r * 0.055)
            g.fill(box, with: .color(RGB.green.color(0.12)))
            g.stroke(box, with: .color(RGB.green.color(0.32)), lineWidth: r * 0.006)
            text("\(tile.1)", r * 0.125, .bold, RGB(r: 0.45, g: 0.95, b: 0.62).color(), CGPoint(x: 0, y: -r * 0.045), &g)
            text(tile.0, r * 0.066, .medium, RGB(r: 0.62, g: 0.80, b: 0.70).color(), CGPoint(x: 0, y: r * 0.080), &g)
        }
    }

    // MARK: Outils de dessin

    private func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }

    /// Point à la distance `r`, angle en degrés compté depuis midi, dans le sens des aiguilles.
    private func polar(_ r: CGFloat, _ degrees: Double) -> CGPoint {
        let a = (degrees - 90) * .pi / 180
        return CGPoint(x: r * CGFloat(cos(a)), y: r * CGFloat(sin(a)))
    }

    private func arc(_ r: CGFloat, _ from: Double, _ to: Double) -> Path {
        var p = Path()
        p.addArc(center: .zero, radius: r, startAngle: .degrees(from - 90), endAngle: .degrees(to - 90), clockwise: false)
        return p
    }

    private func screw(_ ctx: inout GraphicsContext, _ p: CGPoint, _ r: CGFloat) {
        ctx.fill(circle(CGPoint(x: p.x, y: p.y + r * 0.35), r * 1.15), with: .color(Color.black.opacity(0.6)))
        ctx.fill(circle(p, r), with: .color(RGB.gray(0.46).color()))
    }

    /// Trait lumineux : plusieurs traits de plus en plus fins, moins coûteux qu'un vrai flou.
    private func glowStroke(_ ctx: inout GraphicsContext, _ path: Path, _ c: RGB, _ width: CGFloat, _ alpha: Double) {
        for (k, a) in [(5.0, 0.06), (3.2, 0.12), (1.9, 0.22)] {
            ctx.stroke(path, with: .color(c.color(a * alpha)), style: StrokeStyle(lineWidth: width * k, lineCap: .round, lineJoin: .round))
        }
        ctx.stroke(path, with: .color(c.color(alpha)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func text(_ string: String, _ size: CGFloat, _ weight: Font.Weight, _ color: Color, _ at: CGPoint, _ ctx: inout GraphicsContext) {
        ctx.draw(Text(verbatim: string).font(.system(size: size, weight: weight)).foregroundColor(color), at: at, anchor: .center)
    }
}
