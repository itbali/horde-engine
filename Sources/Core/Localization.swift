import SpriteKit

/// Языки игры: английский (исходный текст), русский, испанский, немецкий, португальский (Бразилия).
/// Ключ перевода — сам английский текст: `L(<английский текст>)`. Таблицы — `assets/i18n/<язык>.json`
/// («английский текст → перевод»); нет строки в таблице — показывается английский.
/// Проверка таблиц: `python3 scripts/i18n/check.py` (все ключи из кода есть во всех языках,
/// одинаковые %d/%@, длина в пределах бюджета).
enum Language: String, CaseIterable {
    case en, ru, es, de, pt

    /// Название языка на нём самом — так его ищут в списке
    var nativeName: String {
        switch self {
        case .en: return "ENGLISH"
        case .ru: return "РУССКИЙ"
        case .es: return "ESPAÑOL"
        case .de: return "DEUTSCH"
        case .pt: return "PORTUGUÊS"
        }
    }
}

enum Localization {
    private static let defaultsKey = "settings_language"

    /// Выбор игрока: nil — автоматически, по языкам системы
    static var choice: Language? {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(Language.init(rawValue:)) }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: defaultsKey)
            reload()
        }
    }

    /// Язык системы: первый из списка предпочтительных, который есть в игре, иначе английский
    /// («pt-PT», «es-MX», «de-AT» → pt, es, de)
    static var systemLanguage: Language {
        for code in Locale.preferredLanguages {
            let base = String(code.prefix(while: { $0 != "-" && $0 != "_" })).lowercased()
            if let language = Language(rawValue: base) { return language }
        }
        return .en
    }

    private(set) static var current: Language = resolve()
    private static var table: [String: String] = load(current)

    private static func resolve() -> Language {
        #if DEBUG
        // `-demoLang ru` — язык для проверок, сохранённый выбор не трогается
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoLang"), i + 1 < args.count {
            if args[i + 1] == "xx" { pseudo = true; return .en }
            if let language = Language(rawValue: args[i + 1]) { return language }
        }
        #endif
        return choice ?? systemLanguage
    }

    /// Таблица языка: базовая, поверх — строки скина (`skins/<id>/i18n/<язык>.json`, можно только часть ключей).
    /// У английского базовой таблицы нет (ключ и есть текст), но скин может переименовать и английские строки
    private static func load(_ language: Language) -> [String: String] {
        AssetStore.dataLayers(subdirectory: "i18n", language.rawValue, ext: "json").reduce(into: [:]) { table, data in
            guard let layer = try? JSONDecoder().decode([String: String].self, from: data) else { return }
            table.merge(layer) { _, skin in skin }
        }
    }

    static func reload() {
        current = resolve()
        table = load(current)
    }

    #if DEBUG
    /// Псевдоязык `-demoLang xx`: каждая переведённая строка в скобках — видно, что осталось без L()
    private static var pseudo = false
    #endif

    static func translate(_ key: String) -> String {
        let value = table[key] ?? key  // первое обращение к таблице определяет язык (и псевдоязык)
        #if DEBUG
        if pseudo { return "[" + key + "]" }
        #endif
        return value
    }
}

/// Перевод строки интерфейса. Ключ — английский текст как есть.
func L(_ key: String) -> String { Localization.translate(key) }

/// Перевод с подстановкой: `L(<ключ с %d>, 12)`. В переводе те же спецификаторы в том же порядке
/// (или с номерами: `%2$@ %1$d`).
func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: Localization.translate(key), locale: Locale(identifier: Localization.current.rawValue), arguments: args)
}

extension SKLabelNode {
    /// Уменьшить шрифт, если надпись шире `width` (переводы длиннее английского), но не мельче `minScale`
    /// от исходного размера. Звать после установки текста и шрифта.
    func fit(width: CGFloat, minScale: CGFloat = 0.6) {
        let base = fontSize
        var size = base
        while frame.width > width, size > base * minScale {
            size -= 0.5
            fontSize = size
        }
    }
}
