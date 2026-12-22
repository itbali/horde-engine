import SpriteKit

/// Раскладка главного меню из данных скина: `main_menu/layout.json` (у зомби-игры — `assets/main_menu/layout.json`,
/// там нынешние координаты 2.0.1). Отдельно телефон (`phone`, горизонтально) и iPad (`pad`, портрет): фон и список
/// элементов. Элемент — нарисованная кнопка (`art`), кнопка-плашка с надписью (`button`) или строка рекорда
/// (`label`); что он делает — `action`. Нет элемента в списке или `hidden` — нет и на экране.
///
/// Место: точка `at` — доли рамки от левого верхнего угла; рамка — картинка фона (`background`, по умолчанию:
/// она растянута на экран с обрезкой краёв, поэтому нарисованный пульт остаётся под кнопками при любом экране)
/// или экран (`screen`); `offset` — сдвиг в точках сцены (y вверх). Размер нарисованной кнопки — доля высоты фона,
/// плашки — в точках. Карта занятых мест для промпта фона — `scripts/menu_zones.py`.
struct MenuLayout: Decodable {
    let phone: Screen
    let pad: Screen

    struct Screen: Decodable {
        let background: String
        let elements: [Element]
    }

    enum Kind: String, Decodable { case art, button, label }
    enum Frame: String, Decodable { case background, screen }
    /// Что делает элемент. `best` — строка «Best: …» (не нажимается)
    enum Action: String, Decodable, CaseIterable {
        case quickPlay = "quick_play", armory, newGame = "new_game", settings
        case records, daily, tasks, collection, sandbox, best
        /// Забег недели: только если он есть в правилах игры (`rules.json` → `weeklyRun`)
        case weekly = "weekly_run"
        /// Реклама (`Ads`, есть только у игры с рекламой): сундук за видео раз в несколько часов, «Без рекламы»
        case freeChest = "free_chest", shop

        /// Элемент показывается в этой сборке: рекламные — только если игра включила рекламу
        var isAvailable: Bool {
            switch self {
            case .weekly: return GameRules.current.weeklyRun != nil
            case .freeChest: return Ads.enabled
            case .shop: return Ads.enabled && (Ads.policy.config.removeAdsProduct != nil || Ads.privacyOptionsRequired)
            default: return true
            }
        }
    }

    struct Caption: Decodable {
        /// Ключ перевода
        let text: String
        /// Центр надписи — доли кнопки от левого верхнего угла; предельная ширина — доля ширины; кегль — доля высоты
        let center: CGPoint
        let width: CGFloat
        let size: CGFloat
        let color: SKColor
        let bold: Bool

        private enum Keys: String, CodingKey { case text, center, width, size, color, palette, bold }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            text = try c.decode(String.self, forKey: .text)
            center = try MenuLayout.point(c.decode([CGFloat].self, forKey: .center))
            width = try c.decode(CGFloat.self, forKey: .width)
            size = try c.decode(CGFloat.self, forKey: .size)
            bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
            color = try MenuLayout.color(c, color: .color, palette: .palette) ?? .white
        }
    }

    struct Element: Decodable {
        let id: String
        let kind: Kind
        let action: Action
        let frame: Frame
        let at: CGPoint
        let offset: CGPoint
        let hidden: Bool
        /// Только в отладочной сборке (полигон)
        let debugOnly: Bool
        // art: картинка `main_menu/<image>`, высота — доля высоты фона, надпись поверх
        let image: String?
        let height: CGFloat
        let caption: Caption?
        // button: заголовок (ключ перевода), значок `ui_icons/<icon>`, размер и кегль в точках
        let title: String?
        let icon: String?
        let size: CGSize
        let fontSize: CGFloat
        /// label: цвет (палитра скина или свой)
        let color: SKColor?

        private enum Keys: String, CodingKey {
            case id, kind, action, frame, at, offset, hidden, debugOnly, image, height, caption, title, icon, size, fontSize
            case color, palette
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id)
            kind = try c.decode(Kind.self, forKey: .kind)
            action = try c.decodeIfPresent(Action.self, forKey: .action) ?? Action(rawValue: id) ?? .best
            frame = try c.decodeIfPresent(Frame.self, forKey: .frame) ?? .background
            at = try MenuLayout.point(c.decode([CGFloat].self, forKey: .at))
            offset = try MenuLayout.point(c.decodeIfPresent([CGFloat].self, forKey: .offset) ?? [0, 0])
            hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
            debugOnly = try c.decodeIfPresent(Bool.self, forKey: .debugOnly) ?? false
            image = try c.decodeIfPresent(String.self, forKey: .image)
            height = try c.decodeIfPresent(CGFloat.self, forKey: .height) ?? 0
            caption = try c.decodeIfPresent(Caption.self, forKey: .caption)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            let s = try c.decodeIfPresent([CGFloat].self, forKey: .size) ?? [150, 38]
            size = CGSize(width: s.first ?? 150, height: s.count > 1 ? s[1] : 38)
            fontSize = try c.decodeIfPresent(CGFloat.self, forKey: .fontSize) ?? 12
            color = try MenuLayout.color(c, color: .color, palette: .palette)
        }

        /// Центр в координатах сцены: `background` — прямоугольник фона в сцене
        func position(background: CGRect, scene: CGSize) -> CGPoint {
            let rect = frame == .screen ? CGRect(origin: .zero, size: scene) : background
            return CGPoint(x: rect.minX + at.x * rect.width + offset.x, y: rect.maxY - at.y * rect.height + offset.y)
        }

        /// Показывать ли в этой сборке
        var isShown: Bool {
            if hidden { return false }
            #if DEBUG
            return true
            #else
            return !debugOnly
            #endif
        }
    }

    func screen(pad: Bool) -> Screen { pad ? self.pad : phone }

    /// Раскладка текущего скина (файл скина, иначе базовый)
    static let current: MenuLayout = load()

    static func load() -> MenuLayout {
        guard let data = AssetStore.data(subdirectory: "main_menu", "layout", ext: "json") else {
            fatalError("Нет main_menu/layout.json (скин \(Skin.current.id))")
        }
        do {
            return try JSONDecoder().decode(MenuLayout.self, from: data)
        } catch {
            fatalError("main_menu/layout.json не читается: \(error)")
        }
    }

    fileprivate static func point(_ a: [CGFloat]) throws -> CGPoint {
        guard a.count == 2 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "нужна пара чисел, а не \(a)"))
        }
        return CGPoint(x: a[0], y: a[1])
    }

    /// Цвет: `palette` — ключ палитры скина (`menu.caption`), `color` — запасной [r, g, b] (или [r, g, b, a]);
    /// только `color` — он и есть
    fileprivate static func color<K: CodingKey>(_ c: KeyedDecodingContainer<K>, color: K, palette: K) throws -> SKColor? {
        let base = try c.decodeIfPresent([CGFloat].self, forKey: color).map {
            SKColor(red: $0[0], green: $0[1], blue: $0[2], alpha: $0.count > 3 ? $0[3] : 1)
        }
        if let key = try c.decodeIfPresent(String.self, forKey: palette) {
            return Skin.color(key, base ?? .white)
        }
        return base
    }
}
