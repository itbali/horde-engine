import XCTest
@testable import HordeEngine

/// Движок не знает игр на нём: в коде (`Sources`) нет слова «zombie» — имён первой игры на движке
/// (переименования 20.12.2026 — `docs/RENAMES.md`). Исключения — точные строки ниже: ключи, которые лежат
/// в сохранениях игроков первой игры и потому не меняются. Новое исключение — сюда и в `docs/RENAMES.md`.
final class EngineNamesTests: XCTestCase {
    /// Строка кода (без отступа) → файл
    static let exceptions: [String: String] = [
        // ProgressionData: убийства по видам для бестиария — ключ JSON сохранения
        #"case enemyKills = "zombieKills""#: "Core/ProgressionStore.swift",
        // WeeklyTasks.Kind: raw-значение — ключ прогресса недельного задания в сохранении (и `kind` в rules.json)
        #"case killEnemies = "killZombies""#: "Core/Meta.swift",
    ]

    private static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    }

    func testNoFirstGameNamesInSources() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "не нашлись исходники: \(Self.sources.path)")
        var found: [String] = [], used = Set<String>()
        for file in files {
            let rel = String(file.path.dropFirst(Self.sources.path.count + 1))
            for (n, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated()
                where line.range(of: "zombie", options: .caseInsensitive) != nil {
                let code = line.trimmingCharacters(in: .whitespaces)
                if Self.exceptions[code] == rel { used.insert(code) } else { found.append("\(rel):\(n + 1): \(code)") }
            }
        }
        XCTAssertEqual(found, [], "имя первой игры в коде движка — переименовать (docs/RENAMES.md) или внести в исключения")
        XCTAssertEqual(used, Set(Self.exceptions.keys), "исключение больше не нужно — убрать из списка")
    }

    /// Окно переезда 2.0.1 → 2.1 — только у игры, которая его включила: у базового скина движка его нет
    func testLegacyNoticeIsOffByDefault() {
        XCTAssertFalse(Skin.base.legacyNotice)
        XCTAssertFalse(Skin.load(id: "base").legacyNotice)
    }
}
