import SpriteKit
import CoreText

/// Оформление игры (скин) — всё, что можно заменить, не трогая правил игры: картинки, звуки, музыка,
/// тексты-переводы, шрифты, цвета интерфейса и заставка загрузки.
///
/// Движок (волны, враги, оружие, баланс, сохранения) обращается к файлам только по логическим именам
/// (`enemies/runner`, `sfx/shot`, `music/menu_theme`) через `AssetStore`, а тот ищет файл по корням скина:
/// сначала `skins/<id>/…`, потом базовые `assets/…`. Скину достаточно положить только то, что он меняет:
/// чего нет — берётся из базы. Как сделать свой скин — `skins/README.md`.
///
/// Скин выбирается один раз при запуске и не меняется: кэши текстур, звуков и шрифтов на это рассчитаны.
/// Порядок выбора: `-skin <id>` (только отладка) → ключ `GameSkin` в Info.plist (build setting `GAME_SKIN`)
/// → базовый.
struct Skin {
    /// Имя папки в `skins/`; у базового — `base`
    let id: String
    /// Папки бандла по порядку поиска файла
    let roots: [String]
    let fonts: Fonts
    let palette: Palette
    let loading: Loading
    /// Аналитика (`Telemetry`): игра включает её в `skin.json` → `analytics.enabled`; у базового скина — нет
    var analyticsEnabled = false
    /// Реклама (`Ads`): игра включает её в `skin.json` → `ads`; у базового скина — нет
    var ads = AdConfig()
    /// Окно игрокам прошлой версии (`LegacyNotice`: сохранение 2.0.1 без отметки 2.1 — «сбросить или продолжить»):
    /// только первая игра на движке (App Store, обновление 2.0.1 → 2.1) включает его в `skin.json` →
    /// `legacyNotice.enabled`; у базового скина и других игр — нет, при запуске ничего не проверяется
    var legacyNotice = false
    /// Оценка, «Поделиться», Game Center, напоминание, облако — только из своего `skin.json` (не наследуются от базы)
    var platform = PlatformConfig()
    /// Цифры урона над врагами (`DamageNumberPool`): `skin.json` → `damageNumbers`
    var damageNumbers = DamageNumbers()

    struct Fonts {
        /// Обычный текст (подписи, описания)
        var regular: String
        /// Заголовки, кнопки, цифры HUD
        var bold: String
    }

    /// Цвета интерфейса. Серые оттенки интерфейса — шкала «чернила»: 0 — `shadow`, 1 — `ink`.
    /// У базового скина это чёрный и белый, и `Skin.ink(0.7)` даёт ровно прежний `SKColor(white: 0.7)`;
    /// скин с кремовыми чернилами и тёмно-синей тенью тонирует весь интерфейс разом.
    struct Palette {
        var ink: SKColor
        var shadow: SKColor
        /// Акцент: советы на заставке, монеты, выделения
        var accent: SKColor
        /// Замены именованных цветов кода (`Skin.color("dialog.gold", …)`): ключ → цвет
        var named: [String: SKColor] = [:]
    }

    /// Заставка загрузки
    struct Loading {
        /// Обложка: имя файла в корне скина (`cover` → `cover.webp`)
        var cover: String
        var background: SKColor
        /// Минимальное время показа, с — чтобы успели прочитать совет
        var minDuration: TimeInterval
        /// Показывать ли случайный совет
        var showTips: Bool
        /// Советы (ключи перевода), из них показывается случайный; пусто — без совета
        var tips: [String] = []
    }

    // MARK: Базовый скин — умолчания движка (шрифты, цвета, заставка); поверх — `assets/skin.json`, если есть

    static let baseRoot = "assets"
    static let skinsRoot = "skins"

    static let base = Skin(
        id: "base",
        roots: [baseRoot],
        fonts: Fonts(regular: "Menlo", bold: "Menlo-Bold"),
        palette: Palette(ink: .white, shadow: .black, accent: SKColor(red: 1, green: 0.85, blue: 0.35, alpha: 1)),
        loading: Loading(cover: "cover", background: .black, minDuration: 2.2, showTips: true)
    )

    // MARK: Текущий скин

    /// Скин этого запуска
    static let current: Skin = load(id: selectedID())

    /// Выбранный id: отладочный аргумент, затем Info.plist, затем базовый
    static func selectedID(arguments: [String] = ProcessInfo.processInfo.arguments,
                           info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        #if DEBUG
        if let i = arguments.firstIndex(of: "-skin"), i + 1 < arguments.count { return arguments[i + 1] }
        #endif
        if let id = info?["GameSkin"] as? String, !id.isEmpty, !id.hasPrefix("$(") { return id }
        return base.id
    }

