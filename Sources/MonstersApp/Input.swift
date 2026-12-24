import AppKit
import BBCController
import CoreHaptics
import GameController
import MonstersCore
import simd

enum InputDevice {
    case keyboard, mouse, playstation, xbox, gamepad
}

/// How the player plays besides the keyboard, chosen with F8: keyboard only (the default), or the mouse or a
/// joystick / game controller as well. The keyboard always works.
typealias ControlMode = BBCControlMode

/// Edge-triggered menu commands.
struct MenuInput {
    var up = false, down = false, left = false, right = false
    var confirm = false, back = false, pause = false
}

/// Merges keyboard, mouse/trackpad and game controllers into MonstersCore.PlayerInput.
final class InputManager {
    private(set) var lastDevice: InputDevice = .keyboard
    private(set) var controllerName: String?

    private var keys = Set<UInt16>()
    private var pressedThisFrame = Set<UInt16>()
    var typedCharacters: [Character] = []

    var mousePoint: CGPoint?
    var mouseLeft = false
    var mouseRight = false
    var isInGameplay = false
    /// The mouse and the controller only count when the player has switched them on (F8).
    private(set) var mouseEnabled = false
    private(set) var controllerEnabled = false
    private var mouseSteerActive = false

    let controllerMonitor = BBCControllerMonitor()
    var hasController: Bool { controllerMonitor.hasController }
    var controllerBattery: BBCControllerBattery? { controllerMonitor.battery }
    private weak var controller: GCController?
    private var prevButtons: [String: Bool] = [:]
    private var haptics: CHHapticEngine?
    private var lastLight = SIMD3<Float>(-1, -1, -1)

