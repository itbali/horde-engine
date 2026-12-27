import XCTest
import SpriteKit
import CoreText
@testable import HordeEngine

/// Слой оформления (Sources/Skin): движок не знает, откуда картинки, звуки, шрифты и цвета.
/// Тесты не полагаются на то, какой скин у текущего запуска: весь набор гоняется и с `GAME_SKIN=night`
/// (тогда существующие тесты раскладки «влезает/читается» проверяют чужой шрифт)
final class SkinTests: XCTestCase {

    /// Базовый скин — ровно прежнее оформление: шрифты, серые, акцент заставки
    func testBaseSkinMatchesOriginalLook() {
        let base = Skin.base
        XCTAssertEqual(base.fonts.regular, "Menlo")
        XCTAssertEqual(base.fonts.bold, "Menlo-Bold")
        XCTAssertEqual(base.roots, ["assets"])
        for level in [0, 0.35, 0.7, 0.75, 1] as [CGFloat] {
            XCTAssertEqual(base.palette.ink(level, alpha: 0.6), SKColor(white: level, alpha: 0.6))
        }
        XCTAssertEqual(base.palette.accent, SKColor(red: 1, green: 0.85, blue: 0.35, alpha: 1))
        XCTAssertEqual(base.loading.minDuration, 2.2)
        XCTAssertTrue(base.palette.named.isEmpty)
    }

    /// Выбор скина: отладочный -skin, затем GameSkin из Info.plist; неподставленная переменная — база
    func testSkinSelection() {
        XCTAssertEqual(Skin.selectedID(arguments: ["app", "-skin", "night"], info: ["GameSkin": "base"]), "night")
        XCTAssertEqual(Skin.selectedID(arguments: ["app"], info: ["GameSkin": "night"]), "night")
        XCTAssertEqual(Skin.selectedID(arguments: ["app"], info: ["GameSkin": "$(GAME_SKIN)"]), "base")
        XCTAssertEqual(Skin.selectedID(arguments: ["app"], info: nil), "base")
        XCTAssertEqual(Skin.load(id: "no_such_skin").id, "base", "опечатка в имени скина не роняет игру")
    }

    /// Демо-скин night: свои шрифт, палитра и обложка; чего в скине нет — из базы
    func testNightSkinOverridesAndFallsBack() throws {
        let night = Skin.load(id: "night")
        XCTAssertEqual(night.id, "night", "в отладочной сборке все skins/* должны лежать в бандле")
        XCTAssertEqual(night.roots, ["skins/night", "assets"])
        XCTAssertEqual(night.fonts.regular, "Ark-Pixel-10px-Prop-latin-Regular")
        XCTAssertNotNil(UIFont(name: night.fonts.regular, size: 12), "шрифт из файла скина зарегистрирован")
        XCTAssertEqual(night.palette.named["dialog.gold"], SKColor(hex: "#7FE3FF"))
        XCTAssertNotEqual(night.palette.ink(0.5), SKColor(white: 0.5, alpha: 1), "серые тонируются")

        let cover = try XCTUnwrap(night.url("cover", ext: "webp"))
        XCTAssertTrue(cover.path.contains("/skins/night/"), "обложка — своя")
        let enemy = try XCTUnwrap(night.url(EnemyType.golden.art, ext: "webp", subdirectory: "enemies"))
        XCTAssertTrue(enemy.path.contains("/assets/enemies/"), "враг — из базы")
        // Звук и музыка: выстрел заменён файлом другого формата (wav вместо mp3), тема меню — своя
        let shot = try XCTUnwrap(night.url("shot", ext: "wav", subdirectory: "sfx"))
        XCTAssertTrue(shot.path.contains("/skins/night/"))
        let menu = try XCTUnwrap(night.url("menu_theme", ext: "mp3", subdirectory: "music"))
        XCTAssertTrue(menu.path.contains("/skins/night/"))
        let boss = try XCTUnwrap(night.url("boss_theme", ext: "mp3", subdirectory: "music"))
        XCTAssertTrue(boss.path.contains("/assets/music/"), "остальные треки — из базы")
    }

    /// Под скином текущего запуска звуки и музыка находятся через AssetStore и звук выстрела загружен
    /// (под GAME_SKIN=night — WAV скина, иначе MP3 базы)
    func testCurrentSkinAudioLoads() throws {
        let shot = try XCTUnwrap(AssetStore.sfxURL("shot"))
        XCTAssertTrue(SFXManager.shared.has(.shot))
        for track in [MusicManager.Track.menu, .game, .boss] { _ = AssetStore.musicURL(track.rawValue) }
        if Skin.current.id == "night" {
            XCTAssertEqual(shot.pathExtension, "wav")
            XCTAssertTrue(AssetStore.musicURL(MusicManager.Track.menu.rawValue).path.contains("/skins/night/"))
        }
    }

    /// Шрифты всех скинов есть в системе или зарегистрированы из файлов скина:
    /// SKLabelNode с неизвестным шрифтом молча рисует системным
    func testSkinFontsExist() {
        for id in skinIDs() + ["base"] {
            let skin = Skin.load(id: id)
            for name in [skin.fonts.regular, skin.fonts.bold] {
                guard let font = UIFont(name: name, size: 12) else {
                    XCTFail("скин \(id): шрифта \(name) нет"); continue
                }
                // Буквы всех языков игры (en, ru, es, de, pt): без них SpriteKit молча берёт системный шрифт
                let letters = Array("AZaz09ЖЁжёЙйЩщЫыñÑçÇãõÃÕäöüßÄÖÜáéíóúâêô%+·".utf16)
                var glyphs = [CGGlyph](repeating: 0, count: letters.count)
                XCTAssertTrue(CTFontGetGlyphsForCharacters(font as CTFont, letters, &glyphs, letters.count),
                              "скин \(id): в шрифте \(name) нет букв какого-то из языков игры")
            }
        }
    }

