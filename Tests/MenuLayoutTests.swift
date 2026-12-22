import XCTest
@testable import HordeEngine

/// Раскладка меню из данных (`assets/main_menu/layout.json`) ставит элементы меню первой игры туда же, где их ставил
/// прежний код MenuScene (формулы ниже — дословно оттуда, до переезда в данные 20.12.2026)
final class MenuLayoutTests: XCTestCase {

    private func old(_ id: String, iPad: Bool, bg: CGRect, scene: CGSize) -> CGPoint? {
        func point(_ f: CGPoint) -> CGPoint { CGPoint(x: bg.minX + f.x * bg.width, y: bg.maxY - f.y * bg.height) }
        let art: [String: CGPoint]
        if iPad {
            func at(_ id: String) -> CGPoint {
                CGPoint(x: ((id == "quick_play" || id == "new_game") ? 480 : 580) / 765.0,
                        y: ((id == "quick_play" || id == "armory") ? 226 : 318) / 1024.0)
            }
            art = Dictionary(uniqueKeysWithValues: ["quick_play", "armory", "new_game", "settings"].map { ($0, at($0)) })
        } else {
            art = ["quick_play": CGPoint(x: 0.6424, y: 0.5098), "armory": CGPoint(x: 0.7446, y: 0.5100),
                   "new_game": CGPoint(x: 0.6429, y: 0.7333), "settings": CGPoint(x: 0.7450, y: 0.7342)]
        }
        if let f = art[id] { return point(f) }
        if id == "best" { return point(iPad ? CGPoint(x: 530.0 / 765, y: 382.0 / 1024) : CGPoint(x: 0.6936, y: 0.8988)) }
        let base = iPad ? CGPoint(x: scene.width / 2 - 82, y: point(CGPoint(x: 0, y: 430.0 / 1024)).y - 30)
                        : CGPoint(x: 96, y: 76)
        switch id {
        case "records": return base
        case "daily": return CGPoint(x: base.x + 162, y: base.y)
        case "tasks": return CGPoint(x: base.x, y: base.y - 44)
        case "collection": return CGPoint(x: base.x + 162, y: base.y - 44)
        case "sandbox": return CGPoint(x: base.x, y: base.y + 44)
        case "weekly_run": return CGPoint(x: base.x + 162, y: base.y + 44)
        default: return nil
        }
    }

    func testBaseLayoutMatchesOldCode() throws {
        let data = try XCTUnwrap(Bundle.main.url(forResource: "layout", withExtension: "json",
                                                 subdirectory: "assets/main_menu").flatMap { try? Data(contentsOf: $0) })
        let layout = try JSONDecoder().decode(MenuLayout.self, from: data)
        // Фон шире экрана (обрезан по бокам) и выше (обрезан сверху и снизу) — оба случая aspect fill
        let cases: [(Bool, CGSize, CGRect)] = [
            (false, CGSize(width: 932, height: 430), CGRect(x: 0, y: -20, width: 932, height: 470)),
            (false, CGSize(width: 667, height: 375), CGRect(x: -40, y: 0, width: 747, height: 375)),
            (true, CGSize(width: 834, height: 1194), CGRect(x: -27, y: 0, width: 888, height: 1194)),
        ]
        for (iPad, scene, bg) in cases {
            let screen = layout.screen(pad: iPad)
            XCTAssertEqual(screen.background, iPad ? "background_ipad" : "background")
            XCTAssertEqual(Set(screen.elements.map(\.id)),
                           ["quick_play", "armory", "new_game", "settings", "best", "records", "daily", "tasks",
                            "collection", "sandbox", "weekly_run"])
            for element in screen.elements {
                let expected = try XCTUnwrap(old(element.id, iPad: iPad, bg: bg, scene: scene), element.id)
                let got = element.position(background: bg, scene: scene)
                XCTAssertEqual(got.x, expected.x, accuracy: 1e-9, "\(element.id) iPad=\(iPad)")
                XCTAssertEqual(got.y, expected.y, accuracy: 1e-9, "\(element.id) iPad=\(iPad)")
            }
            XCTAssertTrue(screen.elements.first { $0.id == "sandbox" }?.debugOnly == true)
        }
    }

    /// Раскладка текущего скина читается, и без чего игра не играется, есть на обоих экранах: в бой, сарай,
    /// настройки (остальное скин может убрать)
    func testCurrentSkinLayoutComplete() {
        let layout = MenuLayout.current
        for pad in [false, true] {
            let actions = Set(layout.screen(pad: pad).elements.filter { !$0.hidden }.map(\.action))
            for action in [MenuLayout.Action.quickPlay, .armory, .settings] {
                XCTAssertTrue(actions.contains(action), "нет \(action) (pad=\(pad))")
            }
        }
    }
}
