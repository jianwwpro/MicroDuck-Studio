import Foundation
import GameController
import Combine

/// 把连接到 iPhone/iPad 的蓝牙 / USB 手柄（MFi、Xbox、PlayStation 等）映射成 Studio 的
/// `pad.op sticks` 协议。与官方网页手柄页同一套虚拟摇杆数据：
/// `lx/ly/rx/ry` 范围 -1..1，x 向右为正，y 向下为正；后端 0.5 秒收不到帧会自动刹车。
@MainActor
final class GamepadManager: NSObject, ObservableObject {
    static let shared = GamepadManager()

    @Published private(set) var isConnected = false
    @Published private(set) var name = ""
    @Published private(set) var lx: Double = 0
    @Published private(set) var ly: Double = 0
    @Published private(set) var rx: Double = 0
    @Published private(set) var ry: Double = 0
    @Published private(set) var pressedButtons: Set<String> = []
    /// 按键事件队列：PadView 每次心跳读取并触发一次性动作。
    @Published private(set) var buttonEvents: [GamepadButtonEvent] = []

    struct GamepadButtonEvent: Identifiable, Equatable {
        let id = UUID()
        let button: String
        let pressed: Bool
        let at = Date()
    }

    private var observers: [NSObjectProtocol] = []
    private var activeController: GCController?

    private override init() {
        super.init()
        for controller in GCController.controllers() { attach(controller) }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            Task { @MainActor in self?.attach(controller) }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            Task { @MainActor in self?.detach(controller) }
        })
    }

    func startDiscovery() {
        GCController.startWirelessControllerDiscovery {}
    }

    func stopDiscovery() {
        GCController.stopWirelessControllerDiscovery()
    }

    private func attach(_ controller: GCController) {
        activeController = controller
        name = controller.vendorName ?? L("游戏手柄")
        isConnected = true
        controller.playerIndex = .index1
        if let pad = controller.extendedGamepad {
            pad.valueChangedHandler = { [weak self] pad, element in
                let button = element as? GCButtonElement
                let buttonName = button.map { Self.canonicalButtonName($0) }
                let pressed = (element as? GCControllerButtonInput)?.isPressed ?? false
                // 手柄 y 向上为正，Studio 的 ly 向下为正。
                let lx = Double(pad.leftThumbstick.xAxis.value)
                let ly = Double(-pad.leftThumbstick.yAxis.value)
                let rx = Double(pad.rightThumbstick.xAxis.value)
                let ry = Double(-pad.rightThumbstick.yAxis.value)
                Task { @MainActor [weak self] in
                    self?.applySticks(lx: lx, ly: ly, rx: rx, ry: ry)
                    if let buttonName { self?.recordButton(buttonName, pressed: pressed) }
                }
            }
        } else if let pad = controller.microGamepad {
            pad.valueChangedHandler = { [weak self] pad, element in
                let button = element as? GCButtonElement
                let buttonName = button.map { Self.canonicalButtonName($0) }
                let pressed = (element as? GCControllerButtonInput)?.isPressed ?? false
                let lx = Double(pad.dpad.xAxis.value)
                let ly = Double(-pad.dpad.yAxis.value)
                Task { @MainActor [weak self] in
                    self?.applySticks(lx: lx, ly: ly, rx: 0, ry: 0)
                    if let buttonName { self?.recordButton(buttonName, pressed: pressed) }
                }
            }
        }
    }

    private func applySticks(lx: Double, ly: Double, rx: Double, ry: Double) {
        // 小于死区的抖动归零，避免手柄漂移让鸭子慢慢走。
        self.lx = abs(lx) < 0.08 ? 0 : lx
        self.ly = abs(ly) < 0.08 ? 0 : ly
        self.rx = abs(rx) < 0.10 ? 0 : rx
        self.ry = abs(ry) < 0.10 ? 0 : ry
    }

    private static func canonicalButtonName(_ button: GCButtonElement) -> String {
        let aliases = button.aliases.map { String(describing: $0) }
        let joined = aliases.joined(separator: " ").lowercased()
        if joined.contains("button a") || aliases.contains("a") { return "a" }
        if joined.contains("button b") || aliases.contains("b") { return "b" }
        if joined.contains("button x") || aliases.contains("x") { return "x" }
        if joined.contains("button y") || aliases.contains("y") { return "y" }
        if joined.contains("left shoulder") { return "lb" }
        if joined.contains("right shoulder") { return "rb" }
        if joined.contains("menu") { return "menu" }
        return aliases.first ?? "button"
    }

    private func detach(_ controller: GCController) {
        controller.extendedGamepad?.valueChangedHandler = nil
        controller.microGamepad?.valueChangedHandler = nil
        if activeController == controller || GCController.controllers().isEmpty {
            activeController = nil
            isConnected = false
            name = ""
            lx = 0; ly = 0; rx = 0; ry = 0
            pressedButtons = []
        }
    }

    private func recordButton(_ name: String, pressed: Bool) {
        if pressed {
            if pressedButtons.contains(name) { return }
            pressedButtons.insert(name)
        } else {
            guard pressedButtons.remove(name) != nil else { return }
        }
        buttonEvents.append(GamepadButtonEvent(button: name, pressed: pressed))
        if buttonEvents.count > 50 { buttonEvents.removeFirst(buttonEvents.count - 50) }
    }

    func consumeButtonEvents() -> [GamepadButtonEvent] {
        let events = buttonEvents
        buttonEvents.removeAll()
        return events
    }
}