    /// Каждый файл скина подменяет существующий файл базы (имя с опечаткой никто не запросит — тихо не сработает).
    /// Исключения: skin.json, папка fonts/ (шрифты и их лицензии), en.json (у английского нет базовой таблицы)
    /// и новые картинки пакета другой игры, на которые ссылается его содержимое (иконка топора, свой зверь)
    func testSkinFilesOverrideExistingAssets() throws {
        let bundle = Bundle.main.bundleURL
        for id in skinIDs() {
            let root = bundle.appendingPathComponent("skins/" + id)
            let skin = Skin.load(id: id)
            XCTAssertEqual(skin.id, id, "skins/\(id) не загрузился (битый skin.json?)")
            let art: (files: Set<String>, folders: [String]) = PackTestSupport.hasContent(id)
                ? PackTestSupport.referencedArt(try PackTestSupport.load(id)) : ([], [])
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]))
            for case let url as URL in files where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false {
                let rel = String(url.path.dropFirst(root.path.count + 1))
                if rel == "skin.json" || rel == "i18n/en.json" || rel.hasPrefix("fonts/") { continue }
                if rel == "ui_icons/\(skin.damageNumbers.critIcon ?? Skin.DamageNumbers.defaultIcon).webp" { continue }
                if art.files.contains(rel) || art.folders.contains(where: { rel.hasPrefix($0 + "/") }) { continue }
                var base = bundle.appendingPathComponent("assets/" + rel)
                // Звук можно заменить файлом другого формата
                if rel.hasPrefix("sfx/"), !FileManager.default.fileExists(atPath: base.path) {
                    let other = url.pathExtension == "wav" ? "mp3" : "wav"
                    base = base.deletingPathExtension().appendingPathExtension(other)
                }
                XCTAssertTrue(FileManager.default.fileExists(atPath: base.path),
                              "skins/\(id)/\(rel): в assets/ нет такого файла — движок его не запросит")
            }
        }
    }

    /// Звезда крита названа в skin.json — картинка есть (иначе движок молча нарисует свою)
    func testCritIconExists() {
        for id in skinIDs() + ["base"] {
            let skin = Skin.load(id: id)
            guard let star = skin.damageNumbers.critIcon else { continue }
            XCTAssertNotNil(skin.url(star, ext: "webp", subdirectory: "ui_icons"), "скин \(id): нет ui_icons/\(star).webp")
        }
    }

    /// Строки скина ложатся поверх базового перевода по ключам, а не заменяют таблицу целиком
    func testSkinTranslationsMergeByKey() throws {
        let bundle = Bundle.main.bundleURL
        for id in skinIDs() {
            let dir = bundle.appendingPathComponent("skins/\(id)/i18n")
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            // Пакет другой игры приносит свои имена — их ключей в базовой таблице нет
            let own = PackTestSupport.hasContent(id) ? PackTestSupport.textKeys(try PackTestSupport.load(id)) : []
            for file in files where file.hasSuffix(".json") {
                let data = try Data(contentsOf: dir.appendingPathComponent(file))
                let table = try JSONDecoder().decode([String: String].self, from: data)
                XCTAssertFalse(table.isEmpty, "skins/\(id)/i18n/\(file) пустой")
                // Ключ — английский текст из кода; ключи-сироты значат опечатку
                if file != "en.json", let baseURL = Bundle.main.url(forResource: (file as NSString).deletingPathExtension,
                                                                    withExtension: "json", subdirectory: "assets/i18n") {
                    let base = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: baseURL))
                    for key in table.keys where !own.contains(key) {
                        XCTAssertNotNil(base[key], "skins/\(id)/i18n/\(file): ключа «\(key)» нет в базе")
                    }
                }
            }
        }
    }

    func testHexColors() {
        XCTAssertEqual(SKColor(hex: "#FF0000"), SKColor(red: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(SKColor(hex: "00FF0080"), SKColor(red: 0, green: 1, blue: 0, alpha: 128.0 / 255))
        XCTAssertNil(SKColor(hex: "#12345"))
        XCTAssertNil(SKColor(hex: "red"))
    }

    /// Граница движок ↔ оформление: к бандлу ходит только слой скина, шрифты не зашиты в код.
    /// Новая картинка или надпись мимо AssetStore/Skin — тест падает с именем файла
    func testNoBundleAccessOutsideSkinLayer() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let allowedBundle: Set<String> = ["Core/AssetStore.swift", "Skin/Skin.swift"]
        let files = try XCTUnwrap(FileManager.default.enumerator(atPath: sources.path))
        var checked = 0
        for case let rel as String in files where rel.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(rel), encoding: .utf8)
            checked += 1
            if !allowedBundle.contains(rel) {
                XCTAssertFalse(text.contains("Bundle.main.url"), "\(rel): файлы — только через AssetStore")
                XCTAssertFalse(text.contains("\"assets/"), "\(rel): путь в assets/ — только через AssetStore")
            }
            if !rel.hasPrefix("Skin/") {
                XCTAssertFalse(text.contains("\"Menlo"), "\(rel): шрифт — Skin.font / Skin.boldFont")
            }
        }
        XCTAssertGreaterThan(checked, 50, "исходники не нашлись: \(sources.path)")
    }

    private func skinIDs() -> [String] {
        let dir = Bundle.main.bundleURL.appendingPathComponent("skins")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }
}
