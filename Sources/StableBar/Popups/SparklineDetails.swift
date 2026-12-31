import SwiftUI

/// The area between a sparkline and the bottom edge.
struct SparklineArea: Shape {
    let samples: [Double]

    func path(in rect: CGRect) -> Path {
        guard samples.count > 1 else { return Path() }
        var path = Sparkline(samples: samples).path(in: rect)
        path.addLine(to: CGPoint(x: Sparkline.point(samples.count - 1, of: samples.count, value: 0, in: rect.size).x, y: rect.height))
        path.addLine(to: CGPoint(x: Sparkline.point(0, of: samples.count, value: 0, in: rect.size).x, y: rect.height))
        path.closeSubpath()
        return path
    }
}

/// Marks the sample under the pointer and shows its value as a percentage.
struct SparklineScrub: View {
    let samples: [Double]
    let accent: Color
    let foreground: Color
    @State private var pointerX: CGFloat?

    /// `pointerX` starts the view with the pointer over it; tests use it, as drawing has no pointer.
    init(samples: [Double], accent: Color, foreground: Color, pointerX: CGFloat? = nil) {
        self.samples = samples
        self.accent = accent
        self.foreground = foreground
        _pointerX = State(initialValue: pointerX)
    }

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                guard let pointerX, let index = Sparkline.index(at: pointerX, width: size.width, count: samples.count) else { return }
                let value = min(max(samples[index], 0), 1)
                let point = Sparkline.point(index, of: samples.count, value: value, in: size)
                var line = Path()
                line.move(to: CGPoint(x: point.x, y: 0))
                line.addLine(to: CGPoint(x: point.x, y: size.height))
                context.stroke(line, with: .color(foreground.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                context.fill(Path(ellipseIn: CGRect(x: point.x - 5.5, y: point.y - 5.5, width: 11, height: 11)),
                             with: .color(accent.opacity(0.24)))
                context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(accent))

                let label = context.resolve(Text(verbatim: "\(Int((value * 100).rounded()))%")
                    .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(foreground))
                let text = label.measure(in: size)
                // Beside the line, on the side with more room.
                let x = point.x < size.width / 2 ? point.x + 8 : point.x - 8 - text.width
                context.draw(label, in: CGRect(origin: CGPoint(x: x, y: 0), size: text))
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                pointerX = if case let .active(location) = phase { location.x } else { nil }
            }
        }
        .accessibilityHidden(true)
    }
}
