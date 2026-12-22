import Foundation
import GameController

/// Действия боя, которые можно назначить на кнопку геймпада или клавишу. Движение (стик, крестовина, WASD, стрелки),
/// пауза (Menu, Esc) и «выбрать / назад» в окнах — постоянные: без них игрок запер бы себя в настройках
enum InputAction: String, CaseIterable {
    case dash, skill1, skill2, skill3, skill4, weapon, inventory

    static func skill(_ index: Int) -> InputAction? {
        let all: [InputAction] = [.skill1, .skill2, .skill3, .skill4]
        return all.indices.contains(index) ? all[index] : nil
    }

    /// Номер навыка в HUD
    var skillIndex: Int? {
        switch self {
        case .skill1: return 0
        case .skill2: return 1
        case .skill3: return 2
        case .skill4: return 3
        case .dash, .weapon, .inventory: return nil
        }
    }

    var title: String {
        if let skillIndex { return L("SKILL %d", skillIndex + 1) }
        switch self {
        case .dash: return L("DASH")
        case .weapon: return L("NEXT WEAPON")
        default: return L("INVENTORY")
        }
    }
}

enum InputDevice: String { case pad, keyboard }

/// Что на какой кнопке. Клавиши — физические коды HID (`GCKeyCode`), поэтому раскладка языка не важна;
/// кнопки геймпада — имена элементов GameController («Button A»). Назначить занятую кнопку — поменять действия местами,
/// чтобы ни одно не осталось без кнопки
struct InputBindings: Equatable {
    private(set) var keys: [InputAction: Int]
    private(set) var pad: [InputAction: String]

    static let standard = InputBindings(
        keys: [.dash: 44, .skill1: 30, .skill2: 31, .skill3: 32, .skill4: 33, .weapon: 20, .inventory: 12],
        pad: [.dash: GCInputButtonA, .skill1: GCInputButtonX, .skill2: GCInputButtonY, .skill3: GCInputButtonB,
              .skill4: GCInputRightShoulder, .weapon: GCInputLeftShoulder, .inventory: GCInputLeftTrigger])

    /// Движение и окна: назначить на них действие нельзя
    enum Key {
        static let enter = 40, escape = 41, space = 44
        static let up = [26, 82], down = [22, 81], left = [4, 80], right = [7, 79]
        static let reserved = Set([enter, escape, 88] + up + down + left + right)
    }

    static func canBind(key: Int) -> Bool { !Key.reserved.contains(key) && keyNames[key] != nil }
    static func canBind(button: String) -> Bool { buttonNames[button] != nil }

    func action(key: Int) -> InputAction? { keys.first { $0.value == key }?.key }
    func action(button: String) -> InputAction? { pad.first { $0.value == button }?.key }

    @discardableResult
    mutating func bind(_ action: InputAction, key: Int) -> Bool {
        guard Self.canBind(key: key) else { return false }
        if let other = self.action(key: key), other != action { keys[other] = keys[action] }
        keys[action] = key
        return true
    }

    @discardableResult
    mutating func bind(_ action: InputAction, button: String) -> Bool {
        guard Self.canBind(button: button) else { return false }
        if let other = self.action(button: button), other != action { pad[other] = pad[action] }
        pad[action] = button
        return true
    }

    mutating func reset(_ device: InputDevice) {
        if device == .pad { pad = Self.standard.pad } else { keys = Self.standard.keys }
    }

    func name(_ action: InputAction, on device: InputDevice, playStation: Bool = false) -> String {
        switch device {
        case .keyboard: return keys[action].flatMap { Self.keyNames[$0] } ?? "—"
        case .pad: return pad[action].map { Self.buttonName($0, playStation: playStation) } ?? "—"
        }
    }

    // MARK: Запись

    private static let storeKey = "settings_inputBindings"

    static func load(_ defaults: UserDefaults = .standard) -> InputBindings {
        guard let raw = defaults.dictionary(forKey: storeKey) else { return standard }
        return InputBindings(raw: raw)
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(["keys": Dictionary(uniqueKeysWithValues: keys.map { ($0.key.rawValue, $0.value) }),
                      "pad": Dictionary(uniqueKeysWithValues: pad.map { ($0.key.rawValue, $0.value) })], forKey: Self.storeKey)
    }

    /// Запись старой или новой версии: незнакомое пропускаем, недостающее — стандартное, без повторов кнопок
    init(raw: [String: Any]) {
        self = Self.standard
        for (name, code) in raw["keys"] as? [String: Int] ?? [:] {
            if let action = InputAction(rawValue: name) { bind(action, key: code) }
        }
        for (name, button) in raw["pad"] as? [String: String] ?? [:] {
            if let action = InputAction(rawValue: name) { bind(action, button: button) }
        }
    }

    init(keys: [InputAction: Int], pad: [InputAction: String]) {
        self.keys = keys
        self.pad = pad
    }

    // MARK: Подписи кнопок

    private static let buttonNames: [String: (xbox: String, playStation: String)] = [
        GCInputButtonA: ("A", "✕"), GCInputButtonB: ("B", "○"), GCInputButtonX: ("X", "□"), GCInputButtonY: ("Y", "△"),
        GCInputLeftShoulder: ("LB", "L1"), GCInputRightShoulder: ("RB", "R1"),
        GCInputLeftTrigger: ("LT", "L2"), GCInputRightTrigger: ("RT", "R2"),
        GCInputLeftThumbstickButton: ("L3", "L3"), GCInputRightThumbstickButton: ("R3", "R3"),
        GCInputButtonOptions: ("VIEW", "SHARE"),
    ]

    static func buttonName(_ button: String, playStation: Bool) -> String {
        guard let names = buttonNames[button] else { return button }
        return playStation ? names.playStation : names.xbox
    }

    static func keyName(_ code: Int) -> String? { keyNames[code] }

    private static let keyNames: [Int: String] = {
        var names: [Int: String] = [44: "SPACE", 43: "TAB", 42: "BKSP", 45: "-", 46: "=", 47: "[", 48: "]", 49: "\\", 51: ";", 52: "'",
                                    53: "`", 54: ",", 55: ".", 56: "/", 224: "L CTRL", 225: "L SHIFT", 226: "L ALT", 228: "R CTRL",
                                    229: "R SHIFT", 230: "R ALT", 39: "0"]
        for (i, letter) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() { names[4 + i] = String(letter) }
        for digit in 1...9 { names[29 + digit] = "\(digit)" }
        for f in 1...12 { names[57 + f] = "F\(f)" }
        return names
    }()
}
