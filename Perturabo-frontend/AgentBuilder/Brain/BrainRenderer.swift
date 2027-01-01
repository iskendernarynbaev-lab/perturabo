import AppKit
import MetalKit
import simd

/// Где в пределах вида стоит мозг. Сам вид может занимать всё окно, чтобы свечение не обрезалось.
struct BrainPlacement: Equatable {
    /// Доли ширины и высоты вида, начало сверху слева.
    var center = CGPoint(x: 0.5, y: 0.5)
    /// Высота области мозга в долях высоты вида.
    var scale: CGFloat = 1
}

/// Рисует мозг: поверхность, дорожки, узлы, чип, частицы и свечение.
final class BrainRenderer {
    struct Uniforms {
        var viewProj = matrix_identity_float4x4
        var model = matrix_identity_float4x4
        var accent = SIMD4<Float>.zero
        var cursor = SIMD4<Float>.zero
        var state = SIMD4<Float>.zero
        var chip = SIMD4<Float>.zero
        var viewport = SIMD4<Float>.zero
        var waves = (SIMD4<Float>(0, 0, 0, -1), SIMD4<Float>(0, 0, 0, -1), SIMD4<Float>(0, 0, 0, -1), SIMD4<Float>(0, 0, 0, -1))
        var eye = SIMD4<Float>.zero
        /// xy центр мозга в NDC, z масштаб.
        var place = SIMD4<Float>(0, 0, 1, 0)
    }

    /// Стартовые числа из ТЗ. Подбираются на прототипе.
    enum Tuning {
        static let maxYaw: Float = 12 * .pi / 180
        static let maxPitch: Float = 8 * .pi / 180
        static let baseYaw: Float = -0.10
        static let basePitch: Float = 0.10
        /// Жёсткость пружины: возврат занимает около 0.8 с.
        static let spring: Float = 7
        static let waveDuration: Float = 1.5
        static let errorDuration: Float = 1.3
        static let particles = 70
    }

    static let colorFormat = MTLPixelFormat.bgra8Unorm_srgb
    private static let sceneFormat = MTLPixelFormat.rgba16Float
    private static let samples = 4

    /// Шейдеры и геометрия загружаются один раз. Мозг виден только на одном экране сразу.
    static let shared = BrainRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let geometry: BrainGeometry
    private let surface, lines, nodes, particles, chip, down, up, composite: MTLRenderPipelineState
    private let depthWrite, depthRead, depthOff: MTLDepthStencilState

    private var msaa, depth, scene: MTLTexture?
    private var bloom: [MTLTexture] = []
    private var size = SIMD2<Int>.zero

    // Анимация
    private var time: Float = 100
    private var angle = SIMD2<Float>.zero, velocity = SIMD2<Float>.zero
    private var cursor = SIMD2<Float>.zero, cursorStrength: Float = 0
    private var density: Float = 0.08, answer: Float = 0, answerPhase: Float = 0, activity: Float = 0
    private var errorAge: Float = -1
    private var waves: [(origin: SIMD3<Float>, age: Float)] = []
    private var uniforms = Uniforms()

