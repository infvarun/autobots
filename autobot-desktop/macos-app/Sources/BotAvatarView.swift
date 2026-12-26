import SwiftUI

struct BotArchetypeInfo: Identifiable, Hashable {
    let id: String
    let label: String
    let subtitle: String
}

struct BotColorTheme {
    let id: String
    let label: String
    let bodyLight: Color
    let bodyMain: Color
    let bodyDeep: Color
    let eyeGlow: Color
    let eyeCore: Color
}

struct BotPalette {
    static let allThemes: [BotColorTheme] = [
        BotColorTheme(
            id: "black", label: "Obsidian",
            bodyLight: Color(red: 0.25, green: 0.27, blue: 0.34),
            bodyMain: Color(red: 0.12, green: 0.13, blue: 0.18),
            bodyDeep: Color(red: 0.05, green: 0.06, blue: 0.09),
            eyeGlow: Color(red: 0.35, green: 0.88, blue: 1.0),
            eyeCore: Color(red: 0.90, green: 0.98, blue: 1.0)
        ),
        BotColorTheme(
            id: "brown", label: "Bronze",
            bodyLight: Color(red: 0.78, green: 0.56, blue: 0.34),
            bodyMain: Color(red: 0.60, green: 0.38, blue: 0.20),
            bodyDeep: Color(red: 0.38, green: 0.22, blue: 0.10),
            eyeGlow: Color(red: 1.0, green: 0.85, blue: 0.44),
            eyeCore: Color(red: 1.0, green: 0.97, blue: 0.88)
        ),
        BotColorTheme(
            id: "red", label: "Crimson",
            bodyLight: Color(red: 1.0, green: 0.42, blue: 0.48),
            bodyMain: Color(red: 0.93, green: 0.20, blue: 0.28),
            bodyDeep: Color(red: 0.64, green: 0.09, blue: 0.16),
            eyeGlow: Color(red: 0.56, green: 0.93, blue: 1.0),
            eyeCore: Color(red: 0.94, green: 0.99, blue: 1.0)
        ),
        BotColorTheme(
            id: "orange", label: "Solar",
            bodyLight: Color(red: 1.0, green: 0.62, blue: 0.26),
            bodyMain: Color(red: 0.98, green: 0.43, blue: 0.10),
            bodyDeep: Color(red: 0.72, green: 0.26, blue: 0.04),
            eyeGlow: Color(red: 1.0, green: 0.91, blue: 0.52),
            eyeCore: Color(red: 1.0, green: 0.99, blue: 0.92)
        ),
        BotColorTheme(
            id: "amber", label: "Amber",
            bodyLight: Color(red: 1.0, green: 0.80, blue: 0.24),
            bodyMain: Color(red: 0.95, green: 0.61, blue: 0.06),
            bodyDeep: Color(red: 0.68, green: 0.40, blue: 0.02),
            eyeGlow: Color(red: 0.60, green: 0.95, blue: 1.0),
            eyeCore: Color(red: 0.94, green: 0.99, blue: 1.0)
        ),
        BotColorTheme(
            id: "green", label: "Emerald",
            bodyLight: Color(red: 0.26, green: 0.88, blue: 0.56),
            bodyMain: Color(red: 0.08, green: 0.72, blue: 0.40),
            bodyDeep: Color(red: 0.03, green: 0.46, blue: 0.24),
            eyeGlow: Color(red: 0.62, green: 1.0, blue: 0.86),
            eyeCore: Color(red: 0.93, green: 1.0, blue: 0.97)
        ),
        BotColorTheme(
            id: "teal", label: "Teal",
            bodyLight: Color(red: 0.22, green: 0.85, blue: 0.79),
            bodyMain: Color(red: 0.05, green: 0.67, blue: 0.61),
            bodyDeep: Color(red: 0.02, green: 0.42, blue: 0.40),
            eyeGlow: Color(red: 0.65, green: 0.98, blue: 1.0),
            eyeCore: Color(red: 0.94, green: 1.0, blue: 1.0)
        ),
        BotColorTheme(
            id: "blue", label: "Optimus Blue",
            bodyLight: Color(red: 0.30, green: 0.66, blue: 1.0),
            bodyMain: Color(red: 0.06, green: 0.48, blue: 0.98),
            bodyDeep: Color(red: 0.02, green: 0.24, blue: 0.72),
            eyeGlow: Color(red: 0.52, green: 0.92, blue: 1.0),
            eyeCore: Color(red: 0.93, green: 0.99, blue: 1.0)
        ),
        BotColorTheme(
            id: "violet", label: "Violet",
            bodyLight: Color(red: 0.72, green: 0.55, blue: 1.0),
            bodyMain: Color(red: 0.55, green: 0.34, blue: 0.96),
            bodyDeep: Color(red: 0.34, green: 0.17, blue: 0.68),
            eyeGlow: Color(red: 0.72, green: 0.93, blue: 1.0),
            eyeCore: Color(red: 0.95, green: 0.98, blue: 1.0)
        ),
        BotColorTheme(
            id: "pink", label: "Magenta",
            bodyLight: Color(red: 1.0, green: 0.38, blue: 0.70),
            bodyMain: Color(red: 0.94, green: 0.14, blue: 0.54),
            bodyDeep: Color(red: 0.64, green: 0.06, blue: 0.36),
            eyeGlow: Color(red: 0.64, green: 0.95, blue: 1.0),
            eyeCore: Color(red: 0.95, green: 0.99, blue: 1.0)
        ),
        BotColorTheme(
            id: "gray", label: "Titanium",
            bodyLight: Color(red: 0.76, green: 0.79, blue: 0.85),
            bodyMain: Color(red: 0.55, green: 0.58, blue: 0.65),
            bodyDeep: Color(red: 0.34, green: 0.37, blue: 0.44),
            eyeGlow: Color(red: 0.48, green: 0.90, blue: 1.0),
            eyeCore: Color(red: 0.93, green: 0.99, blue: 1.0)
        ),
    ]

    static var allColors: [(id: String, color: Color, label: String)] {
        allThemes.map { ($0.id, $0.bodyMain, $0.label) }
    }

