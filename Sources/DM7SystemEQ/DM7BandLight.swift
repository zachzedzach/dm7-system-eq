import AppKit
import Metal
import QuartzCore
import SwiftUI

// The LEDs use standard color on SDR screens and extended color on HDR screens.
struct DM7BandLight: NSViewRepresentable {
    enum Shape: Float { case strip = 0, ring = 1, meter = 2 }
    let band: Int
    let shape: Shape
    var level: Float = 0
    @AppStorage("dm7IndicatorBrightness") private var brightness = 1.0

    func makeNSView(context: Context) -> LightView { LightView() }

    func updateNSView(_ view: LightView, context: Context) {
        view.update(band: band, shape: shape.rawValue, brightness: Float(brightness), level: level)
    }

    final class LightView: NSView {
        private let metalLayer = CAMetalLayer()
        private var band = 0
        private var shape: Float = 0
        private var brightness: Float = 0
        private var level: Float = 0
        private var lastDrawableSize: CGSize = .zero
        private var observers: [NSObjectProtocol] = []

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            metalLayer.device = LightRenderer.shared?.device
            metalLayer.pixelFormat = .bgra8Unorm_srgb
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
            metalLayer.wantsExtendedDynamicRangeContent = false
            metalLayer.isOpaque = false
            metalLayer.framebufferOnly = true
            if LightRenderer.shared != nil { layer?.addSublayer(metalLayer) }
        }

        required init?(coder: NSCoder) { fatalError() }

        deinit {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers.removeAll()
            guard let window else { return }
            let center = NotificationCenter.default
            for (name, object) in [
                (NSWindow.didChangeScreenNotification, window as AnyObject),
                (NSApplication.didChangeScreenParametersNotification, NSApp as AnyObject),
                (NSApplication.didBecomeActiveNotification, NSApp as AnyObject)
            ] {
                observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    self?.render()
                })
            }
            render()
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            if metalLayer.frame != bounds { metalLayer.frame = bounds }
            let scale = window?.backingScaleFactor ?? 2
            if metalLayer.contentsScale != scale { metalLayer.contentsScale = scale }
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            if size != lastDrawableSize {
                lastDrawableSize = size
                metalLayer.drawableSize = size
                render()
            }
        }

        func update(band: Int, shape: Float, brightness: Float, level: Float) {
            // The meter has 28 segments. Render only when a segment changes.
            let displayLevel = shape == Shape.meter.rawValue ? ceil(min(max(level, 0), 1) * 28) / 28 : level
            guard self.band != band || self.shape != shape || self.brightness != brightness || self.level != displayLevel else { return }
            self.band = band
            self.shape = shape
            self.brightness = brightness
            self.level = displayLevel
            render()
        }

        private func render() {
            guard let renderer = LightRenderer.shared else {
                needsDisplay = true
                return
            }
            let headroom = Float(max(1, window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1))
            let extended = headroom > 1
            if metalLayer.wantsExtendedDynamicRangeContent != extended {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                metalLayer.wantsExtendedDynamicRangeContent = extended
                metalLayer.pixelFormat = extended ? .rgba16Float : .bgra8Unorm_srgb
                metalLayer.colorspace = CGColorSpace(name: extended
                    ? CGColorSpace.extendedLinearDisplayP3 : CGColorSpace.displayP3)
                CATransaction.commit()
            }
            renderer.draw(layer: metalLayer, band: band, shape: shape,
                          brightness: brightness, headroom: headroom, level: level)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard LightRenderer.shared == nil, let context = NSGraphicsContext.current?.cgContext else { return }
            let colors = DM7PerceptualColor.bandLinearP3
            let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
            func color(_ index: Int) -> CGColor {
                let rgb = colors[index]
                let gain = CGFloat(min(max(brightness, 0), 1))
                return CGColor(colorSpace: space, components: [
                    CGFloat(rgb.x) * gain, CGFloat(rgb.y) * gain, CGFloat(rgb.z) * gain, 1
                ])!
            }
            if shape == Shape.meter.rawValue {
                let segment = max(2, (bounds.height - 27) / 28)
                for index in 0..<28 where Float(index) / 28 < min(max(level, 0), 1) {
                    context.setFillColor(color(index > 24 ? 0 : index > 18 ? 2 : 3))
                    context.fill(CGRect(x: 3, y: 4 + CGFloat(index) * (segment + 1),
                                        width: max(0, bounds.width - 6), height: segment))
                }
                return
            }
            context.setStrokeColor(color(min(max(band, 0), 3)))
            if shape == Shape.ring.rawValue {
                context.setLineWidth(2)
                context.strokeEllipse(in: CGRect(x: bounds.midX - 10, y: bounds.midY - 10, width: 20, height: 20))
            } else {
                context.setLineWidth(6.3)
                context.move(to: CGPoint(x: bounds.midX - 15.1, y: bounds.midY + 0.24))
                context.addQuadCurve(to: CGPoint(x: bounds.midX + 15.1, y: bounds.midY + 0.24),
                                     control: CGPoint(x: bounds.midX, y: bounds.midY - 3.6))
                context.strokePath()
            }
        }
    }
}

