import SpriteKit
import XCTest
@testable import HordeEngine

/// «Рекорды»: при любом классе, языке и экране строки не выходят за край и не заходят под кнопки и друг на друга.
/// До 22.12.2026 лёжа с выбранным классом кнопка престижа и пояснение были за нижним краем телефона
final class RecordsLayoutTests: XCTestCase {
    private var saved = ProgressionStore.data
    private var history = RunHistory.stored

    override func setUp() {
        saved = ProgressionStore.data
        history = RunHistory.stored
    }

    override func tearDown() {
        ProgressionStore.data = saved
        RunHistory.debugRestore(history)
        Localization.choice = nil
    }

    func testNothingOverlapsOrLeavesScreen() {
        let run = RunRecord(date: Date(timeIntervalSince1970: 1_790_000_000), startWave: 100, endWave: 118, kills: 1234,
                            coins: 98765, seconds: 4000, bosses: 2, playerClass: nil, weapons: [], died: true, daily: false)
        var stored = history
        stored.runs = Array(repeating: run, count: 12)
        RunHistory.debugRestore(stored)
        let view = SKView()
        for language in Language.allCases {
            Localization.choice = language
            for playerClass in [nil] + PlayerClass.allCases.map(Optional.some) {
                for (wave, prestige) in [(5, 0), (120, 0), (120, 1)] {
                    ProgressionStore.data.selectedClass = playerClass?.rawValue
                    ProgressionStore.data.maxWaveReached = wave
                    ProgressionStore.data.prestige = prestige
                    for size in [CGSize(width: 932, height: 430), CGSize(width: 874, height: 402),
                                 CGSize(width: 667, height: 375),
                                 CGSize(width: 730, height: 390), // iPhone с вырезом за вычетом безопасных зон
                                 CGSize(width: 1210, height: 834),
                                 CGSize(width: 834, height: 1210)] {
                        let scene = RecordsScene(size: size)
                        scene.didMove(to: view)
                        check(scene, "\(language) \(playerClass?.rawValue ?? "-") w\(wave) p\(prestige) \(Int(size.width))×\(Int(size.height))")
                    }
                }
            }
        }
    }

    private func check(_ scene: RecordsScene, _ what: String) {
        let screen = CGRect(x: -scene.virtualSize.width / 2, y: -scene.virtualSize.height / 2,
                            width: scene.virtualSize.width, height: scene.virtualSize.height)
        let items: [(String, CGRect)] = scene.content.children.compactMap { node in
            if let l = node as? SKLabelNode { return (l.text ?? "", l.frame.insetBy(dx: 1, dy: 1)) }
            if let b = node as? GameButton { return ("кнопка \(b.name ?? "")", b.calculateAccumulatedFrame().insetBy(dx: 1, dy: 1)) }
            return nil
        }
        XCTAssertTrue(scene.content.children.contains { $0.name == "prestigeNote" }, what)
        for (i, a) in items.enumerated() {
            XCTAssertTrue(screen.contains(a.1), "\(what): за краем «\(a.0)» \(a.1)")
            for b in items[(i + 1)...] where a.1.intersects(b.1) { XCTFail("\(what): «\(a.0)» на «\(b.0)»") }
        }
    }
}
