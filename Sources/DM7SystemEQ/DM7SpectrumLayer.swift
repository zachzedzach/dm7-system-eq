import AppKit
import Combine
import SwiftUI

// The analyzer paints into its own view so meter updates do not relayout the console.
struct DM7SpectrumLayer: NSViewRepresentable {
    let meters: DM7LiveMeters
    let enabled: Bool

    func makeNSView(context: Context) -> SpectrumView { SpectrumView(meters: meters) }

    func updateNSView(_ view: SpectrumView, context: Context) {
        view.setEnabled(enabled)
    }

    final class SpectrumView: NSView {
        private var subscription: AnyCancellable?
        private var bars: [Float] = []
        private var peaks: [Float] = []
        private var enabled = true

        init(meters: DM7LiveMeters) {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            subscription = meters.$snapshot.sink { [weak self] snapshot in
                guard let self, self.enabled else { return }
                guard self.bars != snapshot.spectrum || self.peaks != snapshot.spectrumPeaks else { return }
                self.bars = snapshot.spectrum
                self.peaks = snapshot.spectrumPeaks
                self.needsDisplay = true
            }
        }

        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func setEnabled(_ value: Bool) {
            guard enabled != value else { return }
            enabled = value
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard enabled, !bars.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
            let plot = CGRect(x: 38, y: 14, width: bounds.width - 68, height: bounds.height - 43)
            guard plot.width > 0, plot.height > 0 else { return }
            let cell = plot.width / CGFloat(bars.count)
            let width = max(0.75, cell - min(2, cell * 0.24))
            let barPath = CGMutablePath()
            let capPath = CGMutablePath()
            for (index, value) in bars.enumerated() {
                let level = min(max(CGFloat(value), 0), 1)
                let height = max(1, level * plot.height)
                let x = plot.minX + CGFloat(index) * cell + (cell - width) * 0.5
                barPath.addRect(CGRect(x: x, y: plot.maxY - height, width: width, height: height))
                if peaks.indices.contains(index), peaks[index] > 0.015 {
                    let peak = min(max(CGFloat(peaks[index]), level), 1)
                    capPath.addRect(CGRect(x: x, y: max(plot.minY, plot.maxY - peak * plot.height - 2),
                                           width: width, height: 1.5))
                }
            }
            context.setFillColor(NSColor(srgbRed: 134/255, green: 152/255, blue: 165/255, alpha: 0.76).cgColor)
            context.addPath(barPath)
            context.fillPath()
            context.setFillColor(NSColor(srgbRed: 187/255, green: 200/255, blue: 208/255, alpha: 0.9).cgColor)
            context.addPath(capPath)
            context.fillPath()
        }
    }
}

struct DM7MeterRailLayer: NSViewRepresentable {
    let meters: DM7LiveMeters
    let input: Bool
    let channel: Int

    func makeNSView(context: Context) -> RailView { RailView(meters: meters, input: input, channel: channel) }
    func updateNSView(_ view: RailView, context: Context) {}

    final class RailView: NSView {
        private let light = DM7BandLight.LightView(frame: .zero)
        private var subscription: AnyCancellable?
        private var brightnessObserver: NSObjectProtocol?
        private var segments = 0
        private var decibels: Int?
        private static let colors = [3, 2, 0].flatMap { band -> [CGColor] in
            let color = NSColor(DM7PerceptualColor.bandColors[band]).usingColorSpace(.sRGB) ?? .gray
            return [color.withAlphaComponent(0.16).cgColor, color.withAlphaComponent(0.95).cgColor]
        }
        private static let backgroundColor = NSColor(srgbRed: 23/255, green: 28/255, blue: 30/255, alpha: 1).cgColor
        private static let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Allo Variable", size: 7) ?? .monospacedDigitSystemFont(ofSize: 7, weight: .regular),
            .foregroundColor: NSColor(srgbRed: 205/255, green: 210/255, blue: 216/255, alpha: 0.8)
        ]
        private var cachedSize: CGSize = .zero
        private var segmentRects: [CGRect] = []
        private var segmentColorIndices: [[Int]] = []
        private var textSizes: [String: CGSize] = [:]

