import AppKit
import CoreHaptics
import Foundation
import GameController
import MonstersCore

@MainActor
public protocol InputManagerDelegate: AnyObject {
    func inputManagerDidRequestCycleDisplayMode()
    func inputManagerDidRequestToggleMute()
    func inputManagerDidRequestToggleFullscreen()
}

private struct ControllerPrevState {
    var btnA = false
    var btnB = false
    var menu = false
    var dpadUp = false
    var dpadDown = false
    var dpadLeft = false
    var dpadRight = false
}

@MainActor
public final class InputManager {
    public weak var delegate: InputManagerDelegate?

    public private(set) var activeGlyphStyle: InputGlyphStyle = .keyboardMouse
    public private(set) var connectedControllerName: String?
    public private(set) var mouseTargetLogical: Vec2?

    private var heldKeys: Set<UInt16> = []
    private var mouseSteeringActive = false
    private var mouseLeftHeld = false
    private var mouseRightHeld = false

    private weak var activeController: GCController?
    private var prevControllerState = ControllerPrevState()
    private var hapticEngine: CHHapticEngine?
    private var lastLightBarColor: (Float, Float, Float) = (-1, -1, -1)

    private var connectObserver: NSObjectProtocol?
    private var disconnectObserver: NSObjectProtocol?

    public init() {
        setupControllerObservers()
        refreshConnectedController()
    }

    deinit {
        if let connectObserver {
            NotificationCenter.default.removeObserver(connectObserver)
        }
        if let disconnectObserver {
            NotificationCenter.default.removeObserver(disconnectObserver)
        }
    }