    static let allArchetypes: [BotArchetypeInfo] = [
        BotArchetypeInfo(id: "duo", label: "Twin Eyes", subtitle: "Serious micro-bot"),
        BotArchetypeInfo(id: "cyclops", label: "One Eye", subtitle: "Optic recon bot"),
        BotArchetypeInfo(id: "antenna", label: "Twin Antenna", subtitle: "Dual-beacon bot"),
        BotArchetypeInfo(id: "monowheel", label: "Mono-Wheel", subtitle: "Wheel-leg runner"),
        BotArchetypeInfo(id: "tanker", label: "Tanker", subtitle: "Tread-leg rover"),
    ]

    static var allShapes: [String] { allArchetypes.map(\.id) }

    /// Maps both canonical new pet-bot IDs and legacy blob IDs cleanly into the 5 signature archetypes.
    static func canonicalShape(for raw: String) -> String {
        switch raw {
        case "duo", "circle", "square", "drop", "pill", "house":
            return "duo"
        case "cyclops", "hex", "triangle":
            return "cyclops"
        case "antenna", "clover", "cloud", "flower", "heart":
            return "antenna"
        case "monowheel", "star4", "burst":
            return "monowheel"
        case "tanker", "snow":
            return "tanker"
        default:
            return "duo"
        }
    }

    static func theme(for id: String) -> BotColorTheme {
        switch id {
        case "cyan":
            return BotColorTheme(
                id: "cyan", label: "Cyber Cyan",
                bodyLight: Color(red: 0.26, green: 0.82, blue: 0.98),
                bodyMain: Color(red: 0.04, green: 0.66, blue: 0.88),
                bodyDeep: Color(red: 0.02, green: 0.42, blue: 0.64),
                eyeGlow: Color(red: 0.72, green: 0.98, blue: 1.0),
                eyeCore: Color(red: 0.95, green: 1.0, blue: 1.0)
            )
        case "emerald":
            return allThemes.first(where: { $0.id == "green" })!
        default:
            return allThemes.first(where: { $0.id == id }) ?? allThemes[7] // Optimus Blue
        }
    }

    static func color(for id: String) -> Color {
        theme(for: id).bodyMain
    }

    static let pfizerBlue = Color(red: 0.0, green: 0.0, blue: 0.79)
}

// MARK: - Smooth Deterministic Pet Animation State (Zero @State macros!)

private struct PetAnimState {
    let bob: CGFloat           // Gentle vertical breathing/float in 100x100 space
    let tilt: CGFloat          // Gentle head/chassis tilt (radians)
    let blinkScaleY: CGFloat   // 1.0 = open, 0.08 = closed
    let glanceX: CGFloat       // -1...1 smooth curious horizontal eye glance
    let glanceY: CGFloat       // -1...1 subtle vertical glance
    let pulse: CGFloat         // 0...1 calm telemetry/core glow
    let wheelAngle: CGFloat    // radians for monowheel spokes
    let treadOffset: CGFloat   // 0...1 normalized tread cleat roll for tanker
    let antennaSway: CGFloat   // radians springy sway for twin antennas
    let activeFocus: CGFloat   // 0 = calm pet idle, 1 = focused active mode

    static func compute(time: Double, phaseSeed: Double, active: Bool) -> PetAnimState {
        let t = time + phaseSeed

        // 1. Gentle breathing / hover float
        let bob = CGFloat(sin(t * (active ? 3.5 : 1.85)) * (active ? 2.4 : 1.9))

        // 2. Calm pet head micro-tilt
        let tilt = CGFloat(sin(t * (active ? 1.6 : 0.92) + 0.4) * (active ? 0.032 : 0.044))

        // 3. Natural blink with occasional cute double-blink every 3rd cycle
        let blinkPeriod = active ? 3.5 : 4.6
        let cycleIndex = Int(floor(t / blinkPeriod))
        let local = t.truncatingRemainder(dividingBy: blinkPeriod)
        let normLocal = local < 0 ? local + blinkPeriod : local
        var blinkScale: Double = 1.0
        if normLocal < 0.18 {
            blinkScale = 0.08 + 0.92 * abs(cos((normLocal / 0.18) * .pi))
        } else if (cycleIndex % 3 == 0) && normLocal >= 0.28 && normLocal < 0.44 {
            let d = (normLocal - 0.28) / 0.16
            blinkScale = 0.10 + 0.90 * abs(cos(d * .pi))
        }

        // 4. Smooth curious eye glance (plateaus calmly at center so it's never twitchy)
        let glanceX: CGFloat
        let glanceY: CGFloat
        if active {
            glanceX = CGFloat(sin(t * 3.8) * 0.22)
            glanceY = -0.10
        } else {
            let gPeriod = 8.4
            let gRaw = t.truncatingRemainder(dividingBy: gPeriod)
            let g = (gRaw < 0 ? gRaw + gPeriod : gRaw) / gPeriod
            let gx: Double
            if g < 0.34 {
                gx = 0.0
            } else if g < 0.50 {
                gx = -sin(((g - 0.34) / 0.16) * .pi)
            } else if g < 0.72 {
                gx = 0.0
            } else if g < 0.88 {
                gx = sin(((g - 0.72) / 0.16) * .pi)
            } else {
                gx = 0.0
            }
            glanceX = CGFloat(gx)
            glanceY = CGFloat(sin(t * 0.72) * 0.20)
        }

        // 5. Calm glow pulse
        let pulse = CGFloat(0.5 + 0.5 * sin(t * (active ? 4.8 : 2.1)))

        // 6. Mono-wheel spoke rotation & Tanker tread cleat crawl
        let wheelAngle: CGFloat = active
            ? CGFloat(t * 4.4)
            : CGFloat(sin(t * 1.65) * 0.70)

        let treadRaw = active
            ? (t * 1.65).truncatingRemainder(dividingBy: 1.0)
            : (0.5 + 0.22 * sin(t * 0.85))
        let treadOffset = CGFloat(treadRaw < 0 ? treadRaw + 1.0 : treadRaw)

        // 7. Springy antenna sway slightly lagging the bob
        let antennaSway = CGFloat(sin(t * (active ? 3.5 : 1.85) - 0.65) * (active ? 0.11 : 0.075))

        return PetAnimState(
            bob: bob,
            tilt: tilt,
            blinkScaleY: CGFloat(blinkScale),
            glanceX: glanceX,
            glanceY: glanceY,
            pulse: pulse,
            wheelAngle: wheelAngle,
            treadOffset: treadOffset,
            antennaSway: antennaSway,
            activeFocus: active ? 1.0 : 0.0
        )
    }

