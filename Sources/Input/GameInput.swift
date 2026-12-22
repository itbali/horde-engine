import SpriteKit
import GameController

/// Сцена, которая сама разбирает действия боя, пока бой идёт; в остальное время по экрану ходит `FocusNavigator`
protocol InputTarget: AnyObject {
    var acceptsInput: Bool { get }
    func perform(_ action: InputAction)
    func pauseFromInput()
}

/// Геймпад и клавиатура. Кнопки в бою — по назначениям игрока (`InputBindings`, вкладка CONTROLS настроек), в окнах —
/// крестовина или стрелки, A или Enter — выбрать, B или Esc — назад. Палец всегда работает вместе с ними
final class GameInput {
    static let shared = GameInput()

    weak var view: SKView?
    let focus = FocusNavigator()

    var bindings = InputBindings.load() {
        didSet {
            guard bindings != oldValue else { return }
            bindings.save()
            hintsVersion += 1
        }
    }

    /// Последним был геймпад или клавиатура, а не палец: рамка выбора и подписи кнопок в HUD видны
    private(set) var isActive = false { didSet { if isActive != oldValue { hintsVersion += 1 } } }
    private(set) var device: InputDevice = .keyboard { didSet { if device != oldValue { hintsVersion += 1 } } }
    /// Меняется вместе с подписями кнопок — HUD перерисовывает их только тогда
    private(set) var hintsVersion = 0

    private var pads: [GCController] = []
    private var heldKeys: Set<Int> = []
    private var link: CADisplayLink?
    private var observers: [NSObjectProtocol] = []

    /// Настройки ждут кнопку для назначения: нажатия уходят сюда. Вернула false — ждать уже некому
    var capture: ((InputDevice, String?, Int?) -> Bool)?

    // MARK: Подключение