    init() {
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.pickController()
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.pickController()
        }
        GCController.shouldMonitorBackgroundEvents = false
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        pickController()
    }

    private func pickController() {
        controllerMonitor.refreshController()
        let pick = controllerMonitor.controller
        if pick !== controller {
            controller = pick
            controllerName = pick?.vendorName
            setupHaptics()
            lastLight = SIMD3(-1, -1, -1)
            if let p = pick {
                lastDevice = Self.kind(of: p)
            }
        }
    }

    private static func kind(of c: GCController) -> InputDevice {
        if c.extendedGamepad is GCDualSenseGamepad || c.extendedGamepad is GCDualShockGamepad { return .playstation }
        if c.extendedGamepad is GCXboxGamepad { return .xbox }
        let name = (c.vendorName ?? "").lowercased()
        if name.contains("dualsense") || name.contains("dualshock") || name.contains("wireless controller") { return .playstation }
        if name.contains("xbox") { return .xbox }
        return .gamepad
    }

    // MARK: - View Events

    func keyDown(_ code: UInt16, characters: String?) {
        if !keys.contains(code) { pressedThisFrame.insert(code) }
        keys.insert(code)
        if let c = characters { typedCharacters.append(contentsOf: c) }
        if Self.gameplayKeys.contains(code) {
            lastDevice = .keyboard
            mouseSteerActive = false
        }
    }

    func keyUp(_ code: UInt16) { keys.remove(code) }

    func mouseMoved(to p: CGPoint, delta: CGFloat) {
        guard mouseEnabled else { return }
        mousePoint = p
        if isInGameplay && delta > 16 {
            mouseSteerActive = true
            lastDevice = .mouse
        } else if !isInGameplay && delta > 4 {
            lastDevice = .mouse
        }
    }

    func mouseButton(_ which: Int, down: Bool) {
        guard mouseEnabled || !down else { return }
        if which == 0 { mouseLeft = down } else { mouseRight = down }
        if down {
            lastDevice = .mouse
            if isInGameplay {
                mouseSteerActive = true
            }
        }
    }

    /// Switches the mouse and the controller on or off (F8); the keyboard always works.
    func setDevices(mouse: Bool, controller enable: Bool) {
        guard mouse != mouseEnabled || enable != controllerEnabled else { return }
        mouseEnabled = mouse
        controllerEnabled = enable
        clearAll()
        mousePoint = nil
        lastDevice = enable ? (controller.map(Self.kind(of:)) ?? .gamepad) : (mouse ? .mouse : .keyboard)
    }

    /// Space, Return or A has just started the game, and must be let go before it does anything in it.
    func dropStartKeys() {
        for k in [K.space, K.enter, K.keypadEnter] {
            keys.remove(k)
            pressedThisFrame.remove(k)
        }
        startHeld = true
    }

    private var startHeld = false
    private func padA(_ pad: GCExtendedGamepad) -> Bool {
        if !pad.buttonA.isPressed { startHeld = false }
        return pad.buttonA.isPressed && !startHeld
    }

    func clearAll() {
        keys.removeAll()
        pressedThisFrame.removeAll()
        mouseLeft = false
        mouseRight = false
        mouseSteerActive = false
    }

    enum K {
        static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        static let a: UInt16 = 0, d: UInt16 = 2, w: UInt16 = 13, s: UInt16 = 1
        static let q: UInt16 = 12, e: UInt16 = 14, j: UInt16 = 38, k: UInt16 = 40, one: UInt16 = 18, two: UInt16 = 19
        static let space: UInt16 = 49, enter: UInt16 = 36, keypadEnter: UInt16 = 76, esc: UInt16 = 53, p: UInt16 = 35
        static let m: UInt16 = 46, g: UInt16 = 5, f: UInt16 = 3, delete: UInt16 = 51
    }

    static let gameplayKeys: Set<UInt16> = [
        K.left, K.right, K.up, K.down, K.a, K.d, K.w, K.s,
        K.q, K.e, K.j, K.k, K.one, K.two, K.space, K.enter, K.keypadEnter
    ]

    func isDown(_ k: UInt16) -> Bool { keys.contains(k) }
    func wasPressed(_ k: UInt16) -> Bool { pressedThisFrame.contains(k) }

    func endFrame() {
        pressedThisFrame.removeAll()
        typedCharacters.removeAll()
    }

    // MARK: - Sampling

    func gameplay(playerLogicalPos: Vec2, onLadder: Bool, viewToLogical: (CGPoint) -> Vec2?) -> MonstersCore.PlayerInput {
        var moveX = 0.0
        var moveY = 0.0
        var digHeld = false
        var fillHeld = false
        var smartHeld = false

        var kbX = 0.0, kbY = 0.0
        if isDown(K.left) || isDown(K.a) { kbX -= 1 }
        if isDown(K.right) || isDown(K.d) { kbX += 1 }
        if isDown(K.up) || isDown(K.w) { kbY -= 1 }
        if isDown(K.down) || isDown(K.s) { kbY += 1 }

        if kbX != 0 || kbY != 0 {
            moveX = kbX
            moveY = kbY
            mouseSteerActive = false
            lastDevice = .keyboard
        } else if mouseSteerActive, let mp = mousePoint, let target = viewToLogical(mp) {
            let dx = target.x - playerLogicalPos.x
            let dy = target.y - playerLogicalPos.y
            let climbWindow: Double = onLadder ? 36.0 : 22.0
            let wantVerticalClimb = abs(dx) < climbWindow && abs(dy) > 34.0
            if wantVerticalClimb {
                moveY = dy < 0 ? -1.0 : 1.0
            }
            if !onLadder || abs(dy) < 22.0 {
                if abs(dx) > 6.0 { moveX = max(-1.0, min(1.0, dx / 18.0)) }
            }
        }

        if isDown(K.j) || isDown(K.q) || isDown(K.one) { digHeld = true; lastDevice = .keyboard }
        if isDown(K.k) || isDown(K.e) || isDown(K.two) { fillHeld = true; lastDevice = .keyboard }
        if isDown(K.space) || isDown(K.enter) || isDown(K.keypadEnter) { smartHeld = true; lastDevice = .keyboard }

        if mouseLeft { smartHeld = true }
        if mouseRight { fillHeld = true }

        if controllerEnabled, let pad = controllerMonitor.extendedGamepad {
            var used = false
            let lx = Double(pad.leftThumbstick.xAxis.value)
            let ly = Double(pad.leftThumbstick.yAxis.value)
            if abs(lx) > 0.25 || abs(ly) > 0.25 {
                if abs(lx) > abs(ly) { moveX = lx > 0 ? 1.0 : -1.0 } else { moveY = ly > 0 ? -1.0 : 1.0 }
                used = true
            }
            if pad.dpad.left.isPressed { moveX = -1.0; used = true }
            if pad.dpad.right.isPressed { moveX = 1.0; used = true }
            if pad.dpad.up.isPressed { moveY = -1.0; used = true }
            if pad.dpad.down.isPressed { moveY = 1.0; used = true }

            if pad.buttonX.isPressed || pad.leftShoulder.isPressed || pad.leftTrigger.value > 0.25 { digHeld = true; used = true }
            if pad.buttonB.isPressed || pad.rightShoulder.isPressed || pad.rightTrigger.value > 0.25 { fillHeld = true; used = true }
            if padA(pad) { smartHeld = true; used = true }

            if used {
                lastDevice = controller.map(Self.kind(of:)) ?? .gamepad
                mouseSteerActive = false
            }
        }

        return MonstersCore.PlayerInput(moveX: moveX, moveY: moveY, digHeld: digHeld, fillHeld: fillHeld, smartActionHeld: smartHeld)
    }

    func consumeControllerPauseEdge() -> Bool {
        guard controllerEnabled, let pad = controllerMonitor.extendedGamepad else { return false }
        let now = pad.buttonMenu.isPressed
        let was = prevButtons["gp_menu"] ?? false
        prevButtons["gp_menu"] = now
        if now && !was {
            lastDevice = controller.map(Self.kind(of:)) ?? .gamepad
            return true
        }
        return false
    }

    func menu() -> MenuInput {
        var m = MenuInput()
        m.up = wasPressed(K.up) || wasPressed(K.w)
        m.down = wasPressed(K.down) || wasPressed(K.s)
        m.left = wasPressed(K.left) || wasPressed(K.a)
        m.right = wasPressed(K.right) || wasPressed(K.d)
        m.confirm = wasPressed(K.enter) || wasPressed(K.keypadEnter) || wasPressed(K.space)
        m.back = wasPressed(K.esc)
        m.pause = wasPressed(K.esc) || wasPressed(K.p)

        if controllerEnabled, let pad = controllerMonitor.extendedGamepad {
            func edge(_ key: String, _ now: Bool) -> Bool {
                let was = prevButtons[key] ?? false
                prevButtons[key] = now
                return now && !was
            }
            let ly = pad.leftThumbstick.yAxis.value, lx = pad.leftThumbstick.xAxis.value
            if edge("m_up", pad.dpad.up.isPressed || ly > 0.6) { m.up = true }
            if edge("m_down", pad.dpad.down.isPressed || ly < -0.6) { m.down = true }
            if edge("m_left", pad.dpad.left.isPressed || lx < -0.6) { m.left = true }
            if edge("m_right", pad.dpad.right.isPressed || lx > 0.6) { m.right = true }
            if edge("m_a", pad.buttonA.isPressed) { m.confirm = true; lastDevice = controller.map(Self.kind(of:)) ?? .gamepad }
            if edge("m_b", pad.buttonB.isPressed) { m.back = true }
            if edge("m_menu", pad.buttonMenu.isPressed) { m.pause = true; lastDevice = controller.map(Self.kind(of:)) ?? .gamepad }
        }
        return m
    }

    // MARK: - CoreHaptics & DualSense Lightbar

    private func setupHaptics() {
        haptics?.stop()
        haptics = nil
        guard let c = controller, let h = c.haptics?.createEngine(withLocality: .default) else { return }
        h.isAutoShutdownEnabled = true
        h.resetHandler = { [weak h] in try? h?.start() }
        do {
            try h.start()
            haptics = h
        } catch {
            haptics = nil
        }
    }

    func rumble(intensity: Float, sharpness: Float, duration: Double = 0) {
        guard controllerEnabled, let h = haptics else { return }
        try? h.start()
        let type: CHHapticEvent.EventType = duration > 0 ? .hapticContinuous : .hapticTransient
        let e = CHHapticEvent(eventType: type, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: 0, duration: duration)
        if let p = try? CHHapticPattern(events: [e], parameters: []), let player = try? h.makePlayer(with: p) {
            try? player.start(atTime: CHHapticTimeImmediate)
        }
    }

    func updateLightBar(isPlayerHit: Bool, lowOxygen: Bool, trappedMonster: Bool, active: Bool) {
        guard let light = controllerMonitor.controller?.light else { return }
        let target: SIMD3<Float>
        if !active {
            target = SIMD3(0.22, 0.55, 0.95)
        } else if isPlayerHit || lowOxygen {
            target = SIMD3(1.0, 0.10, 0.10)
        } else if trappedMonster {
            target = SIMD3(1.0, 0.76, 0.12)
        } else {
            target = SIMD3(0.12, 0.82, 1.0)
        }
        if simd_distance(target, lastLight) > 0.04 {
            lastLight = target
            light.color = GCColor(red: target.x, green: target.y, blue: target.z)
        }
    }
}
