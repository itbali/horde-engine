import SpriteKit

/// Вкладка CONTROLS: какая кнопка геймпада или клавиша что делает. Нажать на строку — следующая нажатая кнопка
/// назначится ей; занятая — поменяется местами с прежней. Постоянное (движение, пауза, «выбрать / назад») — строкой сверху
final class ControlsPage: SKNode, FocusHost {
    private(set) var device: InputDevice
    private let input: GameInput
    private let status = SKLabelNode(fontNamed: Skin.font)
    private var deviceButton: GameButton!
    private(set) var buttons: [InputAction: GameButton] = [:]
    /// Чья кнопка сейчас назначается
    private(set) var waiting: InputAction?

    /// Кнопки сами в обходе — своих зон нет
    var focusAreas: [FocusArea] { [] }

    init(top: CGFloat, bottom: CGFloat, input: GameInput = .shared) {
        self.input = input
        device = input.isActive ? input.device : input.hasKeyboard && !input.hasPad ? .keyboard : .pad
        super.init()
        let row = (top - bottom) / 5
        let height = min(32, row - 5)
        func y(_ index: Int) -> CGFloat { top - row * (CGFloat(index) + 0.5) }

        deviceButton = GameButton(title: "", size: CGSize(width: 150, height: height), tint: DialogOverlay.blue, fontSize: 12)
        deviceButton.position = CGPoint(x: -155, y: y(0))
        deviceButton.onTap = { [weak self] in
            guard let self else { return }
            self.device = self.device == .pad ? .keyboard : .pad
            self.stopWaiting()
        }
        addChild(deviceButton)
        status.fontColor = Skin.ink(0.8, alpha: 1)
        status.horizontalAlignmentMode = .left
        status.verticalAlignmentMode = .center
        status.position = CGPoint(x: -68, y: y(0))
        addChild(status)

        let cells = InputAction.allCases
        for index in 0...cells.count {
            let column = CGFloat(index / 4), line = index % 4 + 1
            let left = -230 + column * 240
            guard index < cells.count else {
                let reset = GameButton(title: L("RESET"), size: CGSize(width: 220, height: height), fontSize: 12)
                reset.position = CGPoint(x: left + 110, y: y(line))
                reset.onTap = { [weak self] in
                    guard let self else { return }
                    self.input.bindings.reset(self.device)
                    self.stopWaiting()
                }
                addChild(reset)
                break
            }
            let action = cells[index]
            let label = SKLabelNode(fontNamed: Skin.boldFont)
            label.text = action.title
            label.fontSize = 13
            label.horizontalAlignmentMode = .left
            label.verticalAlignmentMode = .center
            label.position = CGPoint(x: left, y: y(line))
            label.fit(width: 118, minScale: 0.7)
            addChild(label)
            let button = GameButton(title: "", size: CGSize(width: 96, height: height), fontSize: 13)
            button.position = CGPoint(x: left + 172, y: y(line))
            button.onTap = { [weak self] in self?.wait(for: action) }
            addChild(button)
            buttons[action] = button
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Вкладку закрыли или сменили — кнопку больше не ждём
    func stopWaiting() {
        waiting = nil
        input.capture = nil
        refresh()
    }

    private func wait(for action: InputAction) {
        if waiting == action { stopWaiting(); return }
        waiting = action
        input.capture = { [weak self] in self?.caught(device: $0, button: $1, key: $2) ?? false }
        refresh()
    }

    /// Нажали кнопку: своя и свободная от постоянных дел — назначить, Esc — отменить, остальное — ждём дальше.
    /// Возвращает, ждёт ли страница ещё (nil-страница — уже нет)
    @discardableResult
    func caught(device: InputDevice, button: String?, key: Int?) -> Bool {
        guard let action = waiting, scene != nil || input.sceneOverride != nil else { input.capture = nil; return false }
        if key == InputBindings.Key.escape { stopWaiting(); return true }
        guard device == self.device else { return true }
        let done = button.map { input.bindings.bind(action, button: $0) } ?? key.map { input.bindings.bind(action, key: $0) } ?? false
        if done {
            Haptics.success()
            stopWaiting()
        } else {
            show(L("This button is used for moving and menus"), color: DialogOverlay.red)
        }
        return true
    }

    func refresh() {
        deviceButton.setTitle(device == .pad ? L("GAMEPAD") : L("KEYBOARD"), fontSize: 12)
        for (action, button) in buttons {
            let isWaiting = action == waiting
            button.setTitle(isWaiting ? "…" : input.bindings.name(action, on: device, playStation: input.isPlayStation), fontSize: 13)
            button.setTint(isWaiting ? DialogOverlay.gold : nil, strength: 0.5)
        }
        if waiting != nil {
            show(device == .pad ? L("Press a gamepad button") : L("Press a key, Esc to cancel"), color: DialogOverlay.gold)
        } else if device == .pad {
            show(input.hasPad ? L("Move: stick or D-pad · pause: Menu") : L("Not connected: pair it in Bluetooth settings"))
        } else {
            show(input.hasKeyboard ? L("Move: WASD or arrows · pause: Esc") : L("Not connected: pair it in Bluetooth settings"))
        }
    }

    private func show(_ text: String, color: SKColor = Skin.ink(0.8, alpha: 1)) {
        status.text = text
        status.fontSize = 12
        status.fontColor = color
        status.fit(width: 300, minScale: 0.75)
    }
}

/// Вкладка COMFORT: флажки кладёт `SettingsPanel`, здесь — только пояснения под ними
final class ComfortPage: SKNode {
    /// Пояснение под флажком: до двух строк
    func addHint(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat) {
        for (i, line) in ChoiceCard.wrap([text], font: Skin.font, size: 11, width: width).prefix(2).enumerated() {
            let label = SKLabelNode(fontNamed: Skin.font)
            label.text = line
            label.fontSize = 11
            label.fontColor = Skin.ink(0.72, alpha: 1)
            label.horizontalAlignmentMode = .left
            label.verticalAlignmentMode = .center
            label.position = CGPoint(x: x, y: y - CGFloat(i) * 14)
            label.fit(width: width, minScale: 0.85)
            addChild(label)
        }
    }
}
