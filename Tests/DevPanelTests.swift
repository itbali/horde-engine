import SpriteKit
import XCTest
@testable import HordeEngine

/// DEV-панель (18.12.2026): каждая вкладка помещается на экран iPhone и iPad, подписи читаемы,
/// кнопок столько же, сколько действий; выбор специализации и ключи выбора
final class DevPanelTests: XCTestCase {
    private var saved = ProgressionData()

    override func setUp() {
        super.setUp()
        saved = ProgressionStore.data
    }

    override func tearDown() {
        Sandbox.exit()
        Sandbox.resetSetup()
        ProgressionStore.data = saved
        super.tearDown()
    }

    func testEveryTabFits() {
        // Самые длинные вкладки: класс мины и стены с выбранной веткой (два навыка класса, шесть специализаций)
        var data = ProgressionData()
        let builder = PlayerClass.builder
        data.selectedClass = builder.rawValue
        data.classSelected = true
        let root = builder.roots()[1], branch = builder.branches(1)[1]
        data.specChoices = [ClassSpecs.storageKey(for: root): root.id, ClassSpecs.storageKey(for: branch): branch.id]
        data.skillLevels = ["trap_mine": 3]
        ProgressionStore.data = data
        // Вкладка полигона — и до входа, и в нём (другая первая строка)
        let sizes = [CGSize(width: 667, height: 375), CGSize(width: 852, height: 393), CGSize(width: 956, height: 440),
                     CGSize(width: 1194, height: 834), CGSize(width: 744, height: 1133)]
        for (index, size) in (sizes + [sizes[0]]).enumerated() {
            if index == sizes.count { Sandbox.enter() }
            let scene = GameScene(size: size, startWave: 25)
            for tab in DevPanelOverlay.Tab.allCases {
                let sections = scene.devSections(tab)
                let panel = DevPanelOverlay(sceneSize: size, tab: tab) { scene.devSections($0) }
                let buttons = panel.gridButtons
                let place = "\(tab) \(size)"
                XCTAssertEqual(buttons.count, sections.reduce(0) { $0 + $1.actions.count }, place)
                XCTAssertFalse(buttons.isEmpty, place)
                let half = panel.sceneSize.width / 2
                let tabsBottom = panel.top - 20 - 14
                let closeTop = panel.bottomY + 15
                for button in buttons {
                    let frame = CGRect(x: button.position.x - panel.buttonWidth / 2,
                                       y: button.position.y - DevPanelOverlay.buttonHeight / 2,
                                       width: panel.buttonWidth, height: DevPanelOverlay.buttonHeight)
                    let name = "\(place) «\(button.label?.text ?? "")»"
                    // Узкие холсты без выреза — до края 15 pt, iPhone с вырезом в альбомной — 60 pt
                    let margin: CGFloat = panel.sceneSize.width < 760 ? 15 : 60
                    XCTAssertGreaterThanOrEqual(frame.minX, -half + margin, "\(name) за левым краем")
                    XCTAssertLessThanOrEqual(frame.maxX, half - margin, "\(name) за правым краем")
                    XCTAssertLessThanOrEqual(frame.maxY, tabsBottom, "\(name) наезжает на вкладки")
                    XCTAssertGreaterThanOrEqual(frame.minY, closeTop + 2, "\(name) наезжает на CLOSE")
                    XCTAssertGreaterThanOrEqual(button.label?.fontSize ?? 0, 9, "\(name) мелко")
                }
                for (t, button) in panel.tabButtons {
                    XCTAssertGreaterThanOrEqual(button.label?.fontSize ?? 0, 9, "вкладка \(t) \(size)")
                }
            }
        }
    }

    /// Без класса во вкладке CLASS — только выбор класса (развилок и навыков нет)
    func testBuildTabWithoutClass() {
        var data = ProgressionData()
        data.selectedClass = nil
        data.classSelected = false
        ProgressionStore.data = data
        let scene = GameScene(size: CGSize(width: 667, height: 375), startWave: 3)
        let sections = scene.devSections(.build)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].actions.map(\.title), PlayerClass.allCases.map { $0.rawValue.uppercased() } + ["NO CLASS"])
    }

    /// Ключ выбора — тот же, что читает `ClassSpecs.chosen`: выбор из панели действует
    func testStorageKeyMatchesChosen() {
        var data = ProgressionData()
        for spec in ClassSpecs.all {
            data.specChoices = [:]
            if let parent = spec.parent.flatMap(ClassSpecs.named) {
                data.specChoices[ClassSpecs.storageKey(for: parent)] = parent.id
            }
            data.specChoices[ClassSpecs.storageKey(for: spec)] = spec.id
            XCTAssertEqual(ClassSpecs.chosen(spec.playerClass, tier: spec.tier, data), spec, spec.id)
        }
    }

    /// Пауза волны: новых врагов нет и волна не закрывается, пока пауза не снята
    func testWaveHold() {
        let waves = WaveSystem(startWave: 3)
        waves.debugHold = true
        let hero = PlayerEntity(playerClass: nil, weapon: .starting)
        let rect = CGRect(x: -300, y: -200, width: 600, height: 400)
        var completed = false
        waves.onWaveCompleted = { _, _ in completed = true }
        waves.skipSpawning()
        for _ in 0..<50 {
            XCTAssertTrue(waves.update(deltaTime: 0.5, aliveEnemies: 0, bossAlive: false, visibleRect: rect, target: hero).isEmpty)
        }
        XCTAssertFalse(completed)
        waves.debugHold = false
        _ = waves.update(deltaTime: 0.5, aliveEnemies: 0, bossAlive: false, visibleRect: rect, target: hero)
        XCTAssertTrue(completed)
    }
}
