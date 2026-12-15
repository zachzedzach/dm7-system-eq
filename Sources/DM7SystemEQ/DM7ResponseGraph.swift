import AppKit
import SwiftUI

private enum GraphTarget: Equatable {
    case band(Int)
    case highPass
    case lowPass
}

private enum BandDragMode: Equatable {
    case free
    case chooseAxis
    case frequency
    case gain
    case quality
}

/// The analyzer redraws frequently; the EQ response only changes with settings.
private final class DM7ResponseCurveCache {
    private let lock = NSLock()
    private var lastSettings: DM7EQSettings?
    private var lastCount = 0
    private var lastValues: [Double] = []

    func values(settings: DM7EQSettings, count: Int) -> [Double] {
        lock.lock()
        defer { lock.unlock() }
        if lastSettings == settings, lastCount == count { return lastValues }
        lastValues = DM7EQProcessor.responseCurve(settings: settings, count: count).map { min(max($0, -20), 20) }
        lastSettings = settings
        lastCount = count
        return lastValues
    }
}

/// Keeps a drag anchored to the parameter values at the moment its mode
/// changes. Modifier changes can therefore happen without jumping the band.
struct DM7BandDragState {
    // Horizontal points needed to double Q while Shift is held.
    static let qualityPointsPerOctave = 20.0
    private var anchorBand: DM7BandSettings
    private var anchorTranslation: CGSize = .zero
    private var mode: BandDragMode
    private var lockedAxis: BandDragMode?

    init(band: DM7BandSettings, shiftDown: Bool, commandDown: Bool) {
        anchorBand = band
        mode = shiftDown ? .quality : (commandDown ? .chooseAxis : .free)
    }

    mutating func update(
        current: DM7BandSettings,
        translation: CGSize,
        shiftDown: Bool,
        commandDown: Bool,
        plotSize: CGSize
    ) -> DM7BandSettings {
        if !commandDown { lockedAxis = nil }
        let desiredMode: BandDragMode = shiftDown
            ? .quality
            : (commandDown ? (lockedAxis ?? .chooseAxis) : .free)
        if desiredMode != mode {
            anchorBand = current
            anchorTranslation = translation
            mode = desiredMode
        }

        let dx = translation.width - anchorTranslation.width
        let dy = translation.height - anchorTranslation.height
        if mode == .chooseAxis, hypot(dx, dy) >= 6 {
            mode = abs(dx) >= abs(dy) ? .frequency : .gain
            lockedAxis = mode
        }

        var next = current
        let frequency = anchorBand.frequency * pow(1_000, Double(dx / max(plotSize.width, 1)))
        let gain = anchorBand.gain - Double(dy / max(plotSize.height, 1)) * 40
        switch mode {
        case .free:
            next.frequency = min(max(frequency, current.kind.frequencyRange.lowerBound), current.kind.frequencyRange.upperBound)
            next.gain = min(max(gain, -20), 20)
        case .frequency:
            next.frequency = min(max(frequency, current.kind.frequencyRange.lowerBound), current.kind.frequencyRange.upperBound)
        case .gain:
            next.gain = min(max(gain, -20), 20)
        case .quality:
            next.q = min(max(anchorBand.q * pow(2, Double(dx) / Self.qualityPointsPerOctave), 0.1), 10)
        case .chooseAxis:
            break
        }
        return next
    }
}

private struct StaticGraphKey: Equatable {
    let settings: DM7EQSettings
    let selectedBand: Int
}

private struct StaticGraphLayer: View, Equatable {
    let key: StaticGraphKey
    let draw: (inout GraphicsContext, CGSize) -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }
    var body: some View { Canvas { context, size in draw(&context, size) } }
}

private struct GraphGridLayer: View, Equatable {
    let showRTA: Bool
    let draw: (inout GraphicsContext, CGSize) -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.showRTA == rhs.showRTA }
    var body: some View { Canvas { context, size in draw(&context, size) } }
}

