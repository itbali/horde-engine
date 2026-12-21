import XCTest
@testable import HordeEngine

/// Комиксы пакета: разбор `story/story.json` и раскладка косых панелей
final class StoryTests: XCTestCase {
    func testDecode() throws {
        let json = #"{"finaleAfter": "stag", "scenes": {"intro": {"panels": [{"image": "intro_1", "caption": "Once upon a time"}, {"image": "intro_2"}]}, "empty": {"panels": []}}}"#
        let story = try JSONDecoder().decode(StoryContent.self, from: Data(json.utf8))
        XCTAssertEqual(story.finaleAfter, "stag")
        XCTAssertEqual(story.scene("intro")?.panels.count, 2)
        XCTAssertEqual(story.scene("intro")?.panels[0].caption, "Once upon a time")
        XCTAssertNil(story.scene("intro")?.panels[1].caption, "панель без подписи")
        XCTAssertNil(story.scene("empty"), "сцена без панелей не показывается")
        XCTAssertNil(story.scene("boss_x"))
    }

    func testLayoutInsidePage() {
        for count in 1...4 {
            let panels = ComicOverlay.layout(count: count)
            XCTAssertEqual(panels.count, count, "панелей \(count)")
            for poly in panels {
                XCTAssertGreaterThanOrEqual(poly.count, 3)
                for p in poly {
                    XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y), "точка панели внутри страницы: \(p)")
                }
            }
        }
    }

    func testInsetShrinksPanel() {
        let square = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)]
        let inner = ComicOverlay.inset(square, by: 5)
        for (a, b) in zip(square, inner) {
            XCTAssertLessThan(hypot(b.x - 50, b.y - 50), hypot(a.x - 50, a.y - 50), "поля между панелями")
        }
    }

    func testPageFitsScreen() {
        for size in [CGSize(width: 956, height: 440), CGSize(width: 667, height: 375), CGSize(width: 1366, height: 1024)] {
            let page = ComicOverlay.pageRect(size, insets: UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59))
            XCTAssertGreaterThan(page.minX, -size.width / 2)
            XCTAssertLessThan(page.maxX, size.width / 2)
            XCTAssertGreaterThan(page.minY, -size.height / 2)
            XCTAssertLessThan(page.maxY, size.height / 2)
        }
    }
}
