import SwiftUI

// Front view of the DM7's tapered, fluted encoder and curved LED window.
struct DM7EncoderFace: View, Equatable {
    let angle: Double
    let color: Color
    let brightness: Double

    var body: some View {
        Canvas { context, size in
            var context = context
            context.scaleBy(x: size.width / 76, y: size.height / 76)
            func ellipse(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
            }
            func gradient(_ colors: [Color], _ start: CGPoint, _ end: CGPoint) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: start, endPoint: end)
            }
            func gray(_ value: Double) -> Color { Color(white: value) }

            context.fill(ellipse(18, 49, 40, 10), with: .color(.black.opacity(0.55)))
            context.fill(ellipse(18, 44, 40, 13), with: gradient(
                [gray(0.15), gray(0.39), gray(0.22), gray(0.10)], CGPoint(x: 18, y: 48), CGPoint(x: 58, y: 53)))
            context.stroke(ellipse(18, 44, 40, 13), with: .color(gray(0.12)), lineWidth: 0.8)

            var body = Path()
            body.move(to: CGPoint(x: 26, y: 14))
            body.addQuadCurve(to: CGPoint(x: 24, y: 38), control: CGPoint(x: 25, y: 26))
            body.addQuadCurve(to: CGPoint(x: 19.5, y: 47), control: CGPoint(x: 18.5, y: 45))
            body.addQuadCurve(to: CGPoint(x: 38, y: 53), control: CGPoint(x: 21, y: 53))
            body.addQuadCurve(to: CGPoint(x: 56.5, y: 47), control: CGPoint(x: 55, y: 53))
            body.addQuadCurve(to: CGPoint(x: 52, y: 38), control: CGPoint(x: 53, y: 42))
            body.addQuadCurve(to: CGPoint(x: 50, y: 14), control: CGPoint(x: 51, y: 26))
            body.closeSubpath()
            context.fill(body, with: gradient(
                [gray(0.04), gray(0.13), gray(0.07), gray(0.12), gray(0.03)],
                CGPoint(x: 19, y: 30), CGPoint(x: 57, y: 30)))
            var ribs = context
            ribs.clip(to: body)
            let phase = sin(angle * .pi / 180) * 0.7
            for i in 0..<13 {
                let t = (Double(i) + 0.5 + phase) / 13
                let theta = (t - 0.5) * .pi
                let x = sin(theta)
                var rib = Path()
                rib.move(to: CGPoint(x: 38 + 12 * x, y: 14))
                rib.addQuadCurve(to: CGPoint(x: 38 + 18 * x, y: 50),
                                 control: CGPoint(x: 38 + 14 * x, y: 34))
                ribs.stroke(rib, with: .color(.black.opacity(0.48)), lineWidth: 1.2)
                ribs.stroke(rib, with: .color(.white.opacity(0.06 * max(0.2, cos(theta)))), lineWidth: 0.4)
            }
            context.fill(ellipse(26, 8, 24, 12), with: gradient(
                [gray(0.42), gray(0.30), gray(0.24)], CGPoint(x: 28, y: 8), CGPoint(x: 48, y: 21)))
            context.stroke(ellipse(26, 8, 24, 12), with: .color(gray(0.19)), lineWidth: 0.8)
            let a = angle * .pi / 180
            var mark = Path()
            mark.move(to: CGPoint(x: 38 + 3.5 * sin(a), y: 14 - 1.75 * cos(a)))
            mark.addLine(to: CGPoint(x: 38 + 10 * sin(a), y: 14 - 5 * cos(a)))
            context.stroke(mark, with: .color(gray(0.14)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            context.stroke(mark, with: .color(.white), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

            context.fill(DM7ArcLED.path(in: CGRect(x: 22, y: 62, width: 32, height: 8)),
                         with: .color(color.opacity(brightness)))
        }
    }
}

enum DM7ArcLED {
    static func path(in rect: CGRect) -> Path {
        let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: x + 1, y: y + h * 0.12))
        path.addQuadCurve(to: CGPoint(x: x + w - 1, y: y + h * 0.12),
                          control: CGPoint(x: rect.midX, y: y + h * 0.60))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: y + h * 0.25), control: CGPoint(x: rect.maxX, y: y))
        path.addLine(to: CGPoint(x: rect.maxX, y: y + h * 0.69))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - 1, y: y + h * 0.82), control: CGPoint(x: rect.maxX, y: y + h * 0.8))
        path.addQuadCurve(to: CGPoint(x: x + 1, y: y + h * 0.82),
                          control: CGPoint(x: rect.midX, y: y + h * 1.30))
        path.addQuadCurve(to: CGPoint(x: x, y: y + h * 0.69), control: CGPoint(x: x, y: y + h * 0.8))
        path.addLine(to: CGPoint(x: x, y: y + h * 0.25))
        path.addQuadCurve(to: CGPoint(x: x + 1, y: y + h * 0.12), control: CGPoint(x: x, y: y))
        path.closeSubpath()
        return path
    }
}