    /// Есть ли движение, ради которого стоит рисовать 60 кадров.
    private(set) var isBusy = false

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let geometryURL = Bundle.main.url(forResource: "brain", withExtension: "bin"),
              let geometry = BrainGeometry(device: device, url: geometryURL),
              let shaderURL = Bundle.main.url(forResource: "BrainShaders", withExtension: "msl"),
              let source = try? String(contentsOf: shaderURL, encoding: .utf8) else { return nil }
        self.device = device
        self.queue = queue
        self.geometry = geometry
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            func pipeline(_ vertex: String, _ fragment: String, scene: Bool, blend: MTLBlendOperation? = nil,
                          format: MTLPixelFormat = BrainRenderer.sceneFormat) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: vertex)
                d.fragmentFunction = library.makeFunction(name: fragment)
                d.colorAttachments[0].pixelFormat = format
                if scene {
                    d.rasterSampleCount = BrainRenderer.samples
                    d.depthAttachmentPixelFormat = .depth32Float
                }
                if let blend, let a = d.colorAttachments[0] {
                    a.isBlendingEnabled = true
                    a.rgbBlendOperation = blend
                    a.alphaBlendOperation = .max
                    a.sourceRGBBlendFactor = .one
                    a.destinationRGBBlendFactor = .one
                }
                return try device.makeRenderPipelineState(descriptor: d)
            }
            surface = try pipeline("surfaceVertex", "surfaceFragment", scene: true)
            // max, а не сложение: стыки отрезков не становятся яркими точками.
            lines = try pipeline("lineVertex", "lineFragment", scene: true, blend: .max)
            nodes = try pipeline("nodeVertex", "nodeFragment", scene: true, blend: .max)
            particles = try pipeline("particleVertex", "nodeFragment", scene: true, blend: .add)
            chip = try pipeline("chipVertex", "chipFragment", scene: true)
            down = try pipeline("fullscreenVertex", "downFragment", scene: false)
            up = try pipeline("fullscreenVertex", "upFragment", scene: false, blend: .add)
            composite = try pipeline("fullscreenVertex", "compositeFragment", scene: false, format: BrainRenderer.colorFormat)
        } catch {
            NSLog("Мозг: не удалось собрать шейдеры: \(error)")
            return nil
        }
        func depthState(_ compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)
        }
        guard let w = depthState(.less, write: true), let r = depthState(.lessEqual, write: false),
              let o = depthState(.always, write: false) else { return nil }
        (depthWrite, depthRead, depthOff) = (w, r, o)
    }

    // MARK: - События

    private func addWave(_ origin: SIMD3<Float>) {
        if waves.count == 4 { waves.removeFirst() }
        waves.append((origin, 0))
    }

    /// Клик: волна от ближайшего к точке узла. Мимо мозга ничего не происходит.
    func click(at ndc: SIMD2<Float>) {
        let m = uniforms.viewProj * uniforms.model, aspect = uniforms.cursor.w
        var best: (Float, SIMD3<Float>)?
        for p in geometry.nodePositions {
            let c = m * SIMD4(p, 1)
            let d = length((SIMD2(c.x, c.y) / c.w - ndc) * SIMD2(aspect, 1))
            if d < best?.0 ?? 0.14 { best = (d, p) }
        }
        if let best { addWave(best.1) }
    }

    // MARK: - Анимация

    /// `cursorNDC` равен nil, если курсор вне окна.
    func update(state: BrainState, cursorNDC: SIMD2<Float>?, dt rawDT: Float, size: SIMD2<Int>, placement: BrainPlacement = .init()) {
        let dt = min(rawDT, 0.1)
        let motion = !state.reduceMotion
        if motion { time += dt }

        for event in state.takeEvents() {
            switch event {
            case .runCompleted: addWave(SIMD3(geometry.chip.x, geometry.chip.y, geometry.chip.z))
            case .runFailed: errorAge = 0
            }
        }
        waves = waves.map { ($0.origin, $0.age + dt) }.filter { $0.age < Tuning.waveDuration }
        if errorAge >= 0 { errorAge += dt; if errorAge > Tuning.errorDuration { errorAge = -1 } }

        let active = state.followsCursor ? cursorNDC : nil
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        if let c = active {
            if cursorStrength < 0.02 { cursor = c }
            cursor += (c - cursor) * (1 - exp(-16 * dt))
        }
        ease(&cursorStrength, active == nil ? 0 : 1, active == nil ? 3.5 : 8)

        // Критически затухающая пружина: инерция без колебаний.
        let center = SIMD2(Float(placement.center.x) * 2 - 1, 1 - Float(placement.center.y) * 2)
        let zoom = Float(placement.scale)
        var target = SIMD2<Float>.zero
        if motion, let c = active {
            let d = simd_clamp(c - center, SIMD2(repeating: -1), SIMD2(repeating: 1))
            target = SIMD2(d.x * Tuning.maxYaw, -d.y * Tuning.maxPitch)
        }
        let steps = 4, h = dt / Float(steps), k = Tuning.spring
        for _ in 0..<steps {
            velocity += ((target - angle) * k * k - velocity * 2 * k) * h
            angle += velocity * h
        }

        // Карточки вокруг мозга сдвигаются той же инерцией.
        let tilt = CGSize(width: Double(angle.x / Tuning.maxYaw), height: Double(angle.y / Tuning.maxPitch))
        if abs(tilt.width - state.tilt.width) + abs(tilt.height - state.tilt.height) > 0.01 { state.tilt = tilt }

        let n = Float(state.runningAgents)
        let load = 1 - exp(-n / 5)
        ease(&density, n == 0 ? 0.07 : 0.20 + 0.65 * load, 2.5)
        ease(&activity, load, 2.5)
        ease(&answer, state.needsAnswer ? 1 : 0, 4)
        answerPhase = state.needsAnswer || answer > 0.01 ? answerPhase + dt : 0
        let beat = 0.5 - 0.5 * cos(answerPhase * 2 * .pi / 1.6)

        let breath = motion ? 0.5 + 0.5 * sin(time * 2 * .pi / 5.5) : 0.5
        var brightness = 0.84 + 0.16 * breath * (1 - 0.6 * activity) + 0.14 * activity
        if !motion { brightness += 0.12 * activity }

        var errorLevel: Float = 0
        if errorAge >= 0 {
            let t = errorAge / Tuning.errorDuration
            let flicker: Float = motion && t < 0.3 ? 0.75 + 0.25 * sin(errorAge * 60) : 1
            errorLevel = smoothstep(0, 0.1, t) * (1 - smoothstep(0.45, 1, t)) * flicker
        }

        isBusy = n > 0 || state.needsAnswer || !waves.isEmpty || errorAge >= 0
            || length(velocity) > 0.002 || (active.map { length($0 - cursor) > 0.002 } ?? (cursorStrength > 0.02))

        // Матрицы
        let aspect = Float(size.x) / Float(max(size.y, 1))
        let fov: Float = 28 * .pi / 180
        // На узком окне отодвигаем камеру, чтобы мозг помещался по ширине.
        let distance: Float = 4.35 * max(1, 1.28 * zoom / aspect)
        let eye = SIMD3<Float>(0, 0, distance)
        let f = 1 / tan(fov / 2), near: Float = 1, far: Float = distance + 6
        let projection = float4x4(columns: (
            SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0),
            SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0)))
        var view = matrix_identity_float4x4
        view.columns.3 = SIMD4(-eye, 1)

        let yaw = Tuning.baseYaw + angle.x, pitch = Tuning.basePitch + angle.y
        let ry = float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
        let rx = float4x4(simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0)))
        var origin = matrix_identity_float4x4
        origin.columns.3 = SIMD4(0.0, 0.11, 0, 1)
        let scale = 1 + (motion ? 0.006 * breath : 0)
        let s = float4x4(diagonal: SIMD4(scale, scale, scale, 1))

        let accent = state.accent.brainAccent.linear
        // Сдвиг и масштаб уже на экране: перспектива мозга не зависит от его места в окне.
        var place = float4x4(diagonal: SIMD4(zoom, zoom, 1, 1))
        place.columns.3 = SIMD4(center.x, center.y, 0, 1)
        uniforms.viewProj = place * projection * view
        uniforms.model = rx * ry * s * origin
        uniforms.accent = SIMD4(accent, time)
        uniforms.cursor = SIMD4(cursor.x, cursor.y, cursorStrength, aspect)
        uniforms.state = SIMD4(density, answer * (motion ? beat : 0.4 + 0.3 * beat), errorLevel, brightness)
        uniforms.chip = geometry.chip
        uniforms.viewport = SIMD4(Float(size.x), Float(size.y), Float(size.y) * 0.5 * f * zoom, motion ? 1 : 0)
        uniforms.eye = SIMD4(eye, 1)
        uniforms.place = SIMD4(center.x, center.y, zoom, 0)
        func wave(_ i: Int) -> SIMD4<Float> { i < waves.count ? SIMD4(waves[i].origin, waves[i].age) : SIMD4(0, 0, 0, -1) }
        uniforms.waves = (wave(0), wave(1), wave(2), wave(3))
    }

    private func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: - Отрисовка

    private func resize(_ new: SIMD2<Int>) -> Bool {
        if new == size, scene != nil { return true }
        func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat, ms: Bool = false) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(w, 1), height: max(h, 1), mipmapped: false)
            d.usage = ms ? .renderTarget : [.renderTarget, .shaderRead]
            d.storageMode = ms ? .memoryless : .private
            if ms { d.textureType = .type2DMultisample; d.sampleCount = Self.samples }
            return device.makeTexture(descriptor: d)
        }
        msaa = texture(new.x, new.y, Self.sceneFormat, ms: true)
        depth = texture(new.x, new.y, .depth32Float, ms: true)
        scene = texture(new.x, new.y, Self.sceneFormat)
        bloom = (1...6).compactMap { texture(new.x >> $0, new.y >> $0, Self.sceneFormat) }
        size = new
        return msaa != nil && depth != nil && scene != nil && bloom.count == 6
    }

    func encode(into target: MTLTexture) -> MTLCommandBuffer? {
        guard resize(SIMD2(target.width, target.height)), let commands = queue.makeCommandBuffer() else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = msaa
        pass.colorAttachments[0].resolveTexture = scene
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let length = MemoryLayout<Uniforms>.stride
        e.setVertexBytes(&uniforms, length: length, index: 1)
        e.setFragmentBytes(&uniforms, length: length, index: 1)

        e.setRenderPipelineState(surface)
        e.setDepthStencilState(depthWrite)
        e.setVertexBuffer(geometry.vertices, offset: 0, index: 0)
        e.setFrontFacing(.counterClockwise)
        e.setCullMode(.back)
        e.drawIndexedPrimitives(type: .triangle, indexCount: geometry.indexCount, indexType: .uint32,
                                indexBuffer: geometry.indices, indexBufferOffset: 0)

        e.setCullMode(.none)
        e.setRenderPipelineState(chip)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 7)

        e.setRenderPipelineState(lines)
        e.setVertexBuffer(geometry.segments, offset: 0, index: 0)
        // Дорожки дальней стороны слабо просвечивают сквозь мозг.
        var back: Float = 1
        e.setVertexBytes(&back, length: 4, index: 2)
        e.setDepthStencilState(depthOff)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: geometry.segmentCount)
        back = 0
        e.setVertexBytes(&back, length: 4, index: 2)
        e.setDepthStencilState(depthRead)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: geometry.segmentCount)

        e.setRenderPipelineState(nodes)
        e.setVertexBuffer(geometry.nodes, offset: 0, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: geometry.nodeCount)

        e.setRenderPipelineState(particles)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Tuning.particles)
        e.endEncoding()

        func fullscreen(_ pipeline: MTLRenderPipelineState, to texture: MTLTexture, load: MTLLoadAction,
                        _ sources: [MTLTexture?], _ setup: (MTLRenderCommandEncoder) -> Void = { _ in }) {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = texture
            p.colorAttachments[0].loadAction = load
            p.colorAttachments[0].storeAction = .store
            guard let e = commands.makeRenderCommandEncoder(descriptor: p) else { return }
            e.setRenderPipelineState(pipeline)
            for (i, s) in sources.enumerated() { e.setFragmentTexture(s, index: i) }
            setup(e)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        for i in bloom.indices { fullscreen(down, to: bloom[i], load: .dontCare, [i == 0 ? scene : bloom[i - 1]]) }
        for i in bloom.indices.dropLast().reversed() { fullscreen(up, to: bloom[i], load: .load, [bloom[i + 1]]) }
        let background = RGBColor.background.linear
        var params = (SIMD4<Float>(background, 1), SIMD4<Float>(0.042, 0, 0, 0))
        fullscreen(composite, to: target, load: .dontCare, [scene, bloom[0]]) { e in
            e.setFragmentBytes(&params, length: MemoryLayout.size(ofValue: params), index: 0)
            e.setFragmentBytes(&self.uniforms, length: length, index: 1)
        }
        return commands
    }
}