        init(meters: DM7LiveMeters, input: Bool, channel: Int) {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            addSubview(light)
            light.update(band: 0, shape: DM7BandLight.Shape.meter.rawValue, brightness: brightness, level: 0)
            subscription = meters.$snapshot.sink { [weak self] snapshot in
                let level = (input ? snapshot.inputPeaks : snapshot.outputPeaks)[channel]
                self?.update(level)
            }
            brightnessObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.updateLight() }
        }

        required init?(coder: NSCoder) { fatalError() }
        deinit { if let brightnessObserver { NotificationCenter.default.removeObserver(brightnessObserver) } }
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private var brightness: Float {
            let defaults = UserDefaults.standard
            return Float(defaults.object(forKey: "dm7IndicatorBrightness") == nil ? 1 : defaults.double(forKey: "dm7IndicatorBrightness"))
        }

        private func update(_ level: Float) {
            let bounded = min(max(level, 0), 1)
            let count = Int(ceil(bounded * 28))
            let db = bounded > 0 ? Int(60 * Double(bounded) - 60) : nil
            if count != segments {
                segments = count
                updateLight()
                needsDisplay = true
            }
            if db != decibels {
                decibels = db
                needsDisplay = true
            }
        }

        private func updateLight() {
            light.update(band: 0, shape: DM7BandLight.Shape.meter.rawValue,
                         brightness: brightness, level: Float(segments) / 28)
        }

        override func layout() {
            super.layout()
            let rect = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 12))
            if light.frame != rect { light.frame = rect }
        }

        private func cacheSegments(height: CGFloat) {
            guard cachedSize != bounds.size || segmentRects.isEmpty else { return }
            cachedSize = bounds.size
            let segmentHeight = max(2, (height - 27) / 28)
            segmentRects = (0..<28).map { index in
                CGRect(x: 3, y: height - 4 - CGFloat(index + 1) * segmentHeight - CGFloat(index),
                       width: max(0, bounds.width - 6), height: segmentHeight)
            }
            segmentColorIndices = (0...28).map { lit in
                (0..<28).map { index in
                    let zone = index > 24 ? 2 : index > 18 ? 1 : 0
                    return zone * 2 + (index < lit ? 1 : 0)
                }
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let height = max(0, bounds.height - 12)
            cacheSegments(height: height)
            context.setFillColor(Self.backgroundColor)
            context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: bounds.width, height: height),
                                   cornerWidth: 2, cornerHeight: 2, transform: nil))
            context.fillPath()
            for index in 0..<28 {
                context.setFillColor(Self.colors[segmentColorIndices[segments][index]])
                context.fill(segmentRects[index])
            }
            let label = decibels.map(String.init) ?? "−∞"
            let text = label as NSString
            let size: CGSize
            if let cached = textSizes[label] {
                size = cached
            } else {
                size = text.size(withAttributes: Self.textAttributes)
                textSizes[label] = size
            }
            text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: height + 2), withAttributes: Self.textAttributes)
        }
    }
}

struct DM7CompactLiveLayer: NSViewRepresentable {
    enum Mode: Equatable { case bridge, gain(gate: Bool, enabled: Bool) }
    let meters: DM7LiveMeters
    let mode: Mode

    func makeNSView(context: Context) -> CompactView { CompactView(meters: meters, mode: mode) }
    func updateNSView(_ view: CompactView, context: Context) { view.setMode(mode) }

    final class CompactView: NSView {
        private var subscription: AnyCancellable?
        private var mode: Mode
        private var snapshot = DM7MeterSnapshot()
        private var lastDisplay = ""

        init(meters: DM7LiveMeters, mode: Mode) {
            self.mode = mode
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            subscription = meters.$snapshot.sink { [weak self] next in
                guard let self else { return }
                self.snapshot = next
                self.invalidateDisplayIfNeeded()
            }
        }

        required init?(coder: NSCoder) { fatalError() }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func setMode(_ next: Mode) {
            guard mode != next else { return }
            mode = next
            lastDisplay = ""
            invalidateDisplayIfNeeded()
        }

        private var reduction: Float {
            if case .gain(let gate, _) = mode {
                return gate ? snapshot.gateGainReductionDB : snapshot.compressorGainReductionDB
            }
            return 0
        }

        private func invalidateDisplayIfNeeded() {
            let key: String
            switch mode {
            case .bridge:
                key = "b" + String(Int(max(0, min(1, snapshot.outputPeaks[0])) * 100))
            case .gain:
                key = "g" + String(Int(ceil(min(abs(reduction) / 24, 1) * 16))) + "/" + String(Int(reduction.rounded()))
            }
            guard key != lastDisplay else { return }
            lastDisplay = key
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            switch mode {
            case .bridge:
                let width = max(0, (bounds.width - 11) / 12)
                let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                    colors: [NSColor(srgbRed: 0.157, green: 0.91, blue: 0.475, alpha: 1).cgColor,
                             NSColor(srgbRed: 213/255, green: 195/255, blue: 77/255, alpha: 1).cgColor] as CFArray,
                    locations: [0, 1])
                for index in 0..<12 {
                    let x = CGFloat(index) * (width + 1)
                    context.setFillColor(NSColor(srgbRed: 39/255, green: 50/255, blue: 58/255, alpha: 1).cgColor)
                    context.fill(CGRect(x: x, y: 0, width: width, height: bounds.height))
                    let height = bounds.height * max(index == 0 ? CGFloat(snapshot.outputPeaks[0]) : 0, 0.08)
                    context.saveGState()
                    context.clip(to: CGRect(x: x, y: 0, width: width, height: height))
                    if let gradient { context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: []) }
                    context.restoreGState()
                }
            case .gain(let gate, let enabled):
                let height = max(0, bounds.height - 12)
                context.setFillColor(NSColor(srgbRed: 21/255, green: 26/255, blue: 32/255, alpha: 1).cgColor)
                context.fill(CGRect(x: 0, y: 12, width: bounds.width, height: height))
                let color = gate ? NSColor(srgbRed: 234/255, green: 165/255, blue: 61/255, alpha: 1)
                                 : NSColor(srgbRed: 77/255, green: 156/255, blue: 235/255, alpha: 1)
                let segment = max(2, (height - 12) / 16)
                let lit = enabled ? Int(ceil(min(abs(reduction) / 24, 1) * 16)) : 0
                for index in 0..<16 {
                    context.setFillColor(color.withAlphaComponent(index < lit ? 0.95 : 0.15).cgColor)
                    context.fill(CGRect(x: 2, y: 14 + CGFloat(index) * (segment + 1), width: max(0, bounds.width - 4), height: segment))
                }
                let text = String(format: "%.0f", reduction) as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 6, weight: .regular),
                    .foregroundColor: NSColor(srgbRed: 0.94, green: 0.95, blue: 0.95, alpha: 1)]
                let size = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: 2), withAttributes: attrs)
            }
        }
    }
}