struct DM7ResponseGraph: View {
    // Keep the same curve on both sides of a drag. Changing resolution on
    // release forces both graph layers to rebuild and makes the node hitch.
    private static let curveSampleCount = 360
    var settings: DM7EQSettings
    let meters: DM7LiveMeters
    var rtaEnabled = true
    @Binding var selectedBand: Int
    var onPreviewChange: (DM7EQSettings) -> Void
    var onSettingsChange: (DM7EQSettings) -> Void
    @State private var previewSettings: DM7EQSettings?
    private var displayedSettings: DM7EQSettings { previewSettings ?? settings }
    @State private var dragTarget: GraphTarget?
    @State private var bandDrag: DM7BandDragState?
    @State private var filterStartFrequency: Double?
    @State private var responseCache = DM7ResponseCurveCache()

    private let left: CGFloat = 38
    private let right: CGFloat = 30
    private let top: CGFloat = 14
    private let bottom: CGFloat = 29

    var body: some View {
        GeometryReader { geometry in
            let key = StaticGraphKey(settings: displayedSettings, selectedBand: selectedBand)
            ZStack {
                GraphGridLayer(showRTA: rtaEnabled, draw: drawGrid).equatable()
                StaticGraphLayer(key: key, draw: drawCurveFill).equatable()
                DM7SpectrumLayer(meters: meters, enabled: rtaEnabled)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                StaticGraphLayer(key: key, draw: drawForeground).equatable()
                OutputClipIndicator(meters: meters)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.trailing, right + 4)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        updateDrag(
                            start: gesture.startLocation,
                            translation: gesture.translation,
                            shiftDown: NSEvent.modifierFlags.contains(.shift),
                            commandDown: NSEvent.modifierFlags.contains(.command),
                            size: geometry.size
                        )
                    }
                    .onEnded { gesture in
                        if dragTarget != nil {
                            updateDrag(
                                start: gesture.startLocation, translation: gesture.translation,
                                shiftDown: NSEvent.modifierFlags.contains(.shift),
                                commandDown: NSEvent.modifierFlags.contains(.command), size: geometry.size
                            )
                        }
                        if let previewSettings {
                            onSettingsChange(previewSettings)
                        }
                        dragTarget = nil
                        bandDrag = nil
                        filterStartFrequency = nil
                    }
            )
        }
        .accessibilityLabel("DM7 equalizer response graph")
        .onChange(of: settings) { _, committed in
            // Hold the last drawn position until the committed value arrives.
            if previewSettings == committed { previewSettings = nil }
        }
        .onDisappear {
            if let previewSettings {
                onSettingsChange(previewSettings)
                self.previewSettings = nil
            }
        }
        .accessibilityHint("Drag a numbered band point to change frequency and gain. Hold Shift and drag sideways to change Q. Hold Command and drag to lock to frequency or gain. Drag enabled HPF or LPF diamonds to move their cutoff frequency.")
    }

    private func drawGrid(context: inout GraphicsContext, size: CGSize) {
        let plot = CGRect(x: left, y: top, width: size.width - left - right, height: size.height - top - bottom)
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0x121317)))

        for db in stride(from: -20, through: 20, by: 10) {
            let y = yForGain(Double(db), plot: plot)
            var line = Path(); line.move(to: CGPoint(x: plot.minX, y: y)); line.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(line, with: .color(db == 0 ? Color(hex: 0x8FAE3F) : Color(hex: 0x3B3D45)), lineWidth: db == 0 ? 1.35 : 0.8)
            context.draw(Text(db > 0 ? "+\(db)" : "\(db)").font(.custom("Allo Variable", size: 8)).foregroundColor(Color(hex: 0xB5BCBD)), at: CGPoint(x: 18, y: y))
            if rtaEnabled {
                let level = Int((Double(20 - db) / 40 * 70).rounded())
                context.draw(Text(level == 0 ? "0" : "−\(level)")
                    .font(.custom("Allo Variable", size: 7).monospacedDigit())
                    .foregroundColor(Color(hex: 0xAABAC2)),
                    at: CGPoint(x: plot.maxX + 15, y: y))
            }
        }
        if rtaEnabled {
            context.draw(Text("dBFS").font(.custom("Allo Variable", size: 6))
                .foregroundColor(Color(hex: 0xAABAC2)), at: CGPoint(x: plot.maxX + 15, y: 5))
        }

        let ticks: [(Double, String)] = [(20,"20"),(50,"50"),(100,"100"),(200,"200"),(500,"500"),(1_000,"1k"),(2_000,"2k"),(5_000,"5k"),(10_000,"10k"),(20_000,"20k")]
        for (frequency, label) in ticks {
            let x = xForFrequency(frequency, plot: plot)
            var line = Path(); line.move(to: CGPoint(x: x, y: plot.minY)); line.addLine(to: CGPoint(x: x, y: plot.maxY))
            context.stroke(line, with: .color(Color(hex: 0x33363D)), lineWidth: 0.8)
            context.draw(Text(label).font(.custom("Allo Variable", size: 8).monospacedDigit()).foregroundColor(Color(hex: 0xAAB2B4)), at: CGPoint(x: x, y: plot.maxY + 14))
        }

    }

    private func drawCurveFill(context: inout GraphicsContext, size: CGSize) {
        let plot = CGRect(x: left, y: top, width: size.width - left - right, height: size.height - top - bottom)
        var responsePoints: [CGPoint] = []
        let sampleCount = Self.curveSampleCount
        let responseValues = responseCache.values(settings: displayedSettings, count: sampleCount)
        for (index, db) in responseValues.enumerated() {
            let fraction = Double(index) / Double(sampleCount)
            let point = CGPoint(x: plot.minX + CGFloat(fraction) * plot.width, y: yForGain(db, plot: plot))
            responsePoints.append(point)
        }
        if let first = responsePoints.first, let last = responsePoints.last {
            var responseFill = Path()
            responseFill.move(to: CGPoint(x: first.x, y: yForGain(0, plot: plot)))
            responseFill.addLine(to: first)
            for point in responsePoints.dropFirst() { responseFill.addLine(to: point) }
            responseFill.addLine(to: CGPoint(x: last.x, y: yForGain(0, plot: plot)))
            responseFill.closeSubpath()
            context.fill(responseFill, with: .color(Color(hex: 0x9DBE35).opacity(0.16)))
        }

    }

    private func drawForeground(context: inout GraphicsContext, size: CGSize) {
        let plot = CGRect(x: left, y: top, width: size.width - left - right, height: size.height - top - bottom)
        let count = Self.curveSampleCount
        let values = responseCache.values(settings: displayedSettings, count: count)
        var response = Path()
        for (index, db) in values.enumerated() {
            let point = CGPoint(x: plot.minX + CGFloat(Double(index) / Double(count)) * plot.width,
                                y: yForGain(db, plot: plot))
            if index == 0 { response.move(to: point) } else { response.addLine(to: point) }
        }
        context.stroke(response, with: .color(Color(hex: 0xB8CE3D)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        context.draw(
            Text("ch 1")
                .font(.custom("Allo Variable", size: 23).weight(.semibold))
                .foregroundColor(Color(hex: 0xD8DCE0).opacity(0.74)),
            at: CGPoint(x: plot.midX, y: plot.minY + 20)
        )

        let points = displayedSettings.bands.map {
            CGPoint(x: xForFrequency($0.frequency, plot: plot), y: yForGain($0.gain, plot: plot))
        }
        if points.indices.contains(selectedBand) {
            let point = points[selectedBand]
            var guide = Path()
            guide.move(to: CGPoint(x: point.x, y: plot.minY))
            guide.addLine(to: CGPoint(x: point.x, y: plot.maxY))
            context.stroke(guide, with: .color(DM7PerceptualColor.nodeColors[selectedBand].opacity(0.55)), lineWidth: 1)
        }
        drawFilterMarker(displayedSettings.highPass, plot: plot, context: &context)
        drawFilterMarker(displayedSettings.lowPass, plot: plot, context: &context)
        let drawOrder = displayedSettings.bands.indices.filter { $0 != selectedBand } + [selectedBand]
        for index in drawOrder where displayedSettings.bands.indices.contains(index) {
            let band = displayedSettings.bands[index]
            let point = points[index]
            let color = DM7PerceptualColor.nodeColors[index]
            let outer = Path(ellipseIn: CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20))
            let inner = Path(ellipseIn: CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16))
            let active = band.isEnabled && displayedSettings.isEnabled
            context.fill(outer, with: .color(Color(hex: 0x262C30)))
            context.stroke(outer, with: .color(Color(hex: 0xA1A8AC).opacity(active ? 0.9 : 0.35)), lineWidth: 1.5)
            context.fill(inner, with: .color(color.opacity(active ? 1 : 0.4)))
            context.draw(Text("\(index + 1)").font(.custom("Allo Variable", size: 9).weight(.bold))
                .foregroundColor(Color(hex: 0x202326)), at: point)
        }
        drawBandAnnotations(points: points, plot: plot, context: &context)

    }

    private func drawBandAnnotations(points: [CGPoint], plot: CGRect, context: inout GraphicsContext) {
        guard points.indices.contains(selectedBand) else { return }
        let order = [selectedBand] + points.indices.filter { $0 != selectedBand }
        var occupied = points.map { CGRect(x: $0.x - 11, y: $0.y - 11, width: 22, height: 22) }
        occupied.append(CGRect(x: plot.midX - 29, y: plot.minY + 6, width: 58, height: 28))

        for index in order {
            let point = points[index]
            let band = displayedSettings.bands[index]
            let selected = index == selectedBand
            let frequency = band.frequency >= 1_000
                ? String(format: "%.2fk", band.frequency / 1_000)
                : String(format: "%.0f", band.frequency)
            let gain = String(format: "%.1f", band.gain)
            let lines = selected
                ? [String(format: "Q:%.1f", band.q), "F:\(frequency)", "G:\(gain)"]
                : [frequency, gain]
            let width: CGFloat = selected ? 52 : 40
            let height = CGFloat(lines.count) * 10 + 2
            let candidates = [
                CGRect(x: point.x - width / 2, y: point.y - height - 13, width: width, height: height),
                CGRect(x: point.x - width - 13, y: point.y - height - 7, width: width, height: height),
                CGRect(x: point.x + 13, y: point.y - height - 7, width: width, height: height),
                CGRect(x: point.x - width / 2, y: point.y + 13, width: width, height: height),
                CGRect(x: point.x - width - 13, y: point.y + 7, width: width, height: height),
                CGRect(x: point.x + 13, y: point.y + 7, width: width, height: height)
            ].map { candidate in
                CGRect(
                    x: min(max(candidate.minX, plot.minX + 2), max(plot.minX + 2, plot.maxX - width - 2)),
                    y: min(max(candidate.minY, plot.minY + 2), max(plot.minY + 2, plot.maxY - height - 2)),
                    width: width, height: height
                )
            }
            func overlap(_ rect: CGRect) -> CGFloat {
                occupied.reduce(0) { total, other in
                    let intersection = rect.intersection(other)
                    return total + (intersection.isNull ? 0 : intersection.width * intersection.height)
                }
            }
            let rect = candidates.enumerated().min {
                let leftScore = overlap($0.element) + CGFloat($0.offset) * 0.1
                let rightScore = overlap($1.element) + CGFloat($1.offset) * 0.1
                return leftScore < rightScore
            }?.element ?? candidates[0]
            occupied.append(rect.insetBy(dx: -2, dy: -2))
            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Color(hex: 0x121317).opacity(0.72)))
            for (lineIndex, line) in lines.enumerated() {
                context.draw(
                    Text(line)
                        .font(.custom("Allo Variable", size: 8).weight(.semibold).monospacedDigit())
                        .foregroundColor(band.isEnabled && displayedSettings.isEnabled ? Color(hex: 0xE1E4E6) : Color(hex: 0x929A9E)),
                    at: CGPoint(x: rect.minX + 3, y: rect.minY + 1 + CGFloat(lineIndex) * 10),
                    anchor: .topLeading
                )
            }
        }
    }

    private func drawFilterMarker(_ filter: DM7EdgeFilter, plot: CGRect, context: inout GraphicsContext) {
        guard filter.isEnabled else { return }
        let point = CGPoint(x: xForFrequency(filter.frequency, plot: plot), y: yForGain(0, plot: plot))
        var diamond = Path()
        diamond.move(to: CGPoint(x: point.x, y: point.y - 8))
        diamond.addLine(to: CGPoint(x: point.x + 7, y: point.y))
        diamond.addLine(to: CGPoint(x: point.x, y: point.y + 8))
        diamond.addLine(to: CGPoint(x: point.x - 7, y: point.y))
        diamond.closeSubpath()
        context.fill(diamond, with: .color(Color(hex: 0x111617)))
        context.stroke(diamond, with: .color(Color(hex: 0xE0E5E5)), lineWidth: 1.5)
    }

    private func updateDrag(start: CGPoint, translation: CGSize, shiftDown: Bool, commandDown: Bool, size: CGSize) {
        let plot = CGRect(x: left, y: top, width: size.width - left - right, height: size.height - top - bottom)
        if dragTarget == nil {
            dragTarget = nearestTarget(to: start, plot: plot)
            if case .band(let index) = dragTarget {
                selectedBand = index
                bandDrag = DM7BandDragState(band: displayedSettings.bands[index], shiftDown: shiftDown, commandDown: commandDown)
            } else if dragTarget == .highPass {
                filterStartFrequency = displayedSettings.highPass.frequency
            } else if dragTarget == .lowPass {
                filterStartFrequency = displayedSettings.lowPass.frequency
            }
        }
        guard let dragTarget else { return }
        var next = displayedSettings
        switch dragTarget {
        case .band(let index):
            if var drag = bandDrag {
                next.bands[index] = drag.update(
                    current: displayedSettings.bands[index], translation: translation,
                    shiftDown: shiftDown, commandDown: commandDown, plotSize: plot.size
                )
                bandDrag = drag
            }
        case .highPass:
            let frequency = (filterStartFrequency ?? displayedSettings.highPass.frequency) * pow(1_000, Double(translation.width / max(plot.width, 1)))
            next.highPass.frequency = min(max(frequency, DM7EdgeKind.highPass.frequencyRange.lowerBound), DM7EdgeKind.highPass.frequencyRange.upperBound)
        case .lowPass:
            let frequency = (filterStartFrequency ?? displayedSettings.lowPass.frequency) * pow(1_000, Double(translation.width / max(plot.width, 1)))
            next.lowPass.frequency = min(max(frequency, DM7EdgeKind.lowPass.frequencyRange.lowerBound), DM7EdgeKind.lowPass.frequencyRange.upperBound)
        }
        if next != displayedSettings {
            previewSettings = next
            onPreviewChange(next)
        }
    }

    private func nearestTarget(to location: CGPoint, plot: CGRect) -> GraphTarget? {
        let indices = [selectedBand] + displayedSettings.bands.indices.filter { $0 != selectedBand }
        var candidates: [(GraphTarget, CGFloat)] = indices.filter { displayedSettings.bands.indices.contains($0) }.map { index in
            let band = displayedSettings.bands[index]
            let point = CGPoint(x: xForFrequency(band.frequency, plot: plot), y: yForGain(band.gain, plot: plot))
            return (.band(index), hypot(point.x - location.x, point.y - location.y))
        }
        if displayedSettings.highPass.isEnabled {
            candidates.append((.highPass, abs(xForFrequency(displayedSettings.highPass.frequency, plot: plot) - location.x) + abs(yForGain(0, plot: plot) - location.y)))
        }
        if displayedSettings.lowPass.isEnabled {
            candidates.append((.lowPass, abs(xForFrequency(displayedSettings.lowPass.frequency, plot: plot) - location.x) + abs(yForGain(0, plot: plot) - location.y)))
        }
        // The visible band radius is 10 points; extend only the hit area.
        return candidates.min(by: { $0.1 < $1.1 }).flatMap { $0.1 <= 13 ? $0.0 : nil }
    }

    private func xForFrequency(_ frequency: Double, plot: CGRect) -> CGFloat {
        plot.minX + CGFloat(log(max(frequency, 20) / 20) / log(1_000)) * plot.width
    }
    private func yForGain(_ gain: Double, plot: CGRect) -> CGFloat {
        plot.minY + CGFloat((20 - min(max(gain, -20), 20)) / 40) * plot.height
    }
}

private struct OutputClipIndicator: View {
    @ObservedObject var meters: DM7LiveMeters

    var body: some View {
        if meters.snapshot.outputClipped {
            Text("OUT CLIP")
                .font(.custom("Allo Variable", size: 8).weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color(red: 0.72, green: 0.13, blue: 0.13), in: RoundedRectangle(cornerRadius: 2))
                .accessibilityLabel("Output clipping")
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}
