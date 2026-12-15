import SwiftUI

struct DM7LevelFader: View {
    let title: String
    let accessibilityName: String
    let range: ClosedRange<Double>
    let ticks: [Double]
    let value: Double
    let selected: Bool
    let onSelect: () -> Void
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    @State private var grabOffset: CGFloat?

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                .foregroundStyle(DM7Palette.muted)
            GeometryReader { geometry in
                let height = max(geometry.size.height - 16, 1)
                let span = range.upperBound - range.lowerBound
                let center = 8 + CGFloat((range.upperBound - value) / span) * height
                ZStack(alignment: .top) {
                    Canvas { context, size in
                        let x = size.width / 2
                        let track = CGRect(x: x - 2, y: 8, width: 4, height: height)
                        context.fill(Path(roundedRect: track, cornerRadius: 2), with: .color(Color(white: 0.08)))
                        for db in ticks {
                            let y = 8 + CGFloat((range.upperBound - db) / span) * height
                            var tick = Path()
                            tick.move(to: CGPoint(x: 1, y: y))
                            tick.addLine(to: CGPoint(x: 6, y: y))
                            tick.move(to: CGPoint(x: size.width - 6, y: y))
                            tick.addLine(to: CGPoint(x: size.width - 1, y: y))
                            context.stroke(tick, with: .color(Color(white: 0.58)), lineWidth: 0.75)
                        }
                    }
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(white: 0.72), Color(white: 0.38), Color(white: 0.55)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay {
                            VStack(spacing: 2) {
                                Rectangle().fill(Color(white: 0.24)).frame(height: 1)
                                Rectangle().fill(Color(white: 0.24)).frame(height: 1)
                            }.padding(.horizontal, 3)
                        }
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color(white: 0.16), lineWidth: 1))
                        .frame(width: 19, height: 12)
                        .position(x: geometry.size.width / 2, y: center)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if grabOffset == nil {
                            onSelect()
                            grabOffset = abs(gesture.startLocation.y - center) <= 9
                                ? gesture.startLocation.y - center : 0
                        }
                        let y = min(max(gesture.location.y - (grabOffset ?? 0) - 8, 0), height)
                        onChange(range.upperBound - span * Double(y / height))
                    }
                    .onEnded { _ in
                        grabOffset = nil
                        onEnd()
                    })
            }
            Text(String(format: "%.1f", value))
                .font(.custom("Allo Variable", size: 8, relativeTo: .caption).monospacedDigit())
                .foregroundStyle(DM7Palette.ink)
                .frame(maxWidth: .infinity)
                .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2)
                    .stroke(selected ? Color(red: 0.55, green: 0.84, blue: 0.90) : .clear, lineWidth: 1))
                .onTapGesture(perform: onSelect)
            Text("dB").font(.system(size: 6)).foregroundStyle(DM7Palette.muted)
        }
        .frame(width: 27)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(String(format: "%.1f decibels", value))
        .accessibilityAdjustableAction { direction in
            onSelect()
            switch direction {
            case .increment: onChange(min(range.upperBound, value + 1))
            case .decrement: onChange(max(range.lowerBound, value - 1))
            @unknown default: return
            }
            onEnd()
        }
    }
}
