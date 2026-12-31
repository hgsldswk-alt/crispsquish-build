import MetalKit
import SwiftUI

struct SquishView: UIViewRepresentable {
    let scene: SquishScene

    func makeUIView(context: Context) -> SquishMetalView { SquishMetalView(scene: scene) }
    func updateUIView(_ view: SquishMetalView, context: Context) {}
}

final class SquishMetalView: MTKView {
    private let scene: SquishScene
    private var renderer: SquishRenderer?

    init(scene: SquishScene) {
        self.scene = scene
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        sampleCount = SquishRenderer.samples
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isOpaque = false
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        preferredFramesPerSecond = 60
        renderer = SquishRenderer(scene: scene, device: device)
        delegate = renderer
        scene.takePicture = { [weak self] scale in self?.renderer?.snapshot(scale: scale) }
        accessibilityIdentifier = "canvas"
#if DEBUG
        if Self.pilot { isAccessibilityElement = true }
#endif
        scene.startSound()
    }

#if DEBUG
    static let pilot = CommandLine.arguments.contains("-UITesting") && CommandLine.arguments.contains("-pilot-frame")

    override var accessibilityValue: String? {
        get { Self.pilot ? renderer?.readPilotFrame() : super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }

#endif
    required init(coder: NSCoder) { fatalError("no storyboards") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scene.resize(bounds.size, insets: safeAreaInsets)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        scene.resize(bounds.size, insets: safeAreaInsets)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !scene.filming else { return }
        for touch in touches { scene.touchBegan(ObjectIdentifier(touch), at: touch.location(in: self)) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { scene.touchMoved(ObjectIdentifier(touch), to: touch.location(in: self)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { scene.touchEnded(ObjectIdentifier(touch)) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { scene.touchEnded(ObjectIdentifier(touch), cancelled: true) }
    }
}