    /// Скин по id: умолчания движка, поверх — `assets/skin.json` (оформление базы: советы загрузки зомби-игры…),
    /// поверх — `skins/<id>/skin.json`. Нет папки скина — базовый
    /// (с предупреждением в лог: опечатка в GAME_SKIN не должна ронять игру у игрока).
    static func load(id: String, bundle: Bundle = .main) -> Skin {
        let configured = config(baseRoot, id: base.id, bundle: bundle).apply(to: base, id: base.id, roots: [baseRoot], bundle: bundle)
        guard id != base.id else { return configured }
        let root = skinsRoot + "/" + id
        guard Self.folder(root, in: bundle) != nil else {
            NSLog("Skin: папки %@ нет в бандле — базовый скин", root)
            return configured
        }
        return config(root, id: id, bundle: bundle).apply(to: configured, id: id, roots: [root, baseRoot], bundle: bundle)
    }

    /// `skin.json` в корне `root`; нет файла — пустой
    private static func config(_ root: String, id: String, bundle: Bundle) -> SkinConfig {
        guard let url = bundle.url(forResource: "skin", withExtension: "json", subdirectory: root) else { return SkinConfig() }
        do {
            return try JSONDecoder().decode(SkinConfig.self, from: Data(contentsOf: url))
        } catch {
            // Битый skin.json — ошибка автора скина: в отладке громко, у игрока — базовые значения
            assertionFailure("Skin \(id): skin.json не читается — \(error)")
            return SkinConfig()
        }
    }

    // MARK: Поиск файлов

    /// URL файла: первый корень, где он есть. `subdirectory` — папка внутри корня («enemies», «characters/hero»)
    func url(_ name: String, ext: String, subdirectory: String = "", bundle: Bundle = .main) -> URL? {
        for root in roots {
            let dir = subdirectory.isEmpty ? root : root + "/" + subdirectory
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: dir) { return url }
        }
        return nil
    }

    /// Все корни, где есть папка `subdirectory` (для перечисления содержимого: наборы эффектов)
    func directories(_ subdirectory: String, bundle: Bundle = .main) -> [URL] {
        roots.compactMap { Self.folder($0 + "/" + subdirectory, in: bundle) }
    }

    /// Папка бандла по пути «a/b/c» (url(forResource:) с косой чертой в имени не ищет)
    static func folder(_ path: String, in bundle: Bundle) -> URL? {
        let name = (path as NSString).lastPathComponent, parent = (path as NSString).deletingLastPathComponent
        return bundle.url(forResource: name, withExtension: nil, subdirectory: parent.isEmpty ? nil : parent)
    }

    // MARK: Короткие обращения для кода интерфейса

    /// Шрифт обычного текста
    static var font: String { current.fonts.regular }
    /// Шрифт заголовков и кнопок
    static var boldFont: String { current.fonts.bold }
    /// Шрифт по флагу (`bold ? "Menlo-Bold" : "Menlo"` в старом коде)
    static func font(bold: Bool) -> String { bold ? boldFont : font }

    /// Оттенок шкалы «чернил» (см. `Palette`): `level` 0…1 от тени к чернилам
    static func ink(_ level: CGFloat, alpha: CGFloat = 1) -> SKColor { current.palette.ink(level, alpha: alpha) }
    /// Цвет акцента скина
    static var accent: SKColor { current.palette.accent }

    /// Именованный цвет: значение из `palette.colors` скина, если задано, иначе базовое из кода.
    /// Так любой цвет можно отдать скину, не меняя вид базовой игры: обернуть литерал и придумать ключ
    /// (список ключей — `skins/README.md`)
    static func color(_ key: String, _ base: SKColor) -> SKColor { current.palette.named[key] ?? base }
}

extension Skin.Palette {
    func ink(_ level: CGFloat, alpha: CGFloat = 1) -> SKColor {
        // Базовая палитра — ровно прежний серый, без пересчёта цветовых пространств
        if ink == .white, shadow == .black { return SKColor(white: level, alpha: alpha) }
        var a = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(0)), b = a
        shadow.getRed(&a.r, green: &a.g, blue: &a.b, alpha: &a.a)
        ink.getRed(&b.r, green: &b.g, blue: &b.b, alpha: &b.a)
        let t = max(0, min(1, level))
        return SKColor(red: a.r + (b.r - a.r) * t, green: a.g + (b.g - a.g) * t,
                       blue: a.b + (b.b - a.b) * t, alpha: alpha)
    }
}

// MARK: - skin.json

/// Файл `skins/<id>/skin.json`; любое поле можно опустить — останется базовое значение
struct SkinConfig: Decodable {
    struct Fonts: Decodable {
        var regular: String?
        var bold: String?
        /// Файлы шрифтов (.ttf/.otf) внутри папки скина — регистрируются при запуске
        var files: [String]?
    }
    struct Palette: Decodable {
        var ink: String?
        var shadow: String?
        var accent: String?
        /// Именованные цвета: `"dialog.gold": "#FFD64D"`
        var colors: [String: String]?
    }
    struct Loading: Decodable {
        var cover: String?
        var background: String?
        var minDuration: Double?
        var showTips: Bool?
        var tips: [String]?
    }
    var name: String?
    var fonts: Fonts?
    var palette: Palette?
    var loading: Loading?
    struct Analytics: Decodable {
        var enabled: Bool?
    }
    var analytics: Analytics?
    struct LegacyNotice: Decodable {
        var enabled: Bool?
    }
    var legacyNotice: LegacyNotice?
    var ads: AdConfig?
    /// Цвета — `#RRGGBB`, как в палитре; размеры — от 10 до 40
    struct DamageNumbers: Decodable {
        var color: String?
        var outline: String?
        var size: Double?
        var critColor: String?
        var critOutline: String?
        var critSize: Double?
        var critIcon: String?
        var critStar: String?
    }
    var damageNumbers: DamageNumbers?
    /// Поля `review`, `share`, `gameCenter`, `dailyReminder`, `cloudSave` — на верхнем уровне файла
    var platform = PlatformConfig()

