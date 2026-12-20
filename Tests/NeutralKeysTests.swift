import XCTest
@testable import HordeEngine

/// Строки интерфейса движка — с нейтральными ключами («enemies»): база движка (демо-игра) так и говорит — «враги» на всех
/// языках. Игра со своим словом (зомби, звери) перекрывает их в своём `i18n/en.json` и переводах (переименование 20.12.2026)
final class NeutralKeysTests: XCTestCase {
    func testBaseSaysEnemies() {
        let saved = Localization.choice
        defer { Localization.choice = saved }
        Localization.choice = .en
        XCTAssertEqual(L("Kill %d enemies"), "Kill %d enemies")
        XCTAssertEqual(L("GOLDEN ENEMY!"), "GOLDEN ENEMY!")
        XCTAssertEqual(L("Weapon: %@ · enemies of wave %d"), "Weapon: %@ · enemies of wave %d")
        Localization.choice = .ru
        XCTAssertEqual(L("Kill %d enemies"), "Убейте врагов: %d")
    }

    /// В переводах базы нет слова первой игры
    func testBaseTablesHaveNoFirstGameWord() throws {
        let dir = Bundle.main.bundleURL.appendingPathComponent("assets/i18n")
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".json") {
            let table = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent(file))) as? [String: String])
            for (key, value) in table {
                XCTAssertNil((key + " " + value).range(of: "зомб|zomb|zumb", options: [.regularExpression, .caseInsensitive]),
                             "\(file): «\(key)» → «\(value)»")
            }
        }
    }
}
