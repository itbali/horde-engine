import SpriteKit

/// Категории ассетов = подпапки внутри bundle-каталога `assets/`.
enum AssetCategory: String {
    case abilities, backgrounds, buffs, classes, hud, items
    case obstacles, props, skills, support, weapons, enemies
    /// Задачи, гости и тайники волны (`encounters.json`)
    case encounters
    /// Спутники героя (`companions.json`)
    case companions
    /// Фон и кнопки главного меню и оружейной (из 2.0.1)
    case mainMenu = "main_menu"
    /// Файлы в корне assets/ (player.webp, player_damage.webp)
    case root = ""
}

/// Загрузка и кэширование текстур из .webp.
/// Assets.xcassets не принимает .webp, поэтому ассеты лежат folder reference'ом,
/// а декодирование делает UIImage (WebP поддерживается системой с iOS 14).
///
/// Единственная дверь к файлам оформления: каждый файл ищется по корням текущего скина
/// (`Skin.current.roots`: `skins/<id>/…`, затем `assets/…`). Мимо AssetStore к бандлу не ходить —
/// это проверяет `SkinTests.testNoBundleAccessOutsideSkinLayer`.
enum AssetStore {
    private static var cache: [String: SKTexture] = [:]

    /// Замер подвисаний (`-demoHitchLog`, PerfLog): сколько файлов и мс чтения с диска с последнего сброса
    static var loadsSinceReset = 0
    static var loadMsSinceReset: Double = 0
    static var loadedNames: [String] = []

    /// Чтение webp с диска с замером (DEBUG)
    private static func loadImage(_ url: URL) -> UIImage? {
        let t0 = CACurrentMediaTime()
        defer {
            loadsSinceReset += 1; loadMsSinceReset += (CACurrentMediaTime() - t0) * 1000
            loadedNames.append(url.deletingPathExtension().pathComponents.suffix(2).joined(separator: "/"))
        }
        return UIImage(contentsOfFile: url.path)
    }

    /// Текстура по категории и имени файла без расширения.
    /// Отсутствующий файл — ошибка контента, падаем сразу и громко.
    static func texture(_ category: AssetCategory, _ name: String) -> SKTexture {
        let key = "\(category.rawValue)/\(name)"
        if let cached = cache[key] { return cached }

        guard
            let url = Skin.current.url(name, ext: "webp", subdirectory: category.rawValue),
            let image = loadImage(url)
        else {
            fatalError("Ассет не найден: \(key).webp (скин \(Skin.current.id))")
        }

        let texture = SKTexture(image: image)
        cache[key] = texture
        return texture
    }

    /// Текстура из произвольной подпапки assets/ (кадры персонажей лежат по папкам скинов).
    /// nil, если файла нет: набор кадров необязателен, у персонажа есть запасной вид.
    static func optionalTexture(subdirectory: String, _ name: String) -> SKTexture? {
        let key = "\(subdirectory)/\(name)"
        if let cached = cache[key] { return cached }
        guard
            let url = Skin.current.url(name, ext: "webp", subdirectory: subdirectory),
            let image = loadImage(url)
        else { return nil }
        let texture = SKTexture(image: image)
        cache[key] = texture
        return texture
    }

    /// Картинка для рисования вне SpriteKit (карточка «Поделиться»); nil — файла нет
    static func image(subdirectory: String, _ name: String) -> UIImage? {
        Skin.current.url(name, ext: "webp", subdirectory: subdirectory).flatMap(loadImage)
    }

    /// Есть ли текстура в кэше (ключ — «подпапка/имя», как у optionalTexture)
    static func isCached(_ key: String) -> Bool { cache[key] != nil }

    /// Положить текстуру, подготовленную в фоне (Prewarm); уже загруженную не трогаем
    static func store(_ key: String, _ texture: SKTexture) {
        if cache[key] == nil { cache[key] = texture }
    }

    /// URL текстуры без загрузки (фоновый прогрев Prewarm)
    static func textureURL(subdirectory: String, _ name: String) -> URL? {
        Skin.current.url(name, ext: "webp", subdirectory: subdirectory)
    }

    /// Имена вложенных папок `subdirectory` во всех корнях скина (наборы эффектов)
    static func folderNames(_ subdirectory: String) -> [String] {
        let names = Skin.current.directories(subdirectory).flatMap {
            (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []
        }
        return Set(names.filter { !$0.hasPrefix(".") }).sorted()
    }

    /// Сырые данные файла из подпапки assets/ (meta.json наборов кадров)
    static func data(subdirectory: String, _ name: String, ext: String) -> Data? {
        guard let url = Skin.current.url(name, ext: ext, subdirectory: subdirectory) else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    /// Файл пакета игры (`content/<name>.json`). Пакет берётся целиком из первого корня скина, где есть папка
    /// `content`: у игры со своим пакетом недостающий файл — ошибка пакета, а не тихо файл базовой игры движка
    static func packData(_ name: String, bundle: Bundle = .main) -> Data? {
        guard let root = Skin.current.roots.first(where: { Skin.folder($0 + "/content", in: bundle) != nil }) else { return nil }
        return bundle.url(forResource: name, withExtension: "json", subdirectory: root + "/content")
            .flatMap { try? Data(contentsOf: $0) }
    }

    /// Тот же файл во всех корнях скина, от базы к скину (переводы: скин переопределяет отдельные строки)
    static func dataLayers(subdirectory: String, _ name: String, ext: String) -> [Data] {
        Skin.current.roots.reversed().compactMap { root in
            Bundle.main.url(forResource: name, withExtension: ext, subdirectory: root + "/" + subdirectory)
                .flatMap { try? Data(contentsOf: $0) }
        }
    }

    /// URL музыкального трека из assets/music.
    static func musicURL(_ name: String) -> URL {
        guard let url = Skin.current.url(name, ext: "mp3", subdirectory: "music") else {
            fatalError("Трек не найден: music/\(name).mp3 (скин \(Skin.current.id))")
        }
        return url
    }

    /// Слой музыки по накалу боя (`MusicManager`) — только из той же папки, что и сам трек: слои чужого трека
    /// поверх трека скина звучали бы кашей
    static func optionalMusicURL(_ name: String) -> URL? {
        guard let track = name.range(of: "_", options: .backwards).map({ String(name[..<$0.lowerBound]) }) else { return nil }
        let url = musicURL(track).deletingLastPathComponent().appendingPathComponent(name + ".mp3")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// URL звукового эффекта из assets/sfx (процедурные WAV, scripts/generate_sfx.py).
    /// nil — звука нет (необязательные: свои смерти боссов, пока не выбраны)
    static func sfxURL(_ name: String) -> URL? {
        // Процедурные WAV и звуки 2.0.1 (shot.mp3, рыки врагов и боссов)
        // Скин может заменить звук файлом любого из двух форматов: сначала оба формата в скине, потом в базе
        for root in Skin.current.roots {
            for ext in ["wav", "mp3"] {
                if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: root + "/sfx") { return url }
            }
        }
        return nil
    }

    /// Предзагрузка часто используемых текстур перед стартом забега.
    static func preload(_ textures: [SKTexture], completion: @escaping () -> Void) {
        SKTexture.preload(textures, withCompletionHandler: completion)
    }
}
