import Foundation
import Metal
import simd

/// Готовая геометрия из brain.bin. Строится заранее в Tools/BrainGenerator, здесь только читается.
struct BrainGeometry {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let segments: MTLBuffer
    let nodes: MTLBuffer
    let indexCount: Int
    let segmentCount: Int
    let nodeCount: Int
    /// xyz центр чипа, w половина стороны.
    let chip: SIMD4<Float>
    /// Положения узлов нужны на процессоре, чтобы найти ближайший к клику.
    let nodePositions: [SIMD3<Float>]

    init?(device: MTLDevice, url: URL) {
        guard let data = try? Data(contentsOf: url), data.count > 36 else { return nil }
        func u32(_ i: Int) -> Int { Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) }) }
        func f32(_ offset: Int) -> Float { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Float.self) } }
        guard u32(0) == 0x314E5242 else { return nil }

        let sizes = [u32(1) * 32, u32(2) * 4, u32(3) * 48, u32(4) * 32]
        guard data.count == 36 + sizes.reduce(0, +) else { return nil }
        var offset = 36
        var buffers: [MTLBuffer] = []
        for size in sizes {
            let buffer = data.withUnsafeBytes {
                device.makeBuffer(bytes: $0.baseAddress! + offset, length: size, options: .storageModeShared)
            }
            guard let buffer else { return nil }
            buffers.append(buffer)
            offset += size
        }
        (vertices, indices, segments, nodes) = (buffers[0], buffers[1], buffers[2], buffers[3])
        (indexCount, segmentCount, nodeCount) = (u32(2), u32(3), u32(4))
        chip = SIMD4(f32(20), f32(24), f32(28), f32(32))
        let start = 36 + sizes[0] + sizes[1] + sizes[2]
        nodePositions = (0..<nodeCount).map { SIMD3(f32(start + $0 * 32), f32(start + $0 * 32 + 4), f32(start + $0 * 32 + 8)) }
    }
}