    static let calmStatic = PetAnimState(
        bob: 0, tilt: 0, blinkScaleY: 1.0, glanceX: 0, glanceY: 0,
        pulse: 0.65, wheelAngle: 0.25, treadOffset: 0.2, antennaSway: 0, activeFocus: 0
    )
}

// MARK: - Animated Cool Little Pet Autobot Renderer

struct BotAvatarView: View {
    let shape: String
    let colorId: String
    var size: CGFloat = 40
    var active: Bool = false
    var animated: Bool = true

    private var kind: String { BotPalette.canonicalShape(for: shape) }
    private var theme: BotColorTheme { BotPalette.theme(for: colorId) }

    /// Deterministic phase seed so sibling bots blink & breathe on their own natural pet rhythm.
    private var phaseSeed: Double {
        let key = "\(kind)-\(colorId)"
        let sum = key.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        return Double(abs(sum) % 97) * 0.37
    }

    var body: some View {
        if animated {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let anim = PetAnimState.compute(
                    time: timeline.date.timeIntervalSinceReferenceDate,
                    phaseSeed: phaseSeed,
                    active: active
                )
                botCanvas(anim: anim)
            }
            .frame(width: size, height: size)
        } else {
            botCanvas(anim: .calmStatic)
                .frame(width: size, height: size)
        }
    }

    private func botCanvas(anim: PetAnimState) -> some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 100.0
            let ox = (canvasSize.width - 100.0 * s) * 0.5
            let oy = (canvasSize.height - 100.0 * s) * 0.5
            ctx.translateBy(x: ox, y: oy)
            ctx.scaleBy(x: s, y: s)

            drawBot(in: &ctx, kind: kind, theme: theme, anim: anim, active: active)
        }
    }

    // MARK: - Core Vector Art Drawing (100x100 space)

    private func drawBot(in ctx: inout GraphicsContext, kind: String, theme: BotColorTheme, anim: PetAnimState, active: Bool) {
        // Soft ambient aura when active
        if active {
            let auraRect = CGRect(x: 8, y: 8, width: 84, height: 84)
            let auraGrad = Gradient(colors: [
                theme.eyeGlow.opacity(0.20 + 0.14 * Double(anim.pulse)),
                theme.bodyMain.opacity(0.08),
                Color.clear,
            ])
            ctx.fill(
                Path(ellipseIn: auraRect),
                with: .radialGradient(auraGrad, center: CGPoint(x: 50, y: 48), startRadius: 8, endRadius: 44)
            )
        }

        // Ground contact shadow (breathes subtly opposite to bob)
        let shadowWidth: CGFloat = kind == "tanker" ? 72 : (kind == "monowheel" ? 40 : 54)
        let shadowScale = 1.0 - anim.bob * 0.022
        let sw = shadowWidth * shadowScale
        let sh: CGFloat = 7.5 * shadowScale
        let shadowRect = CGRect(x: 50 - sw * 0.5, y: 92 - sh * 0.5, width: sw, height: sh)
        ctx.fill(
            Path(ellipseIn: shadowRect),
            with: .color(Color.black.opacity(0.16 - Double(anim.bob) * 0.008))
        )

        switch kind {
        case "cyclops":
            drawCyclopsBot(in: &ctx, theme: theme, anim: anim, active: active)
        case "antenna":
            drawAntennaBot(in: &ctx, theme: theme, anim: anim, active: active)
        case "monowheel":
            drawMonoWheelBot(in: &ctx, theme: theme, anim: anim, active: active)
        case "tanker":
            drawTankerBot(in: &ctx, theme: theme, anim: anim, active: active)
        default:
            drawDuoBot(in: &ctx, theme: theme, anim: anim, active: active)
        }
    }

    // MARK: - 1. Twin Eyes ("duo") — Tiny Cool Serious Bot with Two Eyes

    private func drawDuoBot(in ctx: inout GraphicsContext, theme: BotColorTheme, anim: PetAnimState, active: Bool) {
        let darkTrim = Color(red: 0.14, green: 0.17, blue: 0.25)

        // Compact stubby armored feet (stay gently anchored near ground)
        let footBob = anim.bob * 0.35
        let leftFoot = Path(roundedRect: CGRect(x: 29, y: 76 + footBob, width: 15, height: 11), cornerRadius: 5.5)
        let rightFoot = Path(roundedRect: CGRect(x: 56, y: 76 + footBob, width: 15, height: 11), cornerRadius: 5.5)
        ctx.fill(leftFoot, with: .color(darkTrim))
        ctx.fill(rightFoot, with: .color(darkTrim))
        ctx.fill(Path(roundedRect: CGRect(x: 32, y: 83 + footBob, width: 9, height: 2.5), cornerRadius: 1.2), with: .color(theme.eyeGlow.opacity(0.45)))
        ctx.fill(Path(roundedRect: CGRect(x: 59, y: 83 + footBob, width: 9, height: 2.5), cornerRadius: 1.2), with: .color(theme.eyeGlow.opacity(0.45)))

        ctx.drawLayer { layer in
            layer.translateBy(x: 50, y: 49 + anim.bob)
            layer.rotate(by: Angle(radians: Double(anim.tilt)))
            layer.translateBy(x: -50, y: -49)

            // Side ear pods
            drawSidePods(in: &layer, y: 39, height: 22, theme: theme, pulse: anim.pulse)

            // Sculpted rounded armor chassis
            let bodyRect = CGRect(x: 17, y: 17, width: 66, height: 61)
            drawMetallicShell(in: &layer, rect: bodyRect, cornerRadius: 21, theme: theme)

            // Subtle serious forehead armor plate ridge
            let browRidge = Path(roundedRect: CGRect(x: 34, y: 20, width: 32, height: 4.2), cornerRadius: 2.1)
            layer.fill(browRidge, with: .color(Color.white.opacity(0.24)))

            // Deep obsidian glass visor
            let visorRect = CGRect(x: 24, y: 31, width: 52, height: 31)
            drawObsidianVisor(in: &layer, rect: visorRect, cornerRadius: 13)

            // Two cool serious glowing eyes
            drawTwinSeriousEyes(
                in: &layer,
                visorRect: visorRect,
                theme: theme,
                anim: anim,
                eyeWidth: 11.5,
                eyeHeight: 14.5,
                spacing: 19.5,
                seriousAngle: active ? 0.16 : 0.10
            )

            // Tiny chest telemetry core dot
            drawCoreDot(in: &layer, center: CGPoint(x: 50, y: 70), radius: 2.7, theme: theme, pulse: anim.pulse)
        }
    }

    // MARK: - 2. One Eye ("cyclops") — Tiny Cool Serious Bot with One Eye

    private func drawCyclopsBot(in ctx: inout GraphicsContext, theme: BotColorTheme, anim: PetAnimState, active: Bool) {
        let darkTrim = Color(red: 0.14, green: 0.17, blue: 0.25)

        // Compact recon stance feet
        let footBob = anim.bob * 0.35
        ctx.fill(Path(roundedRect: CGRect(x: 30, y: 76 + footBob, width: 14, height: 11), cornerRadius: 5.5), with: .color(darkTrim))
        ctx.fill(Path(roundedRect: CGRect(x: 56, y: 76 + footBob, width: 14, height: 11), cornerRadius: 5.5), with: .color(darkTrim))

        ctx.drawLayer { layer in
            layer.translateBy(x: 50, y: 49 + anim.bob)
            layer.rotate(by: Angle(radians: Double(anim.tilt)))
            layer.translateBy(x: -50, y: -49)

            // Tactical micro recon fin on top-right
            var fin = Path()
            fin.move(to: CGPoint(x: 61, y: 20))
            fin.addLine(to: CGPoint(x: 68, y: 8))
            fin.addQuadCurve(to: CGPoint(x: 74, y: 11), control: CGPoint(x: 73, y: 7))
            fin.addLine(to: CGPoint(x: 71, y: 23))
            fin.closeSubpath()
            layer.fill(fin, with: .color(darkTrim))
            layer.fill(
                Path(ellipseIn: CGRect(x: 68.5, y: 10.5, width: 3.4, height: 3.4)),
                with: .color(theme.eyeGlow.opacity(0.65 + 0.35 * Double(anim.pulse)))
            )

            // Side optic stabilizer bolts
            drawSidePods(in: &layer, y: 38, height: 22, theme: theme, pulse: anim.pulse)

            // Sleek tactical helmet body
            let bodyRect = CGRect(x: 17, y: 17, width: 66, height: 61)
            drawMetallicShell(in: &layer, rect: bodyRect, cornerRadius: 23, theme: theme)

            // Wide wraparound dark obsidian visor
            let visorRect = CGRect(x: 22, y: 30, width: 56, height: 32)
            drawObsidianVisor(in: &layer, rect: visorRect, cornerRadius: 15)

            // Expressive single glowing optic lens (tracks side-to-side + focuses + shutter blink!)
            let cx = visorRect.midX + anim.glanceX * 9.5
            let cy = visorRect.midY + 0.5 + anim.glanceY * 2.2
            let focusScale: CGFloat = active ? (0.94 + 0.08 * anim.pulse) : (0.98 + 0.04 * anim.pulse)

            layer.drawLayer { eyeLayer in
                eyeLayer.clip(to: Path(roundedRect: visorRect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 13.5))
                eyeLayer.translateBy(x: cx, y: cy)
                eyeLayer.scaleBy(x: focusScale, y: focusScale * anim.blinkScaleY)

                // Soft outer optic glow halo
                let haloR: CGFloat = 15.0
                eyeLayer.fill(
                    Path(ellipseIn: CGRect(x: -haloR, y: -haloR, width: haloR * 2, height: haloR * 2)),
                    with: .radialGradient(
                        Gradient(colors: [theme.eyeGlow.opacity(0.55), theme.eyeGlow.opacity(0.0)]),
                        center: .zero, startRadius: 4, endRadius: haloR
                    )
                )

                // Outer luminous lens ring
                let outerR: CGFloat = 10.6
                eyeLayer.fill(
                    Path(ellipseIn: CGRect(x: -outerR, y: -outerR, width: outerR * 2, height: outerR * 2)),
                    with: .color(theme.eyeGlow)
                )

                // Dark precision camera iris ring
                let irisR: CGFloat = 7.4
                eyeLayer.fill(
                    Path(ellipseIn: CGRect(x: -irisR, y: -irisR, width: irisR * 2, height: irisR * 2)),
                    with: .color(Color(red: 0.07, green: 0.11, blue: 0.22))
                )

                // Bright luminous pupil core
                let coreR: CGFloat = active ? 5.2 : 4.6
                eyeLayer.fill(
                    Path(ellipseIn: CGRect(x: -coreR, y: -coreR, width: coreR * 2, height: coreR * 2)),
                    with: .color(theme.eyeCore)
                )

                // Crisp lens specular glint
                eyeLayer.fill(
                    Path(ellipseIn: CGRect(x: -4.2, y: -4.6, width: 3.2, height: 3.2)),
                    with: .color(Color.white.opacity(0.95))
                )
            }

            // Cool focused top brow overhang shadow on the visor
            var brow = Path()
            brow.addRoundedRect(in: CGRect(x: 22, y: 29, width: 56, height: 6.5), cornerSize: CGSize(width: 4, height: 4))
            layer.fill(brow, with: .color(theme.bodyDeep.opacity(0.55)))

            drawCoreDot(in: &layer, center: CGPoint(x: 50, y: 70), radius: 2.5, theme: theme, pulse: anim.pulse)
        }
    }

    // MARK: - 3. Twin Antenna ("antenna") — Tiny Cool Serious Bot with Two Antennas

    private func drawAntennaBot(in ctx: inout GraphicsContext, theme: BotColorTheme, anim: PetAnimState, active: Bool) {
        let darkTrim = Color(red: 0.14, green: 0.17, blue: 0.25)

        // Compact feet
        let footBob = anim.bob * 0.35
        ctx.fill(Path(roundedRect: CGRect(x: 30, y: 77 + footBob, width: 14, height: 10), cornerRadius: 5), with: .color(darkTrim))
        ctx.fill(Path(roundedRect: CGRect(x: 56, y: 77 + footBob, width: 14, height: 10), cornerRadius: 5), with: .color(darkTrim))

        ctx.drawLayer { layer in
            layer.translateBy(x: 50, y: 52 + anim.bob)
            layer.rotate(by: Angle(radians: Double(anim.tilt)))
            layer.translateBy(x: -50, y: -52)

            // Twin animated springy antennas!
            drawSingleAntenna(
                in: &layer,
                base: CGPoint(x: 34, y: 25),
                tipOffset: CGPoint(x: -9.5, y: -15.5),
                sway: anim.antennaSway,
                theme: theme,
                beaconGlow: 0.55 + 0.45 * Double(anim.pulse)
            )
            drawSingleAntenna(
                in: &layer,
                base: CGPoint(x: 66, y: 25),
                tipOffset: CGPoint(x: 9.5, y: -15.5),
                sway: -anim.antennaSway * 0.85,
                theme: theme,
                beaconGlow: 0.55 + 0.45 * Double(1.0 - anim.pulse)
            )

            // Side ear bolts
            drawSidePods(in: &layer, y: 43, height: 20, theme: theme, pulse: anim.pulse)

            // Crisp squared-capsule tactical body
            let bodyRect = CGRect(x: 18, y: 23, width: 64, height: 56)
            drawMetallicShell(in: &layer, rect: bodyRect, cornerRadius: 19, theme: theme)

            // Recessed dark glass visor
            let visorRect = CGRect(x: 25, y: 36, width: 50, height: 28)
            drawObsidianVisor(in: &layer, rect: visorRect, cornerRadius: 12)

            // Serious cool glowing twin eyes
            drawTwinSeriousEyes(
                in: &layer,
                visorRect: visorRect,
                theme: theme,
                anim: anim,
                eyeWidth: 11.0,
                eyeHeight: 13.5,
                spacing: 18.5,
                seriousAngle: active ? 0.18 : 0.12
            )

            // Subtle comms grill / status bar on chin
            let barW: CGFloat = 14
            layer.fill(
                Path(roundedRect: CGRect(x: 50 - barW * 0.5, y: 70, width: barW, height: 3.2), cornerRadius: 1.6),
                with: .color(theme.eyeGlow.opacity(0.45 + 0.40 * Double(anim.pulse)))
            )
        }
    }

    private func drawSingleAntenna(
        in ctx: inout GraphicsContext,
        base: CGPoint,
        tipOffset: CGPoint,
        sway: CGFloat,
        theme: BotColorTheme,
        beaconGlow: Double
    ) {
        let darkTrim = Color(red: 0.18, green: 0.22, blue: 0.32)
        // Rotate tipOffset slightly by sway
        let cosA = cos(sway)
        let sinA = sin(sway)
        let rx = tipOffset.x * cosA - tipOffset.y * sinA
        let ry = tipOffset.x * sinA + tipOffset.y * cosA
        let tip = CGPoint(x: base.x + rx, y: base.y + ry)

        // Socket collar
        ctx.fill(
            Path(roundedRect: CGRect(x: base.x - 4.2, y: base.y - 2.5, width: 8.4, height: 5.5), cornerRadius: 2.5),
            with: .color(darkTrim)
        )

        // Antenna stalk
        var stem = Path()
        stem.move(to: base)
        stem.addLine(to: tip)
        ctx.stroke(stem, with: .color(darkTrim), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))

        // Glowing beacon orb halo + tip
        let haloR: CGFloat = 7.8
        ctx.fill(
            Path(ellipseIn: CGRect(x: tip.x - haloR, y: tip.y - haloR, width: haloR * 2, height: haloR * 2)),
            with: .radialGradient(
                Gradient(colors: [theme.eyeGlow.opacity(0.55 * beaconGlow), Color.clear]),
                center: tip, startRadius: 1.5, endRadius: haloR
            )
        )
        let orbR: CGFloat = 4.3
        ctx.fill(
            Path(ellipseIn: CGRect(x: tip.x - orbR, y: tip.y - orbR, width: orbR * 2, height: orbR * 2)),
            with: .color(theme.eyeGlow)
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: tip.x - 1.9, y: tip.y - 2.1, width: 3.2, height: 3.2)),
            with: .color(theme.eyeCore)
        )
    }

    // MARK: - 4. Mono-Wheel ("monowheel") — Cool Little Bot with Mono Wheel Leg

    private func drawMonoWheelBot(in ctx: inout GraphicsContext, theme: BotColorTheme, anim: PetAnimState, active: Bool) {
        let darkTrim = Color(red: 0.14, green: 0.17, blue: 0.25)
        let metalRim = Color(red: 0.62, green: 0.67, blue: 0.76)

        // Wheel center anchored solidly above shadow
        let wheelCenter = CGPoint(x: 50, y: 76.5)
        let balanceTilt = active ? (0.065 + anim.tilt * 0.6) : (anim.tilt * 1.55)

        // Upper body + leg strut pivot cleanly around the mono-wheel axle like a real self-balancing pet!
        ctx.drawLayer { bodyLayer in
            bodyLayer.translateBy(x: wheelCenter.x, y: wheelCenter.y)
            bodyLayer.rotate(by: Angle(radians: Double(balanceTilt)))
            bodyLayer.translateBy(x: -wheelCenter.x, y: -wheelCenter.y)

            let suspensionBob = anim.bob * 0.55

            // Single center shock-absorber leg strut + wheel fork
            bodyLayer.fill(
                Path(roundedRect: CGRect(x: 45, y: 55 + suspensionBob, width: 10, height: 22 - suspensionBob * 0.5), cornerRadius: 4),
                with: .color(darkTrim)
            )
            // Metallic piston ring detail on leg strut
            bodyLayer.fill(
                Path(roundedRect: CGRect(x: 43.5, y: 60 + suspensionBob * 0.7, width: 13, height: 3.6), cornerRadius: 1.8),
                with: .color(metalRim)
            )

            // Side stabilizer pods
            drawSidePods(in: &bodyLayer, y: 29 + suspensionBob, height: 18, theme: theme, pulse: anim.pulse, xInset: 14)

            // Compact aerodynamic upper torso/head
            let bodyRect = CGRect(x: 21, y: 12 + suspensionBob, width: 58, height: 47)
            drawMetallicShell(in: &bodyLayer, rect: bodyRect, cornerRadius: 17, theme: theme)

            // Forehead accent stripe
            bodyLayer.fill(
                Path(roundedRect: CGRect(x: 37, y: 15 + suspensionBob, width: 26, height: 3.4), cornerRadius: 1.7),
                with: .color(Color.white.opacity(0.24))
            )

            // Obsidian visor
            let visorRect = CGRect(x: 27, y: 23 + suspensionBob, width: 46, height: 25)
            drawObsidianVisor(in: &bodyLayer, rect: visorRect, cornerRadius: 10.5)

            // Focused glowing twin eyes
            drawTwinSeriousEyes(
                in: &bodyLayer,
                visorRect: visorRect,
                theme: theme,
                anim: anim,
                eyeWidth: 10.0,
                eyeHeight: 12.2,
                spacing: 16.5,
                seriousAngle: active ? 0.18 : 0.11
            )

            // Tiny chest indicator dot
            drawCoreDot(in: &bodyLayer, center: CGPoint(x: 50, y: 53.5 + suspensionBob), radius: 2.2, theme: theme, pulse: anim.pulse)
        }

        // Mono-wheel (dark rubber tire + colored rim + rotating metallic spokes!)
        let tireR: CGFloat = 14.2
        ctx.fill(
            Path(ellipseIn: CGRect(x: wheelCenter.x - tireR, y: wheelCenter.y - tireR, width: tireR * 2, height: tireR * 2)),
            with: .color(Color(red: 0.11, green: 0.13, blue: 0.19))
        )
        // Subtle tire tread outer ring highlight
        ctx.stroke(
            Path(ellipseIn: CGRect(x: wheelCenter.x - tireR + 1.2, y: wheelCenter.y - tireR + 1.2, width: (tireR - 1.2) * 2, height: (tireR - 1.2) * 2)),
            with: .color(Color.white.opacity(0.14)),
            lineWidth: 1.2
        )

        // Colored accent inner rim
        let rimR: CGFloat = 9.4
        ctx.fill(
            Path(ellipseIn: CGRect(x: wheelCenter.x - rimR, y: wheelCenter.y - rimR, width: rimR * 2, height: rimR * 2)),
            with: .color(theme.bodyMain)
        )
        let innerHubR: CGFloat = 7.4
        ctx.fill(
            Path(ellipseIn: CGRect(x: wheelCenter.x - innerHubR, y: wheelCenter.y - innerHubR, width: innerHubR * 2, height: innerHubR * 2)),
            with: .color(Color(red: 0.16, green: 0.20, blue: 0.30))
        )

        // 4 smoothly rotating metallic wheel spokes!
        ctx.drawLayer { wheelLayer in
            wheelLayer.translateBy(x: wheelCenter.x, y: wheelCenter.y)
            wheelLayer.rotate(by: Angle(radians: Double(anim.wheelAngle)))
            for i in 0..<4 {
                let a = CGFloat(i) * (.pi * 0.5)
                var spoke = Path()
                spoke.move(to: .zero)
                spoke.addLine(to: CGPoint(x: cos(a) * innerHubR, y: sin(a) * innerHubR))
                wheelLayer.stroke(spoke, with: .color(metalRim.opacity(0.88)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
        }

        // Glowing central axle pin
        let pinR: CGFloat = 3.0
        ctx.fill(
            Path(ellipseIn: CGRect(x: wheelCenter.x - pinR, y: wheelCenter.y - pinR, width: pinR * 2, height: pinR * 2)),
            with: .color(theme.eyeGlow)
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: wheelCenter.x - 1.3, y: wheelCenter.y - 1.3, width: 2.6, height: 2.6)),
            with: .color(theme.eyeCore)
        )
    }

    // MARK: - 5. Tanker ("tanker") — Cool Little Bot with Tanker Tread Legs

    private func drawTankerBot(in ctx: inout GraphicsContext, theme: BotColorTheme, anim: PetAnimState, active: Bool) {
        let darkTrim = Color(red: 0.13, green: 0.16, blue: 0.24)
        let metalRim = Color(red: 0.58, green: 0.63, blue: 0.72)

        // Armored suspension bridge connecting the two tanker tread pods
        ctx.fill(
            Path(roundedRect: CGRect(x: 34, y: 66, width: 32, height: 11), cornerRadius: 4),
            with: .color(darkTrim)
        )

        // Left & Right Heavy-Duty Caterpillar Tanker Treads (with animated rolling cleats & bogie rollers!)
        drawTankerTread(in: &ctx, rect: CGRect(x: 10, y: 63, width: 33, height: 25), theme: theme, treadOffset: anim.treadOffset)
        drawTankerTread(in: &ctx, rect: CGRect(x: 57, y: 63, width: 33, height: 25), theme: theme, treadOffset: anim.treadOffset)

        // Sturdy armored upper bot chassis on subtle shock-absorber suspension
        let shockBob = anim.bob * 0.52
        ctx.drawLayer { bodyLayer in
            bodyLayer.translateBy(x: 50, y: 41 + shockBob)
            bodyLayer.rotate(by: Angle(radians: Double(anim.tilt * 0.65)))
            bodyLayer.translateBy(x: -50, y: -41)

            // Raised armored top crest / vent
            bodyLayer.fill(
                Path(roundedRect: CGRect(x: 33, y: 11, width: 34, height: 8), cornerRadius: 4),
                with: .color(darkTrim)
            )
            bodyLayer.fill(
                Path(roundedRect: CGRect(x: 41, y: 13.5, width: 18, height: 2.8), cornerRadius: 1.4),
                with: .color(theme.eyeGlow.opacity(0.55 + 0.35 * Double(anim.pulse)))
            )

            // Side heavy armor cheek pads
            bodyLayer.fill(Path(roundedRect: CGRect(x: 13, y: 31, width: 9, height: 21), cornerRadius: 4), with: .color(darkTrim))
            bodyLayer.fill(Path(roundedRect: CGRect(x: 78, y: 31, width: 9, height: 21), cornerRadius: 4), with: .color(darkTrim))
            bodyLayer.fill(Path(roundedRect: CGRect(x: 15, y: 36, width: 3, height: 10), cornerRadius: 1.5), with: .color(metalRim.opacity(0.7)))
            bodyLayer.fill(Path(roundedRect: CGRect(x: 82, y: 36, width: 3, height: 10), cornerRadius: 1.5), with: .color(metalRim.opacity(0.7)))

            // Main armored torso chassis
            let bodyRect = CGRect(x: 19, y: 16, width: 62, height: 50)
            drawMetallicShell(in: &bodyLayer, rect: bodyRect, cornerRadius: 14, theme: theme)

            // Recessed armored dark visor
            let visorRect = CGRect(x: 25, y: 26, width: 50, height: 26)
            drawObsidianVisor(in: &bodyLayer, rect: visorRect, cornerRadius: 9.5)

            // Serious determined twin glowing eyes
            drawTwinSeriousEyes(
                in: &bodyLayer,
                visorRect: visorRect,
                theme: theme,
                anim: anim,
                eyeWidth: 11.2,
                eyeHeight: 12.2,
                spacing: 18.5,
                seriousAngle: active ? 0.22 : 0.15
            )

            // Bottom chest armor plate + core LED
            bodyLayer.fill(
                Path(roundedRect: CGRect(x: 34, y: 56.5, width: 32, height: 5.5), cornerRadius: 2.8),
                with: .color(darkTrim.opacity(0.75))
            )
            drawCoreDot(in: &bodyLayer, center: CGPoint(x: 50, y: 59.2), radius: 2.1, theme: theme, pulse: anim.pulse)
        }
    }

    private func drawTankerTread(in ctx: inout GraphicsContext, rect: CGRect, theme: BotColorTheme, treadOffset: CGFloat) {
        let trackOuter = Path(roundedRect: rect, cornerRadius: rect.height * 0.48)
        ctx.fill(trackOuter, with: .color(Color(red: 0.10, green: 0.12, blue: 0.18)))

        // Animated tread cleats gliding smoothly along top & bottom of the track belt
        let cleatSpacing: CGFloat = 6.5
        let shift = treadOffset * cleatSpacing
        let innerMinX = rect.minX + 4
        let innerMaxX = rect.maxX - 4
        var x = innerMinX + shift
        while x < innerMaxX {
            // Top belt cleat moves forward
            ctx.fill(
                Path(roundedRect: CGRect(x: x - 1.3, y: rect.minY - 0.8, width: 2.6, height: 3.0), cornerRadius: 1),
                with: .color(Color(red: 0.34, green: 0.39, blue: 0.49))
            )
            // Bottom belt cleat moves opposite (true caterpillar belt loop!)
            let bx = innerMaxX - (x - innerMinX)
            ctx.fill(
                Path(roundedRect: CGRect(x: bx - 1.3, y: rect.maxY - 2.2, width: 2.6, height: 3.0), cornerRadius: 1),
                with: .color(Color(red: 0.30, green: 0.35, blue: 0.44))
            )
            x += cleatSpacing
        }

        // Inner armored track well
        let wellRect = rect.insetBy(dx: 3.2, dy: 3.4)
        ctx.fill(
            Path(roundedRect: wellRect, cornerRadius: wellRect.height * 0.48),
            with: .color(Color(red: 0.19, green: 0.23, blue: 0.32))
        )

        // 2 main armored drive rollers + colored center bolts
        let r: CGFloat = 5.4
        let leftCenter = CGPoint(x: wellRect.minX + r + 1.5, y: wellRect.midY)
        let rightCenter = CGPoint(x: wellRect.maxX - r - 1.5, y: wellRect.midY)
        for c in [leftCenter, rightCenter] {
            ctx.fill(
                Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                with: .color(Color(red: 0.50, green: 0.56, blue: 0.66))
            )
            let br: CGFloat = 2.6
            ctx.fill(
                Path(ellipseIn: CGRect(x: c.x - br, y: c.y - br, width: br * 2, height: br * 2)),
                with: .color(theme.bodyMain)
            )
        }
    }

    // MARK: - Shared Sculpted Robot Parts

    private func drawSidePods(in ctx: inout GraphicsContext, y: CGFloat, height: CGFloat, theme: BotColorTheme, pulse: CGFloat, xInset: CGFloat = 9) {
        let darkTrim = Color(red: 0.16, green: 0.20, blue: 0.30)
        let w: CGFloat = 10
        let leftRect = CGRect(x: xInset, y: y, width: w, height: height)
        let rightRect = CGRect(x: 100 - xInset - w, y: y, width: w, height: height)
        ctx.fill(Path(roundedRect: leftRect, cornerRadius: 5), with: .color(darkTrim))
        ctx.fill(Path(roundedRect: rightRect, cornerRadius: 5), with: .color(darkTrim))

        // Tiny glowing side accent strips
        let ledH = height * 0.42
        let ledY = y + (height - ledH) * 0.5
        let ledOpacity = 0.45 + 0.40 * Double(pulse)
        ctx.fill(Path(roundedRect: CGRect(x: xInset + 2.2, y: ledY, width: 2.4, height: ledH), cornerRadius: 1.2), with: .color(theme.eyeGlow.opacity(ledOpacity)))
        ctx.fill(Path(roundedRect: CGRect(x: 100 - xInset - 4.6, y: ledY, width: 2.4, height: ledH), cornerRadius: 1.2), with: .color(theme.eyeGlow.opacity(ledOpacity)))
    }

    private func drawMetallicShell(in ctx: inout GraphicsContext, rect: CGRect, cornerRadius: CGFloat, theme: BotColorTheme) {
        let shellPath = Path(roundedRect: rect, cornerRadius: cornerRadius)

        // Sculpted 3-stop metallic gradient
        ctx.fill(
            shellPath,
            with: .linearGradient(
                Gradient(colors: [theme.bodyLight, theme.bodyMain, theme.bodyDeep]),
                startPoint: CGPoint(x: rect.minX + 6, y: rect.minY),
                endPoint: CGPoint(x: rect.maxX - 4, y: rect.maxY)
            )
        )

        // Crisp subtle top specular sheen
        ctx.stroke(
            Path(roundedRect: rect.insetBy(dx: 1.1, dy: 1.1), cornerRadius: max(cornerRadius - 1, 2)),
            with: .linearGradient(
                Gradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.05), Color.black.opacity(0.22)]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            ),
            lineWidth: 1.6
        )
    }

    private func drawObsidianVisor(in ctx: inout GraphicsContext, rect: CGRect, cornerRadius: CGFloat) {
        let visorPath = Path(roundedRect: rect, cornerRadius: cornerRadius)

        // Recessed bezel shadow
        ctx.fill(
            Path(roundedRect: rect.insetBy(dx: -1.4, dy: -1.4), cornerRadius: cornerRadius + 1.4),
            with: .color(Color.black.opacity(0.24))
        )

        // Deep obsidian glass fill
        ctx.fill(
            visorPath,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.06, green: 0.08, blue: 0.16),
                    Color(red: 0.11, green: 0.15, blue: 0.27),
                ]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            )
        )

        // Subtle curved glass specular reflection along upper-left edge
        ctx.drawLayer { glareLayer in
            glareLayer.clip(to: visorPath)
            let glare = Path(ellipseIn: CGRect(x: rect.minX - 6, y: rect.minY - 8, width: rect.width * 0.72, height: rect.height * 0.56))
            glareLayer.fill(glare, with: .color(Color.white.opacity(0.10)))
        }

        // Crisp glass rim
        ctx.stroke(visorPath, with: .color(Color.white.opacity(0.12)), lineWidth: 1.0)
    }

    private func drawTwinSeriousEyes(
        in ctx: inout GraphicsContext,
        visorRect: CGRect,
        theme: BotColorTheme,
        anim: PetAnimState,
        eyeWidth: CGFloat,
        eyeHeight: CGFloat,
        spacing: CGFloat,
        seriousAngle: CGFloat
    ) {
        let visorPath = Path(roundedRect: visorRect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 10)
        let gx = anim.glanceX * 4.2
        let gy = anim.glanceY * 2.0
        let leftCenter = CGPoint(x: visorRect.midX - spacing * 0.5 + gx, y: visorRect.midY + 1.0 + gy)
        let rightCenter = CGPoint(x: visorRect.midX + spacing * 0.5 + gx, y: visorRect.midY + 1.0 + gy)
        let h = eyeHeight * (1.0 - anim.activeFocus * 0.14)

        ctx.drawLayer { eyesLayer in
            eyesLayer.clip(to: visorPath)

            for (idx, center) in [leftCenter, rightCenter].enumerated() {
                let isLeft = (idx == 0)
                let browTilt = isLeft ? seriousAngle : -seriousAngle

                eyesLayer.drawLayer { oneEye in
                    oneEye.translateBy(x: center.x, y: center.y)
                    oneEye.scaleBy(x: 1.0, y: anim.blinkScaleY)

                    // Soft luminous eye bloom halo
                    let glowW = eyeWidth * 1.9
                    let glowH = h * 1.75
                    oneEye.fill(
                        Path(ellipseIn: CGRect(x: -glowW * 0.5, y: -glowH * 0.5, width: glowW, height: glowH)),
                        with: .radialGradient(
                            Gradient(colors: [theme.eyeGlow.opacity(0.46), Color.clear]),
                            center: .zero, startRadius: 1.5, endRadius: max(glowW, glowH) * 0.5
                        )
                    )

                    // Cool sleek glowing LED pill eye
                    let eyeRect = CGRect(x: -eyeWidth * 0.5, y: -h * 0.5, width: eyeWidth, height: h)
                    let eyePath = Path(roundedRect: eyeRect, cornerRadius: eyeWidth * 0.45)
                    oneEye.fill(
                        eyePath,
                        with: .linearGradient(
                            Gradient(colors: [theme.eyeCore, theme.eyeGlow]),
                            startPoint: CGPoint(x: 0, y: -h * 0.5),
                            endPoint: CGPoint(x: 0, y: h * 0.5)
                        )
                    )

                    // Subtle crisp specular glint inside top-left of eye
                    oneEye.fill(
                        Path(ellipseIn: CGRect(x: -eyeWidth * 0.25, y: -h * 0.30, width: eyeWidth * 0.30, height: eyeWidth * 0.30)),
                        with: .color(Color.white.opacity(0.92))
                    )

                    // Cool serious subtle angled brow shutter cut along top of each eye!
                    if anim.blinkScaleY > 0.35 {
                        oneEye.drawLayer { browLayer in
                            browLayer.rotate(by: Angle(radians: Double(browTilt)))
                            let shutterRect = CGRect(x: -eyeWidth * 0.72, y: -h * 0.72, width: eyeWidth * 1.44, height: h * 0.34)
                            browLayer.fill(Path(shutterRect), with: .color(Color(red: 0.08, green: 0.11, blue: 0.21)))
                        }
                    }
                }
            }
        }
    }

    private func drawCoreDot(in ctx: inout GraphicsContext, center: CGPoint, radius: CGFloat, theme: BotColorTheme, pulse: CGFloat) {
        let haloR = radius * 2.2
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2)),
            with: .radialGradient(
                Gradient(colors: [theme.eyeGlow.opacity(0.45 * Double(pulse)), Color.clear]),
                center: center, startRadius: 0.5, endRadius: haloR
            )
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(theme.eyeGlow.opacity(0.65 + 0.35 * Double(pulse)))
        )
    }
}

struct OptimusRailBadge: View {
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            BotAvatarView(shape: "duo", colorId: "black", size: 36, active: false)
            Circle()
                .fill(Color(red: 0.98, green: 0.68, blue: 0.12))
                .frame(width: 13, height: 13)
                .overlay(
                    Image(systemName: "star.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                )
                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                .offset(x: 2, y: 1)
        }
        .frame(width: 38, height: 38)
    }
}
