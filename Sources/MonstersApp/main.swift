import AppKit
import MetalKit
import MonstersCore

/// Metal view forwarding keyboard, mouse, and trackpad events to InputManager.
final class GameView: MTKView {
    weak var inputManager: InputManager?
    var hideCursor = false {
        didSet {
            if hideCursor != oldValue { window?.invalidateCursorRects(for: self) }
        }
    }
    private let blankCursor: NSCursor = {
        let img = NSImage(size: NSSize(width: 1, height: 1))
        return NSCursor(image: img, hotSpot: .zero)
    }()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: hideCursor ? blankCursor : .arrow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited,
                                                               .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        if hideCursor { blankCursor.set() } else { NSCursor.arrow.set() }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event); return }
        inputManager?.keyDown(event.keyCode, characters: event.isARepeat ? nil : event.charactersIgnoringModifiers)
    }

    override func keyUp(with event: NSEvent) { inputManager?.keyUp(event.keyCode) }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) {
        inputManager?.mouseMoved(to: point(event), delta: hypot(event.deltaX, event.deltaY))
    }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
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

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(1440, screen.width * 0.9), h = min(900, screen.height * 0.9)
        let rect = NSRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
                          defer: false)
        window.title = "MONSTERS"
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 960, height: 640)
        window.backgroundColor = .black
        window.delegate = self
        window.acceptsMouseMovedEvents = true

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
        scene.host = self
        audio.start()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidResignActive(_ notification: Notification) {
        scene?.pauseIfPlaying()
        input.clearAll()
    }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Monsters", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Monsters", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Monsters", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Next Display Mode", action: #selector(nextDisplayMode), keyEquivalent: "g")
        let fs = viewMenu.addItem(withTitle: "Toggle Full Screen", action: #selector(toggleFullScreenMenu), keyEquivalent: "f")
        fs.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(withTitle: "Mute Sound", action: #selector(toggleMuteMenu), keyEquivalent: "m")
        viewItem.submenu = viewMenu
        NSApp.mainMenu = main
    }

    @objc func nextDisplayMode() { scene?.cycleDisplayMode() }
    @objc func toggleFullScreenMenu() { toggleFullscreen() }
    @objc func toggleMuteMenu() { scene?.toggleMute() }

    func toggleFullscreen() { window?.toggleFullScreen(nil) }
    func quitApp() { NSApp.terminate(nil) }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in mtkView: MTKView) {
        let now = CACurrentMediaTime()
        let dt = now - lastTime
        lastTime = now
        scene.update(dt: dt, viewPoints: mtkView.bounds.size, pixelHeight: mtkView.drawableSize.height)
        view.hideCursor = scene.engine.phase == .playing && !scene.engine.isPaused
        scene.buildFrame(frame)
        guard let drawable = mtkView.currentDrawable, let cb = renderer.queue.makeCommandBuffer() else { return }
        renderer.render(frame, to: drawable.texture, commandBuffer: cb)
        cb.present(drawable)
        cb.commit()
    }
}

// MARK: - Entry Point

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
    IconRenderer.write(to: args[i + 1])
    exit(0)
}
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    Snapshot.run(outputDirectory: args[i + 1])
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
