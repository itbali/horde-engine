import SpriteKit
import XCTest
@testable import HordeEngine

/// Фоны 17.12.2026 (Gemini → пиксельная сетка): у каждого биома забега и у каждой задачи дня свой
/// пиксельный фон (клетка в пиксель, до 512 px — плитка 800 pt без сглаживания). Бесшовность — по построению
/// (`scripts/sprites/backgrounds.py` ставит на края бывшую середину картинки), проверка тестом на перепады
/// не отличала шов от нарисованной линии (граница плиты на заводе) и сырые картинки Gemini пропускала
final class BackgroundTests: XCTestCase {
    private func url(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: "bg_\(name)", withExtension: "webp", subdirectory: "assets/backgrounds"),
                      "нет фона bg_\(name)")
    }

    private var runBiomes: [Biome] {
        Array(Set((1...105).map { Biome.forWave($0).name })).sorted().map { name in Biome.all.first { $0.name == name }! }
    }

    private var dailyBiomes: [Biome] {
        [DailyChallenge.Goal.survive(waves: 3), .kill(count: 50, seconds: 100), .elites(count: 5), .boss(.mechanic(.charge))].map(Biome.forDaily)
    }

    func testEveryMapHasPixelBackground() throws {
        XCTAssertEqual(runBiomes.count, Set(GameContent.current.biomes.waveOrder).count)
        XCTAssertEqual(Set(dailyBiomes.map(\.name)).count, 4, "у каждой задачи дня своя карта")
        for biome in runBiomes + dailyBiomes {
            let image = try XCTUnwrap(UIImage(contentsOfFile: try url(biome.name).path), biome.name)
            XCTAssertLessThanOrEqual(image.size.width, 512, "\(biome.name): не пиксельный фон — плитка будет 400 pt")
            XCTAssertEqual(image.size.width, image.size.height, biome.name)
            XCTAssertFalse(biome.obstacles.isEmpty, biome.name)
        }
    }

    /// Каждое препятствие и предмет декора всех карт есть в сборке (нет — игра падает на fatalError при спавне)
    func testEveryMapItemHasSprite() {
        for biome in Biome.all {
            for (items, folder) in [(biome.obstacles, "obstacles"), (biome.props, "props")] {
                for item in items {
                    let found = Bundle.main.url(forResource: item.name, withExtension: "webp", subdirectory: "assets/\(folder)")
                    XCTAssertNotNil(found, "\(biome.name): нет assets/\(folder)/\(item.name).webp")
                }
            }
        }
    }
}