    func start(in view: SKView) {
        self.view = view
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ work: @escaping (Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main, using: work))
        }
        on(.GCControllerDidConnect) { [weak self] in ($0.object as? GCController).map { self?.attach($0) } }
        on(.GCControllerDidDisconnect) { [weak self] in ($0.object as? GCController).map { self?.detach($0) } }
        on(.GCKeyboardDidConnect) { [weak self] _ in self?.attachKeyboard() }
        on(.GCKeyboardDidDisconnect) { [weak self] _ in self?.keyboardGone() }
        // Свернули игру с зажатой клавишей — её отпускания мы уже не увидим
        on(UIApplication.willResignActiveNotification) { [weak self] _ in self?.heldKeys.removeAll() }
        GCController.controllers().forEach(attach)
        attachKeyboard()
        #if DEBUG
        demoKeys()
        #endif
        let spy = TouchSpy { [weak self] in self?.touched() }
        view.addGestureRecognizer(spy)
    }

    func attach(_ controller: GCController) {
        guard controller.extendedGamepad != nil, !pads.contains(where: { $0 === controller }) else { return }
        pads.append(controller)
        for (name, button) in controller.physicalInputProfile.buttons {
            button.pressedChangedHandler = { [weak self] _, _, pressed in self?.button(name, pressed: pressed) }
        }
        updateLink()
        hintsVersion += 1
    }

    func detach(_ controller: GCController) {
        guard pads.contains(where: { $0 === controller }) else { return }
        pads.removeAll { $0 === controller }
        updateLink()
        hintsVersion += 1
        // Сел аккумулятор посреди боя — пауза, а не герой, стоящий под ударом
        if isActive, device == .pad, let target = target, target.acceptsInput { target.pauseFromInput() }
    }

    private func attachKeyboard() {
        guard let input = GCKeyboard.coalesced?.keyboardInput else { return }
        input.keyChangedHandler = { [weak self] _, _, code, pressed in self?.key(code.rawValue, pressed: pressed) }
        updateLink()
        hintsVersion += 1
    }

    private func keyboardGone() {
        heldKeys.removeAll()
        updateLink()
        hintsVersion += 1
    }

    var hasPad: Bool { !pads.isEmpty }
    var hasKeyboard: Bool { GCKeyboard.coalesced != nil }
    var padName: String? { pads.last?.vendorName }
    /// У геймпадов PlayStation на кнопках фигуры, а не буквы
    var isPlayStation: Bool {
        pads.last.map { $0.extendedGamepad is GCDualShockGamepad || $0.extendedGamepad is GCDualSenseGamepad } ?? false
    }

    /// Подпись кнопки действия для HUD; nil — играют пальцем
    func hint(_ action: InputAction) -> String? {
        isActive ? bindings.name(action, on: device, playStation: isPlayStation) : nil
    }

    #if DEBUG
    /// `-demoKeys 3:81,3.4:40` — «на 3-й секунде стрелка вниз, на 3,4 — Enter» (коды HID): снимки экранов без клавиатуры
    private func demoKeys() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoKeys"), i + 1 < args.count else { return }
        for step in args[i + 1].split(separator: ",") {
            let parts = step.split(separator: ":")
            guard parts.count == 2, let time = Double(parts[0]), let code = Int(parts[1]) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
                self?.key(code, pressed: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self?.key(code, pressed: false) }
            }
        }
    }
    #endif

    // MARK: Движение

    /// Куда ведут стик, крестовина или клавиши: длина до 1, как у `VirtualJoystick.velocity`
    var move: CGVector {
        var x: CGFloat = 0, y: CGFloat = 0
        for pad in pads.compactMap(\.extendedGamepad) {
            let stick = CGVector(dx: CGFloat(pad.leftThumbstick.xAxis.value), dy: CGFloat(pad.leftThumbstick.yAxis.value))
            // Мёртвая зона: стик в покое всегда чуть сдвинут
            if hypot(stick.dx, stick.dy) >= 0.2 { x += stick.dx; y += stick.dy }
            x += CGFloat(pad.dpad.xAxis.value)
            y += CGFloat(pad.dpad.yAxis.value)
        }
        func held(_ codes: [Int]) -> CGFloat { codes.contains(where: heldKeys.contains) ? 1 : 0 }
        x += held(InputBindings.Key.right) - held(InputBindings.Key.left)
        y += held(InputBindings.Key.up) - held(InputBindings.Key.down)
        let length = hypot(x, y)
        return length > 1 ? CGVector(dx: x / length, dy: y / length) : CGVector(dx: x, dy: y)
    }

    // MARK: Кнопки

    private var scene: SKScene? { sceneOverride ?? view?.scene }
    private var target: InputTarget? { scene as? InputTarget }
    /// Тесты: сцена без окна
    var sceneOverride: SKScene?

    /// Поверх игры окно системы (реклама, Game Center, «Поделиться») — кнопки сейчас его
    private var isCovered: Bool { view?.window?.rootViewController?.presentedViewController != nil }

    func button(_ name: String, pressed: Bool) {
        guard pressed, !isCovered else { return }
        touch(from: .pad)
        if capture?(.pad, name, nil) == true { return }
        capture = nil
        if name.hasPrefix(GCInputDirectionPad) || name.hasPrefix(GCInputLeftThumbstick + " ") && name != GCInputLeftThumbstickButton { tick(); return }
        if name == GCInputButtonHome { return }
        if let target, target.acceptsInput {
            if name == GCInputButtonMenu { target.pauseFromInput() } else if let action = bindings.action(button: name) { target.perform(action) }
            return
        }
        guard let scene else { return }
        switch name {
        case GCInputButtonA: focus.confirm(in: scene)
        case GCInputButtonB, GCInputButtonMenu: focus.back(in: scene)
        default: return
        }
        self.scene.map(focus.refresh(in:))
    }

    func key(_ code: Int, pressed: Bool) {
        guard pressed else { heldKeys.remove(code); return }
        guard !isCovered else { return }
        touch(from: .keyboard)
        if capture?(.keyboard, nil, code) == true { return }
        capture = nil
        heldKeys.insert(code)
        if let target, target.acceptsInput {
            if code == InputBindings.Key.escape { target.pauseFromInput() } else if let action = bindings.action(key: code) { target.perform(action) }
            return
        }
        guard let scene else { return }
        switch code {
        case InputBindings.Key.enter, 88, InputBindings.Key.space: focus.confirm(in: scene)
        case InputBindings.Key.escape: focus.back(in: scene)
        default: tick(); return
        }
        self.scene.map(focus.refresh(in:))
    }

    private func touch(from device: InputDevice) {
        self.device = device
        isActive = true
    }

    /// Палец на экране: рамка и подписи кнопок не нужны
    func touched() {
        isActive = false
        focus.hide()
    }

    // MARK: Ход по окнам

    private var direction: FocusDirection?
    private var repeatAt: TimeInterval = 0
    private var refreshAt: TimeInterval = 0

    private func updateLink() {
        let needed = hasPad || hasKeyboard
        if needed, link == nil {
            let link = CADisplayLink(target: LinkProxy { [weak self] in self?.tick() }, selector: #selector(LinkProxy.fire))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if !needed {
            link?.invalidate()
            link = nil
        }
    }

    /// Стик или стрелка в окне: шаг сразу, при удержании — повтор. Окно сменилось — рамка встаёт в новом
    func tick(now: TimeInterval = CACurrentMediaTime()) {
        guard let scene, !isCovered else { return }
        if let target, target.acceptsInput {
            // Наклон стика — тоже ввод: подписи кнопок появляются в HUD
            if !isActive, hasPad, hypot(move.dx, move.dy) > 0.5, heldKeys.isEmpty { touch(from: .pad) }
            if isActive { focus.hide() }
            direction = FocusDirection(move)  // держит в бою — окно, открывшееся под рукой, само не поедет
            repeatAt = now + 0.45
            return
        }
        guard capture == nil else { return }
        let wanted = FocusDirection(move)
        if let wanted, wanted != direction || now >= repeatAt {
            repeatAt = now + (wanted == direction ? 0.12 : 0.4)
            direction = wanted
            if !isActive { touch(from: heldKeys.isEmpty ? .pad : .keyboard) }
            focus.move(wanted, in: scene)
        } else if wanted == nil {
            direction = nil
        }
        if isActive, now >= refreshAt {
            refreshAt = now + 0.1
            focus.refresh(in: scene)
        }
    }

    /// Ссылка на цель у `CADisplayLink` сильная — держит её посредник
    private final class LinkProxy {
        let work: () -> Void
        init(_ work: @escaping () -> Void) { self.work = work }
        @objc func fire() { work() }
    }
}

/// Замечает касания, ничего у них не отбирая
private final class TouchSpy: UIGestureRecognizer {
    private let onTouch: () -> Void

    init(_ onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch()
        state = .failed
    }
}
