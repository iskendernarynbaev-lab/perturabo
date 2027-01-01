import MetalKit
import SwiftUI

/// Мозг для любого экрана. Без Metal показывает статичную картинку.
struct BrainView: View {
    let state: BrainState
    var placement = BrainPlacement()
    /// Мозг полностью закрыт другим экраном: рисовать незачем.
    var isCovered = false
    private let renderer = BrainRenderer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let renderer {
                BrainMetalView(state: state, renderer: renderer, placement: placement, isCovered: isCovered)
            } else {
                Image(systemName: "brain")
                    .resizable().scaledToFit().padding(80)
                    .foregroundStyle(Color(state.accent.brainAccent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.background))
            }
        }
        .onChange(of: reduceMotion, initial: true) { state.reduceMotion = reduceMotion }
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if state.needsAnswer { return L("Агент ждёт ответа") }
        if state.runningAgents == 0 { return L("Агенты не работают") }
        return L("Работает агентов: \(state.runningAgents)")
    }
}

private struct BrainMetalView: NSViewRepresentable {
    let state: BrainState
    let renderer: BrainRenderer
    let placement: BrainPlacement
    let isCovered: Bool

    func makeNSView(context: Context) -> BrainMTKView { BrainMTKView(state: state, renderer: renderer) }
    func updateNSView(_ view: BrainMTKView, context: Context) {
        view.placement = placement
        view.isCovered = isCovered
    }
}

final class BrainMTKView: MTKView, MTKViewDelegate {
    var placement = BrainPlacement()
    var isCovered = false { didSet { if isCovered != oldValue { updatePause() } } }
    private let state: BrainState
    private let renderer: BrainRenderer
    private var lastFrame: CFTimeInterval = 0
    private var fpsStart: CFTimeInterval = 0
    private var fpsFrames = 0
    private var occlusionObserver: NSObjectProtocol?

    init(state: BrainState, renderer: BrainRenderer) {
        self.state = state
        self.renderer = renderer
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = BrainRenderer.colorFormat
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        framebufferOnly = true
        autoResizeDrawable = false
        preferredFramesPerSecond = 30
        delegate = self
        // Пока мозга не было на экране, события могли накопиться: показывать их уже поздно.
        _ = state.takeEvents()
    }

    required init(coder: NSCoder) { fatalError("не используется") }

    deinit { if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) } }

    // Окно скрыто, свёрнуто или перекрыто: рисование полностью остановлено.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        guard let window else { isPaused = true; return }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in self?.updatePause() }
        updatePause()
    }

    private func updatePause() {
        let visible = !isCovered && window?.occlusionState.contains(.visible) == true
        if isPaused == visible {
            isPaused = !visible
            lastFrame = 0
            fpsStart = 0
            if !visible { state.measuredFPS = 0 }
        }
    }

    private var isEconomy: Bool {
        switch state.quality {
        case .auto: ProcessInfo.processInfo.isLowPowerModeEnabled
        case .high: false
        case .economy: true
        }
    }

    /// Позицию спрашиваем раз в кадр: слежение не мешает кнопкам поверх мозга.
    private func cursorNDC() -> SIMD2<Float>? {
        #if DEBUG
        // Для проверки: -fakeCursor circle водит курсор по кругу, -fakeCursor 0.9,-0.9 держит на месте.
        if let fake = UserDefaults.standard.string(forKey: "fakeCursor") {
            let now = Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1000))
            if fake == "circle" { return SIMD2(cos(now * 2), sin(now * 2)) * 0.9 }
            let p = fake.split(separator: ",").compactMap { Float($0) }
            if p.count == 2 { return SIMD2(p[0], p[1]) }
        }
        #endif
        guard NSApp.isActive, let window, bounds.width > 0, bounds.height > 0 else { return nil }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return bounds.contains(p) ? ndc(p) : nil
    }

    private func ndc(_ p: NSPoint) -> SIMD2<Float> {
        let y = isFlipped ? 1 - p.y / bounds.height : p.y / bounds.height
        return SIMD2(Float(p.x / bounds.width * 2 - 1), Float(y * 2 - 1))
    }

    override func mouseDown(with event: NSEvent) {
        renderer.click(at: ndc(convert(event.locationInWindow, from: nil)))
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let scale = isEconomy ? 1 : (window?.backingScaleFactor ?? 2)
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard size.width >= 1, size.height >= 1 else { return }
        if drawableSize != size { drawableSize = size }

        let now = CACurrentMediaTime()
        let dt = lastFrame == 0 ? 1.0 / 60 : now - lastFrame
        lastFrame = now
        renderer.update(state: state, cursorNDC: cursorNDC(), dt: Float(dt), size: SIMD2(Int(size.width), Int(size.height)),
                        placement: placement)

        guard let drawable = currentDrawable, let commands = renderer.encode(into: drawable.texture) else { return }
        commands.present(drawable)
        commands.commit()

        let fps = renderer.isBusy && !isEconomy && !state.reduceMotion ? 60 : 30
        if preferredFramesPerSecond != fps { preferredFramesPerSecond = fps }
        measure(now)
    }

    private func measure(_ now: CFTimeInterval) {
        if fpsStart == 0 { fpsStart = now; fpsFrames = 0; return }
        fpsFrames += 1
        guard now - fpsStart >= 1 else { return }
        let value = Int((Double(fpsFrames) / (now - fpsStart)).rounded())
        if state.measuredFPS != value { state.measuredFPS = value }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "measure") { FileHandle.standardError.write(Data("fps \(value)\n".utf8)) }
        #endif
        fpsStart = now
        fpsFrames = 0
    }
}
