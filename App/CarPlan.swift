import SwiftUI

/// A neutral five-seat car from above, for models without dedicated artwork. Seats and wheels
/// share the built-in saloon's positions, so the same controls and tyre readings line up. The front is at the top.
struct CarPlan: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            // Units are fractions of the car's length, measured from its center.
            let length = size.height
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size.width / 2 + x * length, y: size.height / 2 + y * length) }
            func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) -> Path {
                Path(roundedRect: CGRect(origin: point(x - width / 2, y - height / 2), size: CGSize(width: width * length, height: height * length)),
                     cornerRadius: radius * length, style: .continuous)
            }
            // Mirrors the right-hand edge to close a symmetric outline.
            func outline(_ edge: [(x: CGFloat, y: CGFloat, c1: (CGFloat, CGFloat), c2: (CGFloat, CGFloat))], from start: (CGFloat, CGFloat)) -> Path {
                var path = Path()
                path.move(to: point(start.0, start.1))
                for step in edge {
                    path.addCurve(to: point(step.x, step.y), control1: point(step.c1.0, step.c1.1), control2: point(step.c2.0, step.c2.1))
                }
                var previous = edge.map { ($0.x, $0.y) }
                previous.insert(start, at: 0)
                for (index, step) in edge.enumerated().reversed() {
                    if index == edge.count - 1 { path.addLine(to: point(-step.x, step.y)) }
                    path.addCurve(to: point(-previous[index].0, previous[index].1), control1: point(-step.c2.0, step.c2.1), control2: point(-step.c1.0, step.c1.1))
                }
                path.closeSubpath()
                return path
            }

            let dark = scheme == .dark
            let edge = Color(white: dark ? 0.62 : 0.5), glass = Color(red: 0.13, green: 0.17, blue: 0.21)
            for side in [-1.0, 1.0] {
                context.fill(box(0.207 * side, -0.142, 0.034, 0.032, radius: 0.012), with: .color(Color(white: dark ? 0.5 : 0.66)))
            }
            let body = outline([
                (0.176, -0.40, (0.115, -0.487), (0.165, -0.462)),
                (0.192, -0.05, (0.188, -0.31), (0.192, -0.18)),
                (0.182, 0.38, (0.192, 0.14), (0.194, 0.28)),
                (0.075, 0.484, (0.172, 0.458), (0.13, 0.484))
            ], from: (0.05, -0.487))
            context.fill(body, with: .linearGradient(
                Gradient(colors: [0.58, 0.86, 0.95, 0.86, 0.58].map { Color(white: dark ? $0 * 0.78 : $0) }),
                startPoint: point(-0.19, 0), endPoint: point(0.19, 0)))
            context.stroke(body, with: .color(edge), lineWidth: 1)

            for side in [-1.0, 1.0] {
                var crease = Path()
                crease.move(to: point(0.075 * side, -0.455))
                crease.addQuadCurve(to: point(0.128 * side, -0.245), control: point(0.122 * side, -0.36))
                context.stroke(crease, with: .color(edge.opacity(0.7)), lineWidth: 1)
                var lamp = Path()
                lamp.move(to: point(0.108 * side, -0.462))
                lamp.addQuadCurve(to: point(0.168 * side, -0.405), control: point(0.155 * side, -0.447))
                context.stroke(lamp, with: .color(.white), style: StrokeStyle(lineWidth: 0.012 * length, lineCap: .round))
                var tail = Path()
                tail.move(to: point(0.02 * side, 0.472))
                tail.addQuadCurve(to: point(0.168 * side, 0.425), control: point(0.15 * side, 0.47))
                context.stroke(tail, with: .color(Color(red: 0.78, green: 0.1, blue: 0.12)), style: StrokeStyle(lineWidth: 0.009 * length, lineCap: .round))
            }

            let cabin = outline([
                (0.146, -0.215, (0.09, -0.262), (0.138, -0.25)),
                (0.158, 0.05, (0.158, -0.13), (0.158, -0.04)),
                (0.138, 0.315, (0.158, 0.17), (0.15, 0.27)),
                (0.06, 0.352, (0.13, 0.345), (0.10, 0.352))
            ], from: (0.05, -0.262))
            context.fill(cabin, with: .color(glass))
            context.fill(box(0, 0.06, 0.286, 0.4, radius: 0.035), with: .color(Color(white: 0.23)))
            context.fill(box(0, -0.132, 0.27, 0.04, radius: 0.016), with: .color(Color(white: 0.12)))
            context.fill(box(0, -0.03, 0.032, 0.17, radius: 0.012), with: .color(Color(white: 0.14)))
            let leather = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(white: 0.72), Color(white: 0.56)]), startPoint: point(0, -0.12), endPoint: point(0, 0.24))
            context.fill(box(0, 0.165, 0.286, 0.115, radius: 0.026), with: leather)
            for x in [-0.087, 0.087] {
                context.fill(box(x, -0.052, 0.112, 0.108, radius: 0.024), with: leather)
                context.fill(box(x, 0.012, 0.106, 0.034, radius: 0.014), with: .color(Color(white: 0.8)))
                context.fill(box(x, 0.034, 0.056, 0.02, radius: 0.008), with: .color(Color(white: 0.66)))
                context.fill(box(x, 0.226, 0.112, 0.034, radius: 0.014), with: .color(Color(white: 0.8)))
            }
            let wheel = Path(ellipseIn: CGRect(origin: point(-0.121, -0.142), size: CGSize(width: 0.068 * length, height: 0.03 * length)))
            context.stroke(wheel, with: .color(Color(white: 0.55)), lineWidth: 0.008 * length)
            context.fill(box(0, 0.305, 0.22, 0.012, radius: 0.006), with: .color(.white.opacity(0.14)))
        }
    }
}
