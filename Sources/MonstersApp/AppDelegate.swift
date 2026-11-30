import AppKit
import MonstersCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var window: NSWindow!
    private var gameVC: GameViewController!

    private var modeMenuItems: [DisplayMode: NSMenuItem] = [:]
    private var muteMenuItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let vc = GameViewController()
        self.gameVC = vc

        let initialRect = NSRect(x: 0, y: 0, width: 840, height: 900)
        let win = NSWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Monsters"
        win.minSize = NSSize(width: 540, height: 600)
        win.backgroundColor = NSColor(calibratedRed: 0.010, green: 0.014, blue: 0.024, alpha: 1.0)
        win.appearance = NSAppearance(named: .darkAqua)
        win.collectionBehavior = [.fullScreenPrimary]
        win.contentViewController = vc
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.window = win

        buildMenuBar()
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        gameVC?.cleanupBeforeTerminate()
    }

    public func windowDidResignKey(_ notification: Notification) {
        gameVC?.handleWindowResignKey()
    }

    // MARK: - Menu Bar

    private func buildMenuBar() {
        let mainMenu = NSMenu()
        NSApp.mainMenu = mainMenu

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        appMenu.addItem(withTitle: "About Monsters", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Monsters", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let gameMenuItem = NSMenuItem()
        mainMenu.addItem(gameMenuItem)
        let gameMenu = NSMenu(title: "Game")
        gameMenu.delegate = self
        gameMenuItem.submenu = gameMenu

        gameMenu.addItem(withTitle: "New Game", action: #selector(newGameAction), keyEquivalent: "n")
        let pauseItem = NSMenuItem(title: "Pause / Resume", action: #selector(togglePauseAction), keyEquivalent: "p")
        pauseItem.keyEquivalentModifierMask = []
        gameMenu.addItem(pauseItem)
        self.pauseMenuItem = pauseItem

        gameMenu.addItem(withTitle: "Return to Title Screen", action: #selector(returnToTitleAction), keyEquivalent: "")

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.delegate = self
        viewMenuItem.submenu = viewMenu

        for mode in DisplayMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(selectDisplayMode(_:)), keyEquivalent: "")
            item.tag = mode.rawValue
            viewMenu.addItem(item)
            modeMenuItems[mode] = item
        }
        viewMenu.addItem(.separator())
        let cycleItem = NSMenuItem(title: "Cycle Display Mode", action: #selector(cycleDisplayModeAction), keyEquivalent: "g")
        cycleItem.keyEquivalentModifierMask = []
        viewMenu.addItem(cycleItem)

        let fullItem = NSMenuItem(title: "Toggle Fullscreen", action: #selector(toggleFullscreenAction), keyEquivalent: "f")
        fullItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullItem)

        let audioMenuItem = NSMenuItem()
        mainMenu.addItem(audioMenuItem)
        let audioMenu = NSMenu(title: "Audio")
        audioMenu.delegate = self
        audioMenuItem.submenu = audioMenu

        let muteItem = NSMenuItem(title: "Mute Sound", action: #selector(toggleMuteAction), keyEquivalent: "m")
        muteItem.keyEquivalentModifierMask = []
        audioMenu.addItem(muteItem)
        self.muteMenuItem = muteItem
        audioMenu.addItem(withTitle: "Volume Up", action: #selector(volumeUpAction), keyEquivalent: "=")
        audioMenu.addItem(withTitle: "Volume Down", action: #selector(volumeDownAction), keyEquivalent: "-")
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        for (mode, item) in modeMenuItems {
            item.state = (gameVC.displayMode == mode) ? .on : .off
        }
        muteMenuItem?.state = gameVC.isMuted ? .on : .off
        pauseMenuItem?.title = gameVC.engine.isPaused ? "Resume Game" : "Pause Game"
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "Monsters"
        alert.informativeText = "Native macOS Retina Metal + 48 kHz Arcade Edition (BBC Monsters / Space Panic).\nSupports Mouse/Trackpad, Keyboard, PS5 DualSense, and Xbox Wireless Controllers."
        alert.alertStyle = .informational
        alert.runModal()
    }

    @objc private func newGameAction() {
        gameVC.startNewGame()
    }

    @objc private func togglePauseAction() {
        gameVC.togglePause()
    }

    @objc private func returnToTitleAction() {
        gameVC.returnToTitle()
    }

    @objc private func selectDisplayMode(_ sender: NSMenuItem) {
        if let mode = DisplayMode(rawValue: sender.tag) {
            gameVC.displayMode = mode
        }
    }

    @objc private func cycleDisplayModeAction() {
        gameVC.cycleDisplayMode()
    }

    @objc private func toggleFullscreenAction() {
        window?.toggleFullScreen(nil)
    }

    @objc private func toggleMuteAction() {
        gameVC.toggleMute()
    }

    @objc private func volumeUpAction() {
        gameVC.adjustVolume(delta: 0.1)
    }

    @objc private func volumeDownAction() {
        gameVC.adjustVolume(delta: -0.1)
    }
}
