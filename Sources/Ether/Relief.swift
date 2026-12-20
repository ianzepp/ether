import MetalKit
import SwiftUI
import simd

enum Asset {
    static func data(_ name: String) throws -> Data {
        let url =
            Bundle.main.url(forResource: name, withExtension: nil)
            ?? URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/" + name)
        return try Data(contentsOf: url)
    }
}

typealias Point3 = SIMD3<Float>
typealias Point4 = SIMD4<Float>

struct MapCamera: Equatable {
    var yaw: Float = 0
    var elevation: Float = 0.72
    var zoom: Float = 1
    var pan = SIMD2<Float>.zero
    var roads = true
    var contours = true
    var right: Point3 { Point3(cos(yaw), sin(yaw), 0) }
    var eye: Point3 { Point3(sin(yaw) * cos(elevation), -cos(yaw) * cos(elevation), sin(elevation)) }
    var up: Point3 { cross(eye, right) }
    func scale(_ size: CGSize) -> Float { Float(min(size.width / 117, size.height / 66)) * zoom }
    func project(_ point: Point3, _ size: CGSize) -> CGPoint {
        let s = scale(size)
        let x = Float(size.width) * (0.5 + pan.x * 0.5) + dot(right, point) * s
        let y = Float(size.height) * (0.5 - pan.y * 0.5) - dot(up, point) * s
        return CGPoint(x: Double(x), y: Double(y))
    }
    mutating func magnify(_ amount: Float) {
        zoom = min(12, max(0.54, zoom * amount))
    }
    mutating func home() { self = MapCamera(roads: roads, contours: contours) }
}

struct MapUniforms {
    let right, up, eye, options: Point4
    init(_ c: MapCamera, _ size: CGSize) {
        let s = c.scale(size) * 2
        right = Point4(c.right, s / Float(size.width))
        up = Point4(c.up, s / Float(size.height))
        eye = Point4(c.eye, 0)
        options = Point4(c.pan.x, c.pan.y, c.contours ? 1 : 0, c.roads ? 1 : 0)
    }
}

final class Relief {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let mesh: MTLBuffer
    let roads: MTLTexture
    let pipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let hills: [Int16]
    let sites: [Station]
    let counties: [Station]
    static let width = 1536, height = 1024
    init() throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let commands = gpu.makeCommandQueue() else {
            throw RadioError("A Metal device is required.")
        }
        device = gpu
        queue = commands
        let w = Self.width
        let h = Self.height
        let dem = try Asset.data("elevation.bin")
        let road = try Asset.data("roads.bin")
        guard dem.count == w * h * 2, road.count == w * h * 4 else { throw RadioError("Invalid geographic grid.") }
        let values = dem.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        hills = values
        sites = try JSONDecoder().decode([Station].self, from: Asset.data("Sites.json"))
        counties = try JSONDecoder().decode([Station].self, from: Asset.data("Counties.json"))
        let shader = try gpu.makeLibrary(
            source: String(decoding: Asset.data("Map.metal"), as: UTF8.self), options: nil)
        let compute = try gpu.makeLibrary(
            source: String(decoding: Asset.data("Relief.metal"), as: UTF8.self), options: nil)
        guard let fn = compute.makeFunction(name: "kir_k0") else {
            throw RadioError("Missing Faber relief kernel.")
        }
        let kernel = try gpu.makeComputePipelineState(function: fn)
        let desc = MTLRenderPipelineDescriptor()
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.vertexFunction = shader.makeFunction(name: "terrainVertex")
        desc.fragmentFunction = shader.makeFunction(name: "terrainFragment")
        desc.depthAttachmentPixelFormat = .depth32Float
        pipeline = try gpu.makeRenderPipelineState(descriptor: desc)
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .less
        d.isDepthWriteEnabled = true
        let texture = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: w * 2, height: h * 2, mipmapped: true)
        texture.storageMode = .shared
        texture.usage = .shaderRead
        guard let depth = gpu.makeDepthStencilState(descriptor: d),
            let roads = gpu.makeTexture(descriptor: texture),
            let heights = gpu.makeBuffer(length: w * (h + 2) * 4, options: .storageModeShared),
            let mesh = gpu.makeBuffer(length: w * h * 16, options: .storageModeShared),
            let fault = gpu.makeBuffer(length: 64, options: .storageModeShared),
            let command = commands.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder()
        else {
            throw RadioError("Unable to allocate terrain resources.")
        }
        self.depth = depth
        self.mesh = mesh
        self.roads = roads
        let buffer = heights.contents().bindMemory(to: Float.self, capacity: w * (h + 2))
        for row in 0..<(h + 2) {
            let source = min(h - 1, max(0, row - 1)) * w
            for col in 0..<w { buffer[row * w + col] = Float(values[source + col]) }
        }
        road.withUnsafeBytes { p in
            if let address = p.baseAddress {
                roads.replace(
                    region: MTLRegionMake2D(0, 0, w * 2, h * 2), mipmapLevel: 0, withBytes: address,
                    bytesPerRow: w * 2)
            }
        }
        blit.generateMipmaps(for: roads)
        blit.endEncoding()
        guard let encoder = command.makeComputeCommandEncoder() else { throw RadioError("Metal dispatch failed.") }
        encoder.setComputePipelineState(kernel)
        encoder.setBuffer(fault, offset: 0, index: 3)
        for y in stride(from: 0, to: h, by: 32) {
            encoder.setBuffer(heights, offset: (y + 1) * w * 4, index: 0)
            encoder.setBuffer(heights, offset: y * w * 4, index: 1)
            encoder.setBuffer(mesh, offset: y * w * 16, index: 2)
            encoder.dispatchThreadgroups(
                MTLSize(width: w * 32 / 128, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
        }
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        if fault.contents().load(as: UInt32.self) != 0 {
            throw RadioError("Faber terrain kernel reported a fault.")
        }
    }
    func point(_ lat: Double, _ lon: Double) -> Point3 {
        let x = east_km(longitude: lon)
        let y = north_km(latitude: lat)
        let i = max(0, min(1535, Int((x + 80) * 9.6)))
        let j = max(0, min(1023, Int(512 - y * 9.6)))
        return Point3(Float(x), Float(y), Float(hills[j * 1536 + i]) * 0.004 - 3)
    }
    func draw(_ enc: MTLRenderCommandEncoder, _ camera: MapCamera, _ size: CGSize) {
        var u = MapUniforms(camera, size)
        enc.setRenderPipelineState(pipeline)
        enc.setDepthStencilState(depth)
        enc.setVertexBuffer(mesh, offset: 0, index: 0)
        enc.setVertexBytes(&u, length: MemoryLayout<MapUniforms>.stride, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<MapUniforms>.stride, index: 1)
        enc.setFragmentTexture(roads, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 3072, instanceCount: 1023)
        enc.endEncoding()
    }
}

