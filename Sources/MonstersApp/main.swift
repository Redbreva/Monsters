import AppKit
import BBCAppShell
import BBCFrame
import MetalKit
import MonstersCore

/// The Metal view: forwards keyboard, mouse and trackpad events to the input manager.
final class GameView: MTKView {
    weak var inputManager: InputManager?
    /// The scene, for the function-key strip under the picture.
    weak var scene: GameScene?
    /// Where the picture and the strip are in the view (set each frame).
    var layout = FrameLayout.fit(CGSize(width: 1024, height: 832))

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        // The pointer stays the ordinary arrow everywhere; the mouse only plays when chosen with F8.
        addCursorRect(bounds, cursor: .arrow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited,
                                                               .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    override func mouseExited(with event: NSEvent) { scene?.stripHover = nil }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event); return }
        if event.isARepeat { return }   // a key still held is not a new press
        inputManager?.keyDown(event.keyCode, characters: event.charactersIgnoringModifiers)
    }

    override func keyUp(with event: NSEvent) { inputManager?.keyUp(event.keyCode) }

    private func viewPoint(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    /// A point in the game picture's own points (the scene works in the picture, not the window).
    private func point(_ e: NSEvent) -> CGPoint {
        let p = viewPoint(e)
        return CGPoint(x: p.x - layout.picture.minX, y: p.y - layout.picture.minY)
    }

    override func mouseMoved(with event: NSEvent) {
        let p = viewPoint(event)
        scene?.stripHover = KeyStrip.hit(layout.strip, p)
        if layout.strip.contains(p) { return }
        inputManager?.mouseMoved(to: point(event), delta: hypot(event.deltaX, event.deltaY))
    }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if layout.strip.contains(viewPoint(event)) {
            if let f = KeyStrip.fKeyNumber(at: viewPoint(event), in: layout.strip) { scene?.pressKey(f) }
            return
        }
        // Ctrl-click acts as a right click, as elsewhere on the Mac.
        let which = event.modifierFlags.contains(.control) ? 1 : 0
        inputManager?.mouseMoved(to: point(event), delta: 10)
        inputManager?.mouseButton(which, down: true)
    }
    override func mouseUp(with event: NSEvent) {
        inputManager?.mouseButton(0, down: false)
        inputManager?.mouseButton(1, down: false)
    }
    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if layout.strip.contains(viewPoint(event)) { return }
        inputManager?.mouseMoved(to: point(event), delta: 10)
        inputManager?.mouseButton(1, down: true)
    }
    override func rightMouseUp(with event: NSEvent) { inputManager?.mouseButton(1, down: false) }
}

final class AppDelegate: NSObject, NSApplicationDelegate, MTKViewDelegate, GameSceneHost, NSWindowDelegate {
    var window: NSWindow!
    var view: GameView!
    var renderer: Renderer!
    var scene: GameScene!
    let input = InputManager()
    let audio = AudioEngine()
    let frame = FrameData()
    var lastTime = CACurrentMediaTime()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let device = MTLCreateSystemDefaultDevice(), let r = Renderer(device: device) else {
            let alert = NSAlert()
            alert.messageText = "Monsters requires a Metal graphics device."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        renderer = r
        buildMenu()

        window = BBCAppShell.makeWindow(BBCWindowConfig(title: "Monsters"), delegate: self)
        let rect = window.contentRect(forFrameRect: window.frame)

        view = GameView(frame: NSRect(origin: .zero, size: rect.size), device: device)
        view.colorPixelFormat = r.outputFormat
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 120
        view.delegate = self
        view.inputManager = input
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)

        scene = GameScene(renderer: r, audio: audio, input: input)
        scene?.restoreDisplayMode()
        scene.host = self
        view.scene = scene
        audio.start()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidResignActive(_ notification: Notification) {
        scene?.pauseIfPlaying()
        input.clearAll()
    }

    private func buildMenu() {
        BBCAppShell.installStandardMenu(BBCMenuConfig(
            appName: "Monsters",
            onPauseResume: { [weak self] in self?.scene?.pressKey(2) },
            onEndGame: { [weak self] in self?.scene?.pressKey(11) },
            onToggleDisplayMode: { [weak self] in self?.scene?.cycleDisplayMode() },
            extraViewItems: [
                BBCMenuItemSpec(title: "Mute Sound", keyEquivalent: "m") { [weak self] in
                    self?.scene?.toggleMute()
                }
            ],
            onToggleFullScreen: { [weak self] in self?.toggleFullscreen() }
        ))
    }

    func toggleFullscreen() { window?.toggleFullScreen(nil) }
    func quitApp() { NSApp.terminate(nil) }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = now - lastTime
        lastTime = now
        let size = view.bounds.size
        let layout = FrameLayout.fit(size)
        if layout.picture != self.view.layout.picture {
            self.view.layout = layout
            window.invalidateCursorRects(for: self.view)
        }
        let pxPerPoint = view.drawableSize.height / max(1, size.height)
        scene.stripRect = layout.strip
        scene.hostViewSize = size
        scene.update(dt: dt, viewPoints: layout.picture.size, pixelHeight: layout.picture.height * pxPerPoint)
        scene.buildFrame(frame)
        frame.picturePx = layout.picturePixels(viewSize: size, targetWidth: Int(view.drawableSize.width),
                                               targetHeight: Int(view.drawableSize.height))
        guard let drawable = view.currentDrawable, let cb = renderer.queue.makeCommandBuffer() else { return }
        renderer.render(frame, to: drawable.texture, commandBuffer: cb)
        cb.present(drawable)
        cb.commit()
    }
}

// MARK: - Entry

if BBCAppShell.handleStandardCLI(
    onIcon: { IconRenderer.write(to: $0.path) },
    onSnapshot: { Snapshot.run(outputDirectory: $0.path) }
) {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