    private func setupControllerObservers() {
        GCController.startWirelessControllerDiscovery {}

        connectObserver = NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshConnectedController()
            }
        }

        disconnectObserver = NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshConnectedController()
            }
        }
    }

    public func refreshConnectedController() {
        let extended = GCController.controllers().first(where: { $0.extendedGamepad != nil })
        if activeController === extended && extended != nil {
            return
        }

        activeController = extended
        prevControllerState = ControllerPrevState()
        hapticEngine?.stop(completionHandler: nil)
        hapticEngine = nil
        lastLightBarColor = (-1, -1, -1)

        guard let controller = extended else {
            connectedControllerName = nil
            activeGlyphStyle = .keyboardMouse
            return
        }

        let vendor = (controller.vendorName ?? "").lowercased()
        if controller.extendedGamepad is GCDualSenseGamepad || vendor.contains("dualsense") {
            connectedControllerName = "PS5 DualSense"
            activeGlyphStyle = .playStation
        } else if controller.extendedGamepad is GCDualShockGamepad || vendor.contains("dualshock") || vendor.contains("sony") || vendor.contains("playstation") {
            connectedControllerName = "DualShock 4"
            activeGlyphStyle = .playStation
        } else if vendor.contains("xbox") || vendor.contains("microsoft") {
            connectedControllerName = "Xbox Wireless"
            activeGlyphStyle = .xbox
        } else {
            connectedControllerName = controller.vendorName ?? "Gamepad"
            activeGlyphStyle = .xbox
        }

        setupHaptics(for: controller)
    }

    private func setupHaptics(for controller: GCController) {
        guard let haptics = controller.haptics,
              let engine = haptics.createEngine(withLocality: .default) else { return }
        engine.isAutoShutdownEnabled = true
        do {
            try engine.start()
            hapticEngine = engine
        } catch {
            hapticEngine = nil
        }
    }

    public func playHaptics(_ events: [HapticEvent]) {
        guard let engine = hapticEngine, !events.isEmpty else { return }
        for event in events {
            let intensity: Float
            let sharpness: Float
            let duration: TimeInterval

            switch event {
            case .dig:
                intensity = 0.24
                sharpness = 0.72
                duration = 0.045
            case .fill:
                intensity = 0.34
                sharpness = 0.55
                duration = 0.06
            case let .kill(heavy):
                intensity = heavy ? 0.85 : 0.65
                sharpness = 0.50
                duration = heavy ? 0.22 : 0.14
            case .playerDeath:
                intensity = 1.0
                sharpness = 0.25
                duration = 0.45
            case .extraLife:
                intensity = 0.85
                sharpness = 0.85
                duration = 0.22
            }

            do {
                try engine.start()
                let params = [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                ]
                let hapticEvent = CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: params,
                    relativeTime: 0,
                    duration: duration
                )
                let pattern = try CHHapticPattern(events: [hapticEvent], parameters: [])
                let player = try engine.makePlayer(with: pattern)
                try player.start(atTime: CHHapticTimeImmediate)
            } catch {
                // Ignore transient haptic errors
            }
        }
    }

    public func updateDualSenseLightBar(isPlayerHit: Bool, lowOxygen: Bool, trappedMonster: Bool) {
        guard let light = activeController?.light else { return }
        let target: (Float, Float, Float)
        if isPlayerHit || lowOxygen {
            target = (1.0, 0.10, 0.10)
        } else if trappedMonster {
            target = (1.0, 0.76, 0.12)
        } else {
            target = (0.12, 0.82, 1.0)
        }
        if abs(target.0 - lastLightBarColor.0) > 0.03 ||
            abs(target.1 - lastLightBarColor.1) > 0.03 ||
            abs(target.2 - lastLightBarColor.2) > 0.03 {
            lastLightBarColor = target
            light.color = GCColor(red: target.0, green: target.1, blue: target.2)
        }
    }

    // MARK: - Keyboard Events

    public func handleKeyDown(_ event: NSEvent, engine: GameEngine) {
        let code = event.keyCode
        let isRepeat = event.isARepeat
        heldKeys.insert(code)

        if !isRepeat {
            if code == 46 { // M
                if case .highScoreEntry = engine.phase {} else {
                    delegate?.inputManagerDidRequestToggleMute()
                    return
                }
            }
            if code == 5 { // G
                if case .highScoreEntry = engine.phase {} else {
                    delegate?.inputManagerDidRequestCycleDisplayMode()
                    return
                }
            }
            if code == 3 { // F
                if case .highScoreEntry = engine.phase {} else {
                    delegate?.inputManagerDidRequestToggleFullscreen()
                    return
                }
            }
        }

        switch engine.phase {
        case .title, .gameOver:
            if !isRepeat && (code == 49 || code == 36 || code == 76) {
                engine.startNewGame()
                activeGlyphStyle = connectedControllerName != nil ? activeGlyphStyle : .keyboardMouse
            }
            return

        case .highScoreEntry:
            handleHighScoreKeyDown(event, engine: engine)
            return

        default:
            break
        }

        guard !isRepeat else { return }

        if code == 35 || code == 53 { // P or Esc
            engine.togglePause()
            return
        }
    }

    public func handleKeyUp(_ event: NSEvent) {
        heldKeys.remove(event.keyCode)
    }

    public func clearAllInputs() {
        heldKeys.removeAll()
        mouseSteeringActive = false
        mouseLeftHeld = false
        mouseRightHeld = false
    }

    private func handleHighScoreKeyDown(_ event: NSEvent, engine: GameEngine) {
        switch event.keyCode {
        case 126: engine.highScoreMoveChar(delta: 1)
        case 125: engine.highScoreMoveChar(delta: -1)
        case 124: engine.highScoreNextSlot()
        case 123: engine.highScorePrevSlot()
        case 51:  engine.highScoreBackspace()
        case 36, 76: engine.highScoreNextSlot()
        default:
            if let chars = event.charactersIgnoringModifiers, let first = chars.first {
                if first.isLetter || first.isNumber || first == " " {
                    engine.highScoreTypeChar(first)
                }
            }
        }
    }

    // MARK: - Mouse / Trackpad

    public func convertViewPointToLogical(viewPoint: NSPoint, playfieldRect: CGRect) -> Vec2 {
        guard playfieldRect.width > 1 && playfieldRect.height > 1 else {
            return Vec2(ArenaSpec.width * 0.5, ArenaSpec.height * 0.5)
        }
        let nx = (viewPoint.x - playfieldRect.minX) / playfieldRect.width
        let ny = 1.0 - ((viewPoint.y - playfieldRect.minY) / playfieldRect.height)
        return Vec2(
            min(ArenaSpec.width, max(0, Double(nx) * ArenaSpec.width)),
            min(ArenaSpec.height, max(0, Double(ny) * ArenaSpec.height))
        )
    }

    public func handleMouseMoved(viewPoint: NSPoint, playfieldRect: CGRect, engine: GameEngine) {
        let logical = convertViewPointToLogical(viewPoint: viewPoint, playfieldRect: playfieldRect)
        mouseTargetLogical = logical
        if case .playing = engine.phase, !engine.isPaused {
            mouseSteeringActive = true
        }
    }

    public func handleMouseDown(button: Int, viewPoint: NSPoint, playfieldRect: CGRect, engine: GameEngine) {
        let logical = convertViewPointToLogical(viewPoint: viewPoint, playfieldRect: playfieldRect)
        mouseTargetLogical = logical
        switch engine.phase {
        case .title, .gameOver:
            if button == 0 {
                engine.startNewGame()
                activeGlyphStyle = .keyboardMouse
            }
        case .playing:
            guard !engine.isPaused else { return }
            mouseSteeringActive = true
            activeGlyphStyle = .keyboardMouse
            if button == 0 {
                mouseLeftHeld = true
            } else {
                mouseRightHeld = true
            }
        default:
            break
        }
    }

    public func handleMouseUp(button: Int) {
        if button == 0 {
            mouseLeftHeld = false
        } else {
            mouseRightHeld = false
        }
    }

    // MARK: - Per-Tick Continuous Poll

    public func pollInput(engine: GameEngine) -> PlayerInput {
        var moveX = 0.0
        var moveY = 0.0
        var digHeld = false
        var fillHeld = false
        var smartHeld = false

        // 1. Keyboard
        var kbMoveX = 0.0
        var kbMoveY = 0.0
        if heldKeys.contains(123) || heldKeys.contains(0)  { kbMoveX -= 1 } // Left / A
        if heldKeys.contains(124) || heldKeys.contains(2)  { kbMoveX += 1 } // Right / D
        if heldKeys.contains(126) || heldKeys.contains(13) { kbMoveY -= 1 } // Up / W
        if heldKeys.contains(125) || heldKeys.contains(1)  { kbMoveY += 1 } // Down / S

        if kbMoveX != 0 || kbMoveY != 0 {
            mouseSteeringActive = false
            moveX = kbMoveX
            moveY = kbMoveY
            activeGlyphStyle = .keyboardMouse
        }

        if heldKeys.contains(38) || heldKeys.contains(12) || heldKeys.contains(18) { // J, Q, 1 -> Dig
            digHeld = true
            activeGlyphStyle = .keyboardMouse
        }
        if heldKeys.contains(40) || heldKeys.contains(14) || heldKeys.contains(19) { // K, E, 2 -> Fill
            fillHeld = true
            activeGlyphStyle = .keyboardMouse
        }
        if heldKeys.contains(49) || heldKeys.contains(36) || heldKeys.contains(76) { // Space, Return -> Smart Dig/Fill
            smartHeld = true
            activeGlyphStyle = .keyboardMouse
        }

        // 2. Mouse steering when active & keyboard isn't steering
        if mouseSteeringActive, kbMoveX == 0 && kbMoveY == 0, let target = mouseTargetLogical {
            let dx = target.x - engine.player.pos.x
            let dy = target.y - engine.player.pos.y
            if abs(dx) > 5.0 {
                moveX = max(-1.0, min(1.0, dx / 18.0))
            }
            if dy < -26.0 {
                moveY = -1.0
            } else if dy > 26.0 {
                moveY = 1.0
            }
        }
        if mouseLeftHeld { smartHeld = true }
        if mouseRightHeld { fillHeld = true }

        // 3. GameController
        guard let gp = activeController?.extendedGamepad else {
            return PlayerInput(moveX: moveX, moveY: moveY, digHeld: digHeld, fillHeld: fillHeld, smartActionHeld: smartHeld)
        }

        let lx = Double(gp.leftThumbstick.xAxis.value)
        let ly = Double(gp.leftThumbstick.yAxis.value)
        let rx = Double(gp.rightThumbstick.xAxis.value)
        let ry = Double(gp.rightThumbstick.yAxis.value)
        let stickX = abs(rx) > abs(lx) ? rx : lx
        let stickY = abs(ry) > abs(ly) ? ry : ly

        let deadzone = 0.20
        if abs(stickX) > deadzone || abs(stickY) > deadzone {
            mouseSteeringActive = false
            updateGamepadGlyphStyle()
            if abs(stickX) > abs(stickY) {
                moveX = stickX > 0 ? 1.0 : -1.0
            } else {
                // Controller Y+ is up, logical moveY- is up
                moveY = stickY > 0 ? -1.0 : 1.0
            }
        }

        if gp.dpad.left.isPressed  { moveX = -1.0; mouseSteeringActive = false; updateGamepadGlyphStyle() }
        if gp.dpad.right.isPressed { moveX = 1.0;  mouseSteeringActive = false; updateGamepadGlyphStyle() }
        if gp.dpad.up.isPressed    { moveY = -1.0; mouseSteeringActive = false; updateGamepadGlyphStyle() }
        if gp.dpad.down.isPressed  { moveY = 1.0;  mouseSteeringActive = false; updateGamepadGlyphStyle() }

        let btnA = gp.buttonA.isPressed
        let btnB = gp.buttonB.isPressed
        let btnX = gp.buttonX.isPressed
        let l1 = gp.leftShoulder.isPressed
        let r1 = gp.rightShoulder.isPressed
        let l2 = gp.leftTrigger.value > 0.25
        let r2 = gp.rightTrigger.value > 0.25
        let menu = gp.buttonMenu.isPressed

        let dUp = gp.dpad.up.isPressed
        let dDown = gp.dpad.down.isPressed
        let dLeft = gp.dpad.left.isPressed
        let dRight = gp.dpad.right.isPressed

        if btnA || btnB || btnX || l1 || r1 || l2 || r2 || menu {
            updateGamepadGlyphStyle()
        }

        if menu && !prevControllerState.menu {
            engine.togglePause()
        }

        switch engine.phase {
        case .title, .gameOver:
            if (btnA && !prevControllerState.btnA) || (menu && !prevControllerState.menu) {
                engine.startNewGame()
            }

        case .highScoreEntry:
            if dUp && !prevControllerState.dpadUp { engine.highScoreMoveChar(delta: 1) }
            if dDown && !prevControllerState.dpadDown { engine.highScoreMoveChar(delta: -1) }
            if dRight && !prevControllerState.dpadRight { engine.highScoreNextSlot() }
            if dLeft && !prevControllerState.dpadLeft { engine.highScorePrevSlot() }
            if btnA && !prevControllerState.btnA { engine.highScoreNextSlot() }
            if btnB && !prevControllerState.btnB { engine.highScorePrevSlot() }

        case .playing:
            if !engine.isPaused {
                if btnX || l1 || l2 { digHeld = true }
                if btnB || r1 || r2 { fillHeld = true }
                if btnA { smartHeld = true }
            }

        default:
            break
        }

        prevControllerState = ControllerPrevState(
            btnA: btnA, btnB: btnB, menu: menu,
            dpadUp: dUp, dpadDown: dDown, dpadLeft: dLeft, dpadRight: dRight
        )

        return PlayerInput(moveX: moveX, moveY: moveY, digHeld: digHeld, fillHeld: fillHeld, smartActionHeld: smartHeld)
    }

    private func updateGamepadGlyphStyle() {
        guard let name = connectedControllerName else { return }
        activeGlyphStyle = name.contains("Xbox") ? .xbox : .playStation
    }
}