    private enum CodingKeys: String, CodingKey { case name, fonts, palette, loading, analytics, legacyNotice, ads, damageNumbers }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        fonts = try c.decodeIfPresent(Fonts.self, forKey: .fonts)
        palette = try c.decodeIfPresent(Palette.self, forKey: .palette)
        loading = try c.decodeIfPresent(Loading.self, forKey: .loading)
        analytics = try c.decodeIfPresent(Analytics.self, forKey: .analytics)
        legacyNotice = try c.decodeIfPresent(LegacyNotice.self, forKey: .legacyNotice)
        ads = try c.decodeIfPresent(AdConfig.self, forKey: .ads)
        damageNumbers = try c.decodeIfPresent(DamageNumbers.self, forKey: .damageNumbers)
        platform = try PlatformConfig(from: decoder)
    }

    func apply(to base: Skin, id: String, roots: [String], bundle: Bundle) -> Skin {
        var fonts = base.fonts, palette = base.palette, loading = base.loading
        for file in self.fonts?.files ?? [] {
            // Путь в папке скина («fonts/X.ttf»): url(forResource:) с косой чертой в имени не ищет — URL напрямую
            let url = bundle.bundleURL.appendingPathComponent(roots[0] + "/" + file)
            if FileManager.default.fileExists(atPath: url.path) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            } else {
                assertionFailure("Skin \(id): нет файла шрифта \(file)")
            }
        }
        if let v = self.fonts?.regular { fonts.regular = v }
        if let v = self.fonts?.bold { fonts.bold = v }
        if let v = color(self.palette?.ink) { palette.ink = v }
        if let v = color(self.palette?.shadow) { palette.shadow = v }
        if let v = color(self.palette?.accent) { palette.accent = v }
        for (key, hex) in self.palette?.colors ?? [:] { palette.named[key] = color(hex) }
        if let v = self.loading?.cover { loading.cover = v }
        if let v = color(self.loading?.background) { loading.background = v }
        if let v = self.loading?.minDuration { loading.minDuration = v }
        if let v = self.loading?.showTips { loading.showTips = v }
        if let v = self.loading?.tips, !v.isEmpty { loading.tips = v }
        return Skin(id: id, roots: roots, fonts: fonts, palette: palette, loading: loading,
                    analyticsEnabled: analytics?.enabled ?? base.analyticsEnabled, ads: ads ?? base.ads,
                    legacyNotice: legacyNotice?.enabled ?? base.legacyNotice, platform: platform,
                    damageNumbers: damageNumbers(over: base.damageNumbers))
    }

    private func damageNumbers(over base: Skin.DamageNumbers) -> Skin.DamageNumbers {
        guard let own = damageNumbers else { return base }
        func size(_ value: Double?, _ base: CGFloat) -> CGFloat {
            guard let value else { return base }
            let range = Skin.DamageNumbers.sizes
            assert(range.contains(value), "skin.json: размер цифр урона \(value) — нужен от \(range.lowerBound) до \(range.upperBound)")
            return min(range.upperBound, max(range.lowerBound, value))
        }
        return Skin.DamageNumbers(
            color: color(own.color) ?? base.color, outline: color(own.outline) ?? base.outline, size: size(own.size, base.size),
            critColor: color(own.critColor) ?? base.critColor, critOutline: color(own.critOutline) ?? base.critOutline,
            critSize: size(own.critSize, base.critSize), critIcon: own.critIcon ?? base.critIcon, critStar: color(own.critStar) ?? base.critStar)
    }

    private func color(_ hex: String?) -> SKColor? {
        guard let hex else { return nil }
        let color = SKColor(hex: hex)
        assert(color != nil, "skin.json: цвет «\(hex)» — нужен #RRGGBB или #RRGGBBAA")
        return color
    }
}

extension SKColor {
    /// `#RRGGBB` или `#RRGGBBAA`
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let rgba = s.count == 6 ? (v << 8) | 0xFF : v
        self.init(red: CGFloat((rgba >> 24) & 0xFF) / 255, green: CGFloat((rgba >> 16) & 0xFF) / 255,
                  blue: CGFloat((rgba >> 8) & 0xFF) / 255, alpha: CGFloat(rgba & 0xFF) / 255)
    }
}
