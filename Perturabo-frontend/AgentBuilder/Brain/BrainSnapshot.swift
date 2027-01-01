#if DEBUG
import AppKit
import MetalKit

/// Кадр мозга в PNG без окна, чтобы сравнивать вид при подборе чисел:
/// AgentBuilder --snapshot out.png [--agents 3] [--answer 1] [--event done|error] [--after 0.5] [--cursor 0.4,0.2] [--color FF8800] [--size 1900x1600] [--bench 300]
enum BrainSnapshot {
    static func runIfRequested() {
        let args = CommandLine.arguments
        func value(_ name: String) -> String? {
            args.firstIndex(of: "--" + name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        guard let path = value("snapshot") else { return }
        guard let renderer = BrainRenderer() else { print("Нет Metal или не собрались шейдеры"); exit(1) }
        let state = BrainState()
        state.runningAgents = value("agents").flatMap(Int.init) ?? 0
        state.needsAnswer = value("answer") != nil
        state.reduceMotion = value("still") != nil
        if let hex = value("color"), let c = RGBColor(hex: hex) { state.accent = c }
        let cursor = value("cursor").map { s in s.split(separator: ",").compactMap { Float($0) } }.map { SIMD2($0[0], $0[1]) }
        let wh = (value("size") ?? "1900x1600").split(separator: "x").compactMap { Int($0) }
        let size = SIMD2(wh[0], wh[1])

        func run(_ seconds: Float) {
            for _ in 0..<Int(seconds * 60) { renderer.update(state: state, cursorNDC: cursor, dt: 1 / 60, size: size) }
        }
        run(4)
        switch value("event") {
        case "done": state.send(.runCompleted)
        case "error": state.send(.runFailed)
        case "click": if let cursor { renderer.click(at: cursor) }
        default: break
        }
        run(value("after").flatMap(Float.init) ?? 0.5)

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: BrainRenderer.colorFormat, width: size.x, height: size.y, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let texture = renderer.device.makeTexture(descriptor: d), let commands = renderer.encode(into: texture) else { exit(1) }
        commands.commit()
        commands.waitUntilCompleted()
        // Кадры подряд: GPU выходит на рабочую частоту, и числа можно сравнивать между собой.
        if let frames = value("bench").flatMap(Int.init), frames > 20 {
            var times: [Double] = []
            for _ in 0..<frames {
                renderer.update(state: state, cursorNDC: cursor, dt: 1 / 60, size: size)
                guard let c = renderer.encode(into: texture) else { exit(1) }
                c.commit()
                c.waitUntilCompleted()
                times.append((c.gpuEndTime - c.gpuStartTime) * 1000)
            }
            times = times.dropFirst(10).sorted()
            print(String(format: "GPU на кадр, медиана: %.2f мс", times[times.count / 2]))
        }

        var bytes = [UInt8](repeating: 0, count: size.x * size.y * 4)
        texture.getBytes(&bytes, bytesPerRow: size.x * 4, from: MTLRegionMake2D(0, 0, size.x, size.y), mipmapLevel: 0)
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: &bytes, width: size.x, height: size.y, bitsPerComponent: 8, bytesPerRow: size.x * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info),
              let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { print(error); exit(1) }
        exit(0)
    }
}
#endif
