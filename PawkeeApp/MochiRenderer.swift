import CoreGraphics
import PawkeeCore
import SwiftUI

enum PawkeeRenderer {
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
}
