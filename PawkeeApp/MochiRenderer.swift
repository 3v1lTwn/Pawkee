import CoreGraphics
import PawkeeCore
import SwiftUI

enum PawkeeRenderer {
    static func drawBuiltInPet(
        id: UUID,
        in ctx: inout GraphicsContext,
        size: CGFloat,
        animationPhase: Double,
        gaitPhase: Double,
        state: PetState
    ) {
        switch id {
        case PetProfile.builtInBiscuitID:
            drawBiscuit(in: &ctx, size: size, animationPhase: animationPhase, gaitPhase: gaitPhase, state: state)
        case PetProfile.builtInPipID:
            drawPip(in: &ctx, size: size, animationPhase: animationPhase, gaitPhase: gaitPhase, state: state)
        default:
            drawMochi(in: &ctx, size: size, animationPhase: animationPhase, gaitPhase: gaitPhase, state: state)
        }
    }

    static func drawMochi(
        in ctx: inout GraphicsContext,
        size: CGFloat,
        animationPhase: Double,
        gaitPhase: Double,
        state: PetState
    ) {
        let w = size
        let h = size

        let furMain = Color(red: 0.97, green: 0.69, blue: 0.40)
        let furDark = Color(red: 0.82, green: 0.49, blue: 0.23)
        let belly = Color(red: 1.0, green: 0.94, blue: 0.87)
        let ink = Color(red: 0.24, green: 0.16, blue: 0.11)
        let pink = Color(red: 0.97, green: 0.69, blue: 0.72)

        // Tail
        let wag = sin(animationPhase * (state == .happy ? 12.0 : 4.0)) * w * 0.08
        var tail = Path()
        tail.move(to: CGPoint(x: w * 0.24, y: h * 0.66))
        tail.addQuadCurve(
            to: CGPoint(x: w * 0.16, y: h * 0.30 + wag),
            control: CGPoint(x: w * 0.06, y: h * 0.46 + wag)
        )
        ctx.stroke(tail, with: .color(furDark), style: StrokeStyle(lineWidth: max(5, w * 0.075), lineCap: .round))

        // Body
        let bodyRect = CGRect(x: w * 0.18, y: h * 0.48, width: w * 0.56, height: h * 0.40)
        let bodyPath = Path(ellipseIn: bodyRect)
        ctx.fill(bodyPath, with: .color(furMain))
        ctx.stroke(bodyPath, with: .color(ink), lineWidth: max(1.5, w * 0.018))

        // Belly
        let bellyPath = Path(ellipseIn: CGRect(x: w * 0.34, y: h * 0.62, width: w * 0.32, height: h * 0.22))
        ctx.fill(bellyPath, with: .color(belly))

        // Paws
        let isMoving = (state == .walking || state == .chasingCursor || state == .climbing)
        let strideOffset = isMoving ? sin(gaitPhase * .pi * 2) * w * 0.07 : 0
        let leftPaw = Path(ellipseIn: CGRect(x: w * 0.26 + strideOffset, y: h * 0.80, width: w * 0.14, height: h * 0.11))
        let rightPaw = Path(ellipseIn: CGRect(x: w * 0.53 - strideOffset, y: h * 0.80, width: w * 0.14, height: h * 0.11))
        ctx.fill(leftPaw, with: .color(belly))
        ctx.stroke(leftPaw, with: .color(ink), lineWidth: max(1.2, w * 0.015))
        ctx.fill(rightPaw, with: .color(belly))
        ctx.stroke(rightPaw, with: .color(ink), lineWidth: max(1.2, w * 0.015))

        // Head + Ears
        let hx = w * 0.66
        let hy = h * 0.44
        let hr = w * 0.22

        var earL = Path()
        earL.move(to: CGPoint(x: hx - hr * 0.72, y: hy - hr * 0.35))
        earL.addLine(to: CGPoint(x: hx - hr * 0.52, y: hy - hr * 1.25))
        earL.addLine(to: CGPoint(x: hx - hr * 0.08, y: hy - hr * 0.72))
        earL.closeSubpath()
        ctx.fill(earL, with: .color(furMain))
        ctx.stroke(earL, with: .color(ink), lineWidth: max(1.4, w * 0.016))

        var earR = Path()
        earR.move(to: CGPoint(x: hx + hr * 0.12, y: hy - hr * 0.72))
        earR.addLine(to: CGPoint(x: hx + hr * 0.56, y: hy - hr * 1.22))
        earR.addLine(to: CGPoint(x: hx + hr * 0.72, y: hy - hr * 0.32))
        earR.closeSubpath()
        ctx.fill(earR, with: .color(furMain))
        ctx.stroke(earR, with: .color(ink), lineWidth: max(1.4, w * 0.016))

        let headPath = Path(ellipseIn: CGRect(x: hx - hr, y: hy - hr * 0.88, width: hr * 2, height: hr * 1.76))
        ctx.fill(headPath, with: .color(furMain))
        ctx.stroke(headPath, with: .color(ink), lineWidth: max(1.5, w * 0.018))

        // Eyes
        let sleeping = (state == .sleeping)
        let blink = !sleeping && (animationPhase.truncatingRemainder(dividingBy: 4.2) > 4.05)
        if sleeping || blink {
            var eyes = Path()
            eyes.move(to: CGPoint(x: hx - hr * 0.30, y: hy - 2))
            eyes.addLine(to: CGPoint(x: hx - hr * 0.06, y: hy - 2))
            eyes.move(to: CGPoint(x: hx + hr * 0.20, y: hy - 2))
            eyes.addLine(to: CGPoint(x: hx + hr * 0.44, y: hy - 2))
            ctx.stroke(eyes, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        } else {
            let eL = Path(ellipseIn: CGRect(x: hx - hr * 0.29, y: hy - hr * 0.23, width: hr * 0.26, height: hr * 0.30))
            let eR = Path(ellipseIn: CGRect(x: hx + hr * 0.21, y: hy - hr * 0.23, width: hr * 0.26, height: hr * 0.30))
            ctx.fill(eL, with: .color(ink))
            ctx.fill(eR, with: .color(ink))
            let hL = Path(ellipseIn: CGRect(x: hx - hr * 0.18, y: hy - hr * 0.18, width: hr * 0.09, height: hr * 0.09))
            let hR = Path(ellipseIn: CGRect(x: hx + hr * 0.32, y: hy - hr * 0.18, width: hr * 0.09, height: hr * 0.09))
            ctx.fill(hL, with: .color(.white))
            ctx.fill(hR, with: .color(.white))
        }

        // Nose
        let nose = Path(ellipseIn: CGRect(x: hx + hr * 0.02, y: hy + hr * 0.09, width: hr * 0.20, height: hr * 0.14))
        ctx.fill(nose, with: .color(pink))
    }

    /// Biscuit the Pup: warm golden-cream fur, bouncy floppy ears, wagging tail, and cheerful collar.
    static func drawBiscuit(
        in ctx: inout GraphicsContext,
        size: CGFloat,
        animationPhase: Double,
        gaitPhase: Double,
        state: PetState
    ) {
        let w = size
        let h = size

        let furMain = Color(red: 0.96, green: 0.80, blue: 0.52)
        let furCream = Color(red: 1.0, green: 0.95, blue: 0.84)
        let earCaramel = Color(red: 0.72, green: 0.45, blue: 0.22)
        let ink = Color(red: 0.23, green: 0.15, blue: 0.10)
        let collarRed = Color(red: 0.88, green: 0.26, blue: 0.28)
        let tagGold = Color(red: 0.98, green: 0.82, blue: 0.24)

        let isMoving = (state == .walking || state == .chasingCursor || state == .climbing)
        let isExcited = (state == .happy || state == .chasingCursor || state == .eating)

        // Wagging fluffy tail
        let wagSpeed = isExcited ? 16.0 : (state == .sleeping ? 1.5 : 7.5)
        let wagAmp = isExcited ? w * 0.11 : w * 0.06
        let wag = sin(animationPhase * wagSpeed) * wagAmp
        var tail = Path()
        tail.move(to: CGPoint(x: w * 0.22, y: h * 0.62))
        tail.addQuadCurve(
            to: CGPoint(x: w * 0.12 + wag * 0.4, y: h * 0.36 + wag * 0.6),
            control: CGPoint(x: w * 0.06, y: h * 0.50 + wag * 0.4)
        )
        ctx.stroke(tail, with: .color(earCaramel), style: StrokeStyle(lineWidth: max(5.5, w * 0.08), lineCap: .round))

        // Body
        let bodyRect = CGRect(x: w * 0.17, y: h * 0.48, width: w * 0.56, height: h * 0.38)
        let bodyPath = Path(ellipseIn: bodyRect)
        ctx.fill(bodyPath, with: .color(furMain))
        ctx.stroke(bodyPath, with: .color(ink), lineWidth: max(1.5, w * 0.018))

        // Cream chest & belly patch
        let bellyPath = Path(ellipseIn: CGRect(x: w * 0.36, y: h * 0.58, width: w * 0.32, height: h * 0.25))
        ctx.fill(bellyPath, with: .color(furCream))

        // Paws with walk stride
        let strideOffset = isMoving ? sin(gaitPhase * .pi * 2) * w * 0.08 : 0
        let leftPaw = Path(ellipseIn: CGRect(x: w * 0.24 + strideOffset, y: h * 0.79, width: w * 0.15, height: h * 0.11))
        let rightPaw = Path(ellipseIn: CGRect(x: w * 0.52 - strideOffset, y: h * 0.79, width: w * 0.15, height: h * 0.11))
        ctx.fill(leftPaw, with: .color(furCream))
        ctx.stroke(leftPaw, with: .color(ink), lineWidth: max(1.2, w * 0.015))
        ctx.fill(rightPaw, with: .color(furCream))
        ctx.stroke(rightPaw, with: .color(ink), lineWidth: max(1.2, w * 0.015))

        // Collar & tiny gold tag
        var collar = Path()
        collar.move(to: CGPoint(x: w * 0.50, y: h * 0.56))
        collar.addQuadCurve(to: CGPoint(x: w * 0.72, y: h * 0.61), control: CGPoint(x: w * 0.62, y: h * 0.63))
        ctx.stroke(collar, with: .color(collarRed), style: StrokeStyle(lineWidth: max(3.5, w * 0.042), lineCap: .round))
        let tag = Path(ellipseIn: CGRect(x: w * 0.63, y: h * 0.615, width: w * 0.065, height: w * 0.065))
        ctx.fill(tag, with: .color(tagGold))
        ctx.stroke(tag, with: .color(ink), lineWidth: 1.0)

        // Head
        let hx = w * 0.66
        let hy = h * 0.42
        let hr = w * 0.22
        let earBounce = (isMoving || isExcited) ? sin(animationPhase * 12.0) * h * 0.025 : 0

        // Back floppy ear (behind head)
        let earRRect = CGRect(x: hx + hr * 0.34, y: hy - hr * 0.56 - earBounce, width: hr * 0.58, height: hr * 1.15)
        let earR = Path(roundedRect: earRRect, cornerRadius: hr * 0.28)
        ctx.fill(earR, with: .color(earCaramel))
        ctx.stroke(earR, with: .color(ink), lineWidth: max(1.4, w * 0.016))

        // Rounded pup head
        let headPath = Path(ellipseIn: CGRect(x: hx - hr, y: hy - hr * 0.86, width: hr * 2.0, height: hr * 1.72))
        ctx.fill(headPath, with: .color(furMain))
        ctx.stroke(headPath, with: .color(ink), lineWidth: max(1.5, w * 0.018))

        // Soft cream muzzle
        let muzzle = Path(ellipseIn: CGRect(x: hx + hr * 0.16, y: hy - hr * 0.02, width: hr * 0.92, height: hr * 0.64))
        ctx.fill(muzzle, with: .color(furCream))
        ctx.stroke(muzzle, with: .color(ink.opacity(0.65)), lineWidth: max(1.0, w * 0.012))

        // Front floppy ear
        let earLRect = CGRect(x: hx - hr * 0.98, y: hy - hr * 0.46 + earBounce, width: hr * 0.62, height: hr * 1.18)
        let earL = Path(roundedRect: earLRect, cornerRadius: hr * 0.30)
        ctx.fill(earL, with: .color(earCaramel))
        ctx.stroke(earL, with: .color(ink), lineWidth: max(1.4, w * 0.016))

        // Eyes
        let sleeping = (state == .sleeping)
        let blink = !sleeping && (animationPhase.truncatingRemainder(dividingBy: 3.8) > 3.66)
        if sleeping || blink {
            var eyes = Path()
            eyes.move(to: CGPoint(x: hx - hr * 0.22, y: hy - hr * 0.14))
            eyes.addLine(to: CGPoint(x: hx + hr * 0.02, y: hy - hr * 0.14))
            eyes.move(to: CGPoint(x: hx + hr * 0.26, y: hy - hr * 0.14))
            eyes.addLine(to: CGPoint(x: hx + hr * 0.48, y: hy - hr * 0.14))
            ctx.stroke(eyes, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        } else {
            let eL = Path(ellipseIn: CGRect(x: hx - hr * 0.20, y: hy - hr * 0.30, width: hr * 0.26, height: hr * 0.30))
            let eR = Path(ellipseIn: CGRect(x: hx + hr * 0.26, y: hy - hr * 0.30, width: hr * 0.26, height: hr * 0.30))
            ctx.fill(eL, with: .color(ink))
            ctx.fill(eR, with: .color(ink))
            let hL = Path(ellipseIn: CGRect(x: hx - hr * 0.10, y: hy - hr * 0.24, width: hr * 0.09, height: hr * 0.09))
            let hR = Path(ellipseIn: CGRect(x: hx + hr * 0.36, y: hy - hr * 0.24, width: hr * 0.09, height: hr * 0.09))
            ctx.fill(hL, with: .color(.white))
            ctx.fill(hR, with: .color(.white))
        }

        // Button nose & happy tongue
        let nose = Path(ellipseIn: CGRect(x: hx + hr * 0.58, y: hy + hr * 0.05, width: hr * 0.28, height: hr * 0.20))
        ctx.fill(nose, with: .color(ink))
        if isExcited {
            let tongue = Path(roundedRect: CGRect(x: hx + hr * 0.56, y: hy + hr * 0.34, width: hr * 0.20, height: hr * 0.24), cornerRadius: hr * 0.10)
            ctx.fill(tongue, with: .color(Color(red: 0.96, green: 0.50, blue: 0.58)))
        }
    }

    /// Pip the Bird: plump cheerful songbird with sky-blue plumage, crest feathers, and fluttering wings.
    static func drawPip(
        in ctx: inout GraphicsContext,
        size: CGFloat,
        animationPhase: Double,
        gaitPhase: Double,
        state: PetState
    ) {
        let w = size
        let h = size

        let featherMain = Color(red: 0.34, green: 0.72, blue: 0.94)
        let featherDark = Color(red: 0.20, green: 0.52, blue: 0.78)
        let bellyCream = Color(red: 1.0, green: 0.95, blue: 0.76)
        let beakGold = Color(red: 0.99, green: 0.68, blue: 0.18)
        let cheekPink = Color(red: 0.98, green: 0.62, blue: 0.68)
        let ink = Color(red: 0.14, green: 0.20, blue: 0.28)

        let isMoving = (state == .walking || state == .chasingCursor || state == .climbing)
        let isAirborne = (state == .falling || state == .dragged || state == .happy)
        let flapSpeed = isAirborne ? 20.0 : (isMoving ? 11.0 : 3.2)
        let flapAngle = sin(animationPhase * flapSpeed) * (isAirborne ? 0.52 : (isMoving ? 0.26 : 0.07))

        // Tail feathers
        var tail = Path()
        tail.move(to: CGPoint(x: w * 0.26, y: h * 0.62))
        tail.addLine(to: CGPoint(x: w * 0.08, y: h * 0.52 + CGFloat(flapAngle) * 10))
        tail.addLine(to: CGPoint(x: w * 0.12, y: h * 0.68 + CGFloat(flapAngle) * 8))
        tail.addLine(to: CGPoint(x: w * 0.26, y: h * 0.72))
        tail.closeSubpath()
        ctx.fill(tail, with: .color(featherDark))
        ctx.stroke(tail, with: .color(ink), lineWidth: max(1.3, w * 0.016))

        // Little bird feet with hop/walk stride
        let strideOffset = isMoving ? sin(gaitPhase * .pi * 2) * w * 0.06 : 0
        var feet = Path()
        let lx = w * 0.42 + strideOffset
        let rx = w * 0.58 - strideOffset
        feet.move(to: CGPoint(x: lx, y: h * 0.79))
        feet.addLine(to: CGPoint(x: lx, y: h * 0.89))
        feet.move(to: CGPoint(x: lx - w * 0.05, y: h * 0.89))
        feet.addLine(to: CGPoint(x: lx + w * 0.06, y: h * 0.89))
        feet.move(to: CGPoint(x: rx, y: h * 0.79))
        feet.addLine(to: CGPoint(x: rx, y: h * 0.89))
        feet.move(to: CGPoint(x: rx - w * 0.05, y: h * 0.89))
        feet.addLine(to: CGPoint(x: rx + w * 0.06, y: h * 0.89))
        ctx.stroke(feet, with: .color(beakGold), style: StrokeStyle(lineWidth: max(2.2, w * 0.026), lineCap: .round))

        // Head crest feathers
        var crest = Path()
        crest.move(to: CGPoint(x: w * 0.48, y: h * 0.30))
        crest.addQuadCurve(to: CGPoint(x: w * 0.44, y: h * 0.16), control: CGPoint(x: w * 0.40, y: h * 0.22))
        crest.addQuadCurve(to: CGPoint(x: w * 0.54, y: h * 0.26), control: CGPoint(x: w * 0.50, y: h * 0.21))
        crest.addQuadCurve(to: CGPoint(x: w * 0.58, y: h * 0.17), control: CGPoint(x: w * 0.58, y: h * 0.22))
        crest.addQuadCurve(to: CGPoint(x: w * 0.60, y: h * 0.30), control: CGPoint(x: w * 0.62, y: h * 0.24))
        crest.closeSubpath()
        ctx.fill(crest, with: .color(featherMain))
        ctx.stroke(crest, with: .color(ink), lineWidth: max(1.3, w * 0.015))

        // Plump round songbird body
        let bodyRect = CGRect(x: w * 0.22, y: h * 0.26, width: w * 0.56, height: h * 0.56)
        let bodyPath = Path(ellipseIn: bodyRect)
        ctx.fill(bodyPath, with: .color(featherMain))
        ctx.stroke(bodyPath, with: .color(ink), lineWidth: max(1.5, w * 0.018))

        // Sunny cream belly
        let bellyPath = Path(ellipseIn: CGRect(x: w * 0.36, y: h * 0.48, width: w * 0.36, height: h * 0.30))
        ctx.fill(bellyPath, with: .color(bellyCream))

        // Fluttering wing
        var wingCtx = ctx
        wingCtx.translateBy(x: w * 0.42, y: h * 0.54)
        wingCtx.rotate(by: .radians(-flapAngle))
        let wingPath = Path(ellipseIn: CGRect(x: -w * 0.17, y: -h * 0.07, width: w * 0.30, height: h * 0.19))
        wingCtx.fill(wingPath, with: .color(featherDark))
        wingCtx.stroke(wingPath, with: .color(ink), lineWidth: max(1.3, w * 0.015))

        // Rosy cheek blush
        let cheek = Path(ellipseIn: CGRect(x: w * 0.59, y: h * 0.48, width: w * 0.10, height: h * 0.065))
        ctx.fill(cheek, with: .color(cheekPink.opacity(0.65)))

        // Eyes
        let sleeping = (state == .sleeping)
        let blink = !sleeping && (animationPhase.truncatingRemainder(dividingBy: 3.4) > 3.28)
        if sleeping || blink {
            var eye = Path()
            eye.move(to: CGPoint(x: w * 0.58, y: h * 0.42))
            eye.addLine(to: CGPoint(x: w * 0.68, y: h * 0.42))
            ctx.stroke(eye, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        } else {
            let eye = Path(ellipseIn: CGRect(x: w * 0.58, y: h * 0.37, width: w * 0.10, height: w * 0.11))
            ctx.fill(eye, with: .color(ink))
            let glint = Path(ellipseIn: CGRect(x: w * 0.62, y: h * 0.39, width: w * 0.036, height: w * 0.036))
            ctx.fill(glint, with: .color(.white))
        }

        // Cheerful golden beak (opens slightly when happy!)
        let beakOpen = (state == .happy || state == .eating) ? h * 0.03 : 0
        var upperBeak = Path()
        upperBeak.move(to: CGPoint(x: w * 0.74, y: h * 0.42))
        upperBeak.addLine(to: CGPoint(x: w * 0.89, y: h * 0.46 - beakOpen))
        upperBeak.addLine(to: CGPoint(x: w * 0.75, y: h * 0.49))
        upperBeak.closeSubpath()
        ctx.fill(upperBeak, with: .color(beakGold))
        ctx.stroke(upperBeak, with: .color(ink), lineWidth: max(1.2, w * 0.014))

        var lowerBeak = Path()
        lowerBeak.move(to: CGPoint(x: w * 0.75, y: h * 0.49))
        lowerBeak.addLine(to: CGPoint(x: w * 0.86, y: h * 0.51 + beakOpen))
        lowerBeak.addLine(to: CGPoint(x: w * 0.73, y: h * 0.54))
        lowerBeak.closeSubpath()
        ctx.fill(lowerBeak, with: .color(beakGold))
        ctx.stroke(lowerBeak, with: .color(ink), lineWidth: max(1.2, w * 0.014))
    }

    static func drawToy(in ctx: inout GraphicsContext, toy: PetToyEngine, viewHeight: CGFloat) {
        let cx = toy.center.x
        let cy = viewHeight - toy.center.y
        let r = toy.size * 0.5
        var tCtx = ctx
        tCtx.translateBy(x: cx, y: cy)
        tCtx.rotate(by: .radians(toy.rotation))
        let sy = max(0.68, min(1.3, toy.squashY))
        tCtx.scaleBy(x: 1.0 / sqrt(sy), y: sy)

        if toy.kind == .ball {
            let circle = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            tCtx.fill(
                circle,
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.88, green: 1.0, blue: 0.37), Color(red: 0.49, green: 0.74, blue: 0.09)]),
                    center: CGPoint(x: -r * 0.3, y: -r * 0.3),
                    startRadius: r * 0.1,
                    endRadius: r
                )
            )
            var seam1 = Path()
            seam1.move(to: CGPoint(x: -r * 0.45, y: -r * 0.8))
            seam1.addQuadCurve(to: CGPoint(x: -r * 0.45, y: r * 0.8), control: CGPoint(x: r * 0.2, y: 0))
            var seam2 = Path()
            seam2.move(to: CGPoint(x: r * 0.45, y: -r * 0.8))
            seam2.addQuadCurve(to: CGPoint(x: r * 0.45, y: r * 0.8), control: CGPoint(x: -r * 0.2, y: 0))
            tCtx.stroke(seam1, with: .color(.white.opacity(0.85)), lineWidth: 2)
            tCtx.stroke(seam2, with: .color(.white.opacity(0.85)), lineWidth: 2)
        } else {
            let biscuit = Color(red: 0.85, green: 0.60, blue: 0.29)
            let border = Color(red: 0.54, green: 0.34, blue: 0.12)
            let k = r * 0.42
            for (bx, by) in [(-r * 0.7, -k * 0.5), (-r * 0.7, k * 0.5), (r * 0.7, -k * 0.5), (r * 0.7, k * 0.5)] {
                let knob = Path(ellipseIn: CGRect(x: bx - k, y: by - k, width: k * 2, height: k * 2))
                tCtx.fill(knob, with: .color(biscuit))
                tCtx.stroke(knob, with: .color(border), lineWidth: 1.5)
            }
            let bar = Path(CGRect(x: -r * 0.7, y: -k * 0.6, width: r * 1.4, height: k * 1.2))
            tCtx.fill(bar, with: .color(biscuit))
        }
    }

    static func drawAccessory(
        in ctx: inout GraphicsContext,
        size: CGFloat,
        accessory: PetAccessory,
        drawRect: CGRect? = nil,
        anchor: PetAccessoryAnchor? = nil,
        fitOffset: AccessoryFitOffset = .zero,
        isBuiltIn: Bool,
        profileID: UUID? = nil
    ) {
        guard accessory != .none else { return }
        let frame = drawRect ?? CGRect(x: 0, y: 0, width: size, height: size)
        let resolvedAnchor = anchor ?? (isBuiltIn ? PetAccessoryAnchor.builtIn(for: profileID) : .defaultSideProfile)
        let ink = Color(red: 0.18, green: 0.12, blue: 0.08)

        let dx = CGFloat(fitOffset.offsetX) * size
        let dy = CGFloat(fitOffset.offsetY) * size
        let userScale = CGFloat(fitOffset.scale)

        let headX = frame.minX + resolvedAnchor.headTop.x * frame.width + dx
        let headTopY = frame.minY + resolvedAnchor.headTop.y * frame.height + dy
        let eyeX = frame.minX + resolvedAnchor.eyeCenter.x * frame.width + dx
        let eyeY = frame.minY + resolvedAnchor.eyeCenter.y * frame.height + dy
        let neckX = frame.minX + resolvedAnchor.neck.x * frame.width + dx
        let neckY = frame.minY + resolvedAnchor.neck.y * frame.height + dy

        // Scale accessories proportionally to the pet's actual head width (clamped for extreme aspect ratios)
        let rawHeadRef = resolvedAnchor.headWidthRatio * frame.width
        let headRef = max(size * 0.24, min(size * 0.52, rawHeadRef)) * userScale

        switch accessory {
        case .none:
            break

        case .bowTie:
            let bw = headRef * 0.27
            let bh = headRef * 0.16
            let red = Color(red: 0.90, green: 0.22, blue: 0.30)
            let darkRed = Color(red: 0.68, green: 0.12, blue: 0.20)
            var leftWing = Path()
            leftWing.move(to: CGPoint(x: neckX, y: neckY))
            leftWing.addLine(to: CGPoint(x: neckX - bw, y: neckY - bh))
            leftWing.addLine(to: CGPoint(x: neckX - bw, y: neckY + bh))
            leftWing.closeSubpath()
            var rightWing = Path()
            rightWing.move(to: CGPoint(x: neckX, y: neckY))
            rightWing.addLine(to: CGPoint(x: neckX + bw, y: neckY - bh))
            rightWing.addLine(to: CGPoint(x: neckX + bw, y: neckY + bh))
            rightWing.closeSubpath()
            ctx.fill(leftWing, with: .color(red))
            ctx.fill(rightWing, with: .color(red))
            ctx.stroke(leftWing, with: .color(darkRed), lineWidth: max(1.0, headRef * 0.024))
            ctx.stroke(rightWing, with: .color(darkRed), lineWidth: max(1.0, headRef * 0.024))
            let knot = Path(ellipseIn: CGRect(x: neckX - bw * 0.28, y: neckY - bh * 0.45, width: bw * 0.56, height: bh * 0.90))
            ctx.fill(knot, with: .color(darkRed))

        case .partyHat:
            let hatW = headRef * 0.56
            let hatH = headRef * 0.58
            let baseY = headTopY + headRef * 0.06
            let apexX = headX + hatW * 0.06
            let apexY = baseY - hatH
            var cone = Path()
            cone.move(to: CGPoint(x: headX - hatW * 0.5, y: baseY))
            cone.addLine(to: CGPoint(x: apexX, y: apexY))
            cone.addLine(to: CGPoint(x: headX + hatW * 0.5, y: baseY))
            cone.closeSubpath()
            ctx.fill(
                cone,
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.98, green: 0.36, blue: 0.62), Color(red: 0.45, green: 0.32, blue: 0.95)]),
                    startPoint: CGPoint(x: apexX, y: apexY),
                    endPoint: CGPoint(x: headX, y: baseY)
                )
            )
            ctx.stroke(cone, with: .color(.white.opacity(0.65)), lineWidth: max(1.0, headRef * 0.028))
            // Festive dots
            let dotD = headRef * 0.09
            let d1 = Path(ellipseIn: CGRect(x: headX - hatW * 0.16, y: baseY - hatH * 0.45, width: dotD, height: dotD))
            let d2 = Path(ellipseIn: CGRect(x: headX + hatW * 0.08, y: baseY - hatH * 0.28, width: dotD, height: dotD))
            ctx.fill(d1, with: .color(.yellow))
            ctx.fill(d2, with: .color(.cyan))
            // Pom-pom
            let pomR = headRef * 0.10
            let pom = Path(ellipseIn: CGRect(x: apexX - pomR, y: apexY - pomR, width: pomR * 2, height: pomR * 2))
            ctx.fill(pom, with: .color(Color(red: 1.0, green: 0.86, blue: 0.28)))

        case .sunglasses:
            let lensW = headRef * 0.34
            let lensH = headRef * 0.21
            let gap = headRef * 0.08
            let leftRect = CGRect(x: eyeX - gap * 0.5 - lensW, y: eyeY - lensH * 0.5, width: lensW, height: lensH)
            let rightRect = CGRect(x: eyeX + gap * 0.5, y: eyeY - lensH * 0.5, width: lensW, height: lensH)
            let leftLens = Path(roundedRect: leftRect, cornerRadius: lensH * 0.35)
            let rightLens = Path(roundedRect: rightRect, cornerRadius: lensH * 0.35)
            ctx.fill(leftLens, with: .color(Color(red: 0.10, green: 0.11, blue: 0.16).opacity(0.92)))
            ctx.fill(rightLens, with: .color(Color(red: 0.10, green: 0.11, blue: 0.16).opacity(0.92)))
            ctx.stroke(leftLens, with: .color(ink), lineWidth: max(1.2, headRef * 0.032))
            ctx.stroke(rightLens, with: .color(ink), lineWidth: max(1.2, headRef * 0.032))
            var bridge = Path()
            bridge.move(to: CGPoint(x: leftRect.maxX, y: eyeY - lensH * 0.15))
            bridge.addLine(to: CGPoint(x: rightRect.minX, y: eyeY - lensH * 0.15))
            ctx.stroke(bridge, with: .color(ink), lineWidth: max(1.5, headRef * 0.04))
            // Specular glint
            var glint = Path()
            glint.move(to: CGPoint(x: leftRect.minX + lensW * 0.24, y: leftRect.minY + lensH * 0.24))
            glint.addLine(to: CGPoint(x: leftRect.minX + lensW * 0.56, y: leftRect.minY + lensH * 0.24))
            glint.move(to: CGPoint(x: rightRect.minX + lensW * 0.24, y: rightRect.minY + lensH * 0.24))
            glint.addLine(to: CGPoint(x: rightRect.minX + lensW * 0.56, y: rightRect.minY + lensH * 0.24))
            ctx.stroke(glint, with: .color(.white.opacity(0.58)), style: StrokeStyle(lineWidth: max(1.2, headRef * 0.03), lineCap: .round))

        case .crown:
            let cw = headRef * 0.62
            let ch = headRef * 0.36
            let baseY = headTopY + headRef * 0.06
            var crown = Path()
            crown.move(to: CGPoint(x: headX - cw * 0.5, y: baseY))
            crown.addLine(to: CGPoint(x: headX - cw * 0.55, y: baseY - ch * 0.85))
            crown.addLine(to: CGPoint(x: headX - cw * 0.22, y: baseY - ch * 0.42))
            crown.addLine(to: CGPoint(x: headX, y: baseY - ch))
            crown.addLine(to: CGPoint(x: headX + cw * 0.22, y: baseY - ch * 0.42))
            crown.addLine(to: CGPoint(x: headX + cw * 0.55, y: baseY - ch * 0.85))
            crown.addLine(to: CGPoint(x: headX + cw * 0.5, y: baseY))
            crown.closeSubpath()
            ctx.fill(
                crown,
                with: .linearGradient(
                    Gradient(colors: [Color(red: 1.0, green: 0.88, blue: 0.30), Color(red: 0.92, green: 0.64, blue: 0.12)]),
                    startPoint: CGPoint(x: headX, y: baseY - ch),
                    endPoint: CGPoint(x: headX, y: baseY)
                )
            )
            ctx.stroke(crown, with: .color(Color(red: 0.65, green: 0.42, blue: 0.06)), lineWidth: max(1.1, headRef * 0.028))
            // Royal jewels
            let gemSize = headRef * 0.085
            ctx.fill(Path(ellipseIn: CGRect(x: headX - gemSize * 0.5, y: baseY - ch * 0.42, width: gemSize, height: gemSize)), with: .color(.red))
            ctx.fill(Path(ellipseIn: CGRect(x: headX - cw * 0.30, y: baseY - ch * 0.30, width: gemSize * 0.85, height: gemSize * 0.85)), with: .color(.cyan))
            ctx.fill(Path(ellipseIn: CGRect(x: headX + cw * 0.22, y: baseY - ch * 0.30, width: gemSize * 0.85, height: gemSize * 0.85)), with: .color(.green))
        }
    }
}