final class LightRenderer {
    static let shared = LightRenderer()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let extendedPipeline: MTLRenderPipelineState
    private let standardPipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let shader = """
        #include <metal_stdlib>
        using namespace metal;
        struct Vertex { float4 position [[position]]; float2 uv; };
        vertex Vertex lightVertex(uint id [[vertex_id]]) {
            float2 p[] = {float2(-1,-1), float2(3,-1), float2(-1,3)};
            return {float4(p[id], 0, 1), p[id] * 0.5 + 0.5};
        }
        fragment float4 lightFragment(Vertex v [[stage_in]], constant float4 &color [[buffer(0)]],
                                      constant float4 &params [[buffer(1)]],
                                      constant float4 *meterColors [[buffer(2)]],
                                      constant float4 &meterInfo [[buffer(3)]]) {
            if (params.x > 1.5) {
                float y = v.uv.y * params.w - 4.0;
                float segment = max(2.0, (params.w - 27.0) / 28.0);
                float index = floor(y / (segment + 1.0));
                float within = y - index * (segment + 1.0);
                float x = v.uv.x * params.z;
                if (index < 0 || index >= 28 || within >= segment ||
                    x < 3 || x >= params.z - 3 || index / 28.0 >= clamp(meterInfo.x, 0.0, 1.0))
                    return float4(0);
                int zone = index > 24 ? 2 : (index > 18 ? 1 : 0);
                return float4(meterColors[zone].rgb * params.y, 1);
            }
            float2 p = (v.uv - 0.5) * params.zw;
            float distance;
            if (params.x > 0.5) {
                // The 20-point node outline, with a 2-point stroke.
                distance = abs(length(p) - 10.0) - 1.0;
            } else {
                // A shallow curved window with squared, softly rounded ends.
                float u = clamp(p.x / 16.0, -1.0, 1.0);
                float2 q = abs(float2(p.x, p.y + 1.92 * (1.0 - u * u) - 0.24)) - float2(15.1, 2.25);
                distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.9;
            }
            float aa = max(fwidth(distance), 0.001);
            float coverage = 1.0 - smoothstep(-aa * 0.5, aa * 0.5, distance);
            return float4(color.rgb * params.y * coverage, coverage);
        }
        """
        guard let library = try? device.makeLibrary(source: shader, options: nil),
              let vertex = library.makeFunction(name: "lightVertex"),
              let fragment = library.makeFunction(name: "lightFragment") else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        guard let extendedPipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        guard let standardPipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.extendedPipeline = extendedPipeline
        self.standardPipeline = standardPipeline
    }

    func draw(layer: CAMetalLayer, band: Int, shape: Float, brightness: Float, headroom: Float, level: Float = 0) {
        guard layer.drawableSize.width > 0, layer.drawableSize.height > 0,
              let drawable = layer.nextDrawable(),
              let command = encode(texture: drawable.texture, size: layer.bounds.size, band: band,
                                   shape: shape, brightness: brightness, headroom: headroom, level: level) else { return }
        command.present(drawable)
        command.commit()
    }

    private func encode(texture: MTLTexture, size: CGSize, band: Int, shape: Float,
                        brightness: Float, headroom: Float, level: Float = 0) -> MTLCommandBuffer? {
        guard let command = queue.makeCommandBuffer() else { return nil }
        var color = Self.bandColors[min(max(band, 0), 3)]
        var meterColors = Self.meterColors
        var meterInfo = SIMD4<Float>(level, 0, 0, 0)
        let gain = max(1, headroom) * min(max(brightness, 0), 1)
        var params = SIMD4<Float>(shape, gain, Float(size.width), Float(size.height))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(texture.pixelFormat == .bgra8Unorm_srgb ? standardPipeline : extendedPipeline)
        encoder.setFragmentBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentBytes(&meterColors, length: MemoryLayout<SIMD4<Float>>.stride * 3, index: 2)
        encoder.setFragmentBytes(&meterInfo, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return command
    }

    private static let bandColors: [SIMD4<Float>] = DM7PerceptualColor.bandLinearP3.map {
        SIMD4(Float($0.x), Float($0.y), Float($0.z), 1)
    }
    private static let meterColors: [SIMD4<Float>] = [bandColors[3], bandColors[2], bandColors[0]]

    // Render to a floating-point texture for the shape and brightness checks.
    func sampleIndicator(band: Int, shape: Float, brightness: Float, headroom: Float,
                         x: Int, y: Int, size: CGSize = CGSize(width: 54, height: 15), level: Float = 0) -> SIMD4<Float>? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
            width: Int(size.width * 2), height: Int(size.height * 2), mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: descriptor),
              let command = encode(texture: texture, size: size, band: band, shape: shape,
                                   brightness: brightness, headroom: headroom, level: level)
        else { return nil }
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        var bits = [UInt16](repeating: 0, count: 4)
        texture.getBytes(&bits, bytesPerRow: 8, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return SIMD4(Float(Float16(bitPattern: bits[0])), Float(Float16(bitPattern: bits[1])),
                     Float(Float16(bitPattern: bits[2])), Float(Float16(bitPattern: bits[3])))
    }

    // The standard target stores transfer-encoded Display P3 in BGRA order.
    func sampleStandardIndicator(band: Int, shape: Float, brightness: Float,
                                 x: Int, y: Int, size: CGSize = CGSize(width: 54, height: 15),
                                 level: Float = 0) -> SIMD4<Float>? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
            width: Int(size.width * 2), height: Int(size.height * 2), mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: descriptor),
              let command = encode(texture: texture, size: size, band: band, shape: shape,
                                   brightness: brightness, headroom: 1, level: level)
        else { return nil }
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&bytes, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return SIMD4(Float(bytes[2]) / 255, Float(bytes[1]) / 255,
                     Float(bytes[0]) / 255, Float(bytes[3]) / 255)
    }
}
