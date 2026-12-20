import Metal
import RadioDSP

/// One command buffer covers a whole analysis window. The CPU reference
/// uses the same inputs and also runs when the Metal kernel isn't available.
final class SpectralMetal {
    static let shared = try? SpectralMetal()
    static let tile = 16384
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    init() throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else {
            throw RadioError("Metal unavailable.")
        }
        device = gpu
        self.queue = queue
        let library = try gpu.makeLibrary(
            source: String(decoding: Asset.data("Spectrum.metal"), as: UTF8.self), options: nil)
        guard let function = library.makeFunction(name: "kir_k0") else {
            throw RadioError("Missing spectrum kernel.")
        }
        pipeline = try gpu.makeComputePipelineState(function: function)
    }
    func gains(_ power: [Double], _ noise: [Double], _ subtraction: Double, _ wiener: Double) throws -> (
        [Double], Double
    ) {
        let n = power.count
        guard n > 0, noise.count == n else { throw RadioError("Invalid spectral buffers.") }
        let padded = ((n + Self.tile - 1) / Self.tile) * Self.tile
        let bytes = padded * 4
        guard let a = device.makeBuffer(length: bytes, options: .storageModeShared),
            let b = device.makeBuffer(length: bytes, options: .storageModeShared),
            let out = device.makeBuffer(length: bytes, options: .storageModeShared),
            let command = queue.makeCommandBuffer(),
            let enc = command.makeComputeCommandEncoder()
        else { throw RadioError("Metal audio buffers unavailable.") }
        let pa = a.contents().bindMemory(to: Float.self, capacity: padded)
        let pb = b.contents().bindMemory(to: Float.self, capacity: padded)
        for i in 0..<n {
            pa[i] = Float(power[i])
            pb[i] = Float(noise[i])
        }
        var settings = SIMD2<Float>(Float(subtraction), Float(wiener))
        enc.setComputePipelineState(pipeline)
        enc.setBytes(&settings, length: 8, index: 2)
        for offset in stride(from: 0, to: bytes, by: Self.tile * 4) {
            enc.setBuffer(a, offset: offset, index: 0)
            enc.setBuffer(b, offset: offset, index: 1)
            enc.setBuffer(out, offset: offset, index: 3)
            enc.dispatchThreadgroups(
                MTLSize(width: Self.tile / 128, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
        }
        enc.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        let dst = out.contents().assumingMemoryBound(to: Float.self)
        return ((0..<n).map { Double(dst[$0]) }, max(0, command.gpuEndTime - command.gpuStartTime))
    }
}