final class ReliefView: MTKView {
    var scene: Relief?
    var camera = MapCamera() { didSet { if camera != oldValue { needsDisplay = true } } }
    var update: ((MapCamera) -> Void)?
    private var anchor = CGPoint.zero
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {
        anchor = event.locationInWindow
        if event.clickCount == 2 {
            camera.home()
            update?(camera)
        }
    }
    override func rightMouseDown(with event: NSEvent) { anchor = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) { drag(event, pan: event.modifierFlags.contains(.shift)) }
    override func rightMouseDragged(with event: NSEvent) { drag(event, pan: true) }
    private func drag(_ e: NSEvent, pan: Bool) {
        let p = e.locationInWindow
        let dx = Float(p.x - anchor.x)
        let dy = Float(p.y - anchor.y)
        anchor = p
        if pan {
            camera.pan += SIMD2(dx * 2 / Float(bounds.width), dy * 2 / Float(bounds.height))
        } else {
            camera.yaw -= dx * 0.006
            camera.elevation = max(0.25, min(.pi / 2, camera.elevation - dy * 0.006))
        }
        update?(camera)
    }
    override func scrollWheel(with e: NSEvent) {
        camera.magnify(
            exp(max(-0.23, min(0.23, Float(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.004 : 0.07)))))
        update?(camera)
    }
    override func magnify(with e: NSEvent) {
        camera.magnify(Float(1 + e.magnification))
        update?(camera)
    }
    override func draw(_ rect: NSRect) {
        guard bounds.width > 0, bounds.height > 0, let scene, let pass = currentRenderPassDescriptor,
            let dst = currentDrawable,
            let cmd = scene.queue.makeCommandBuffer(), let encoder = cmd.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        scene.draw(encoder, camera, bounds.size)
        cmd.present(dst)
        cmd.commit()
    }
}

struct TerrainView: NSViewRepresentable {
    let scene: Relief
    @Binding var camera: MapCamera
    func makeNSView(context: Context) -> ReliefView {
        let view = ReliefView(frame: .zero, device: scene.device)
        view.scene = scene
        view.clearColor = MTLClearColorMake(0.04, 0.072, 0.10, 1)
        view.depthStencilPixelFormat = .depth32Float
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.update = { camera = $0 }
        return view
    }
    func updateNSView(_ view: ReliefView, context: Context) {
        if view.camera != camera || view.drawableSize.width == 0 {
            view.camera = camera
            view.needsDisplay = true
        }
    }
}
