import SpriteKit
import XCTest
@testable import HordeEngine

/// Карточка оружия в Арсенале и карточка эволюции: у ближнего боя видно, как далеко он достаёт
class WeaponCardTests: XCTestCase {
    private var savedChoice: Language?
    private var savedProgress = ProgressionStore.data

    override func setUp() {
        super.setUp()
        savedChoice = Localization.choice
        savedProgress = ProgressionStore.data
    }

    override func tearDown() {
        Localization.choice = savedChoice
        ProgressionStore.data = savedProgress
        super.tearDown()
    }

    private struct Raw: Decodable {
        struct Weapon: Decodable { let id: String; let range: Double }
        let weapons: [Weapon]
    }

    /// Дальность на карточке — число из файла пакета, а не из мира, где всё крупнее
    func testRangeIsAsThePackWroteIt() throws {
        let raw = try JSONDecoder().decode(Raw.self, from: try XCTUnwrap(AssetStore.packData("weapons")))
        for weapon in raw.weapons {
            XCTAssertEqual(try XCTUnwrap(WeaponType(rawValue: weapon.id)).packRange, Int(weapon.range.rounded()), weapon.id)
        }
    }

    /// 5 языков, 3 экрана, купленное и нет: дуга и дальность на карточке, строки не заходят на цену и за край
    func testArmoryCardFits() throws {
        for lang in Language.allCases {
            Localization.choice = lang
            for owned in [true, false] {
                var data = ProgressionData()
                if owned { data.unlockedWeapons = WeaponType.armoryOrder.map(\.rawValue) }
                ProgressionStore.data = data
                for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                    let scene = ArmoryScene(size: size)
                    scene.didMove(to: SKView(frame: CGRect(origin: .zero, size: size)))
                    var cards: [SKNode] = []
                    scene.enumerateChildNodes(withName: "//*") { node, _ in
                        if node.children.contains(where: { ($0 as? SKSpriteNode)?.size.width == 383.5 }) { cards.append(node) }
                    }
                    XCTAssertEqual(cards.count, WeaponType.armoryOrder.count)
                    for (card, weapon) in zip(cards, WeaponType.armoryOrder) {
                        let place = "\(lang) \(size) \(weapon.rawValue) \(owned ? "куплено" : "в продаже")"
                        let back = try XCTUnwrap(card.children.first { ($0 as? SKSpriteNode)?.size.width == 383.5 } as? SKSpriteNode)
                        let stats = card.children.compactMap { $0 as? SKLabelNode }.filter { $0.text?.contains(": ") == true && $0.horizontalAlignmentMode == .left && $0.position.y > -15 }
                        XCTAssertEqual(stats.count, 2, place)
                        if let melee = weapon.def.melee {
                            let line = try XCTUnwrap(stats.last?.text)
                            XCTAssertTrue(line.contains("\(Int(melee.arc))°"), place)
                            XCTAssertTrue(line.hasSuffix(L("RANGE") + ": \(weapon.packRange)"), "\(place): \(line)")
                        }
                        for line in stats {
                            XCTAssertGreaterThanOrEqual(line.fontSize, 9, place)
                            XCTAssertLessThan(line.frame.maxX, back.size.width / 2 - 8, place)
                            // Рамка выбранного обнимает карточку целиком — это не помеха
                            for other in card.children where other !== line && other.calculateAccumulatedFrame().width < 380 {
                                XCTAssertFalse(line.frame.insetBy(dx: 0, dy: 1).intersects(other.calculateAccumulatedFrame().insetBy(dx: 0, dy: 1)),
                                               "\(place): «\(line.text ?? "")» на \((other as? SKLabelNode)?.text ?? "картинке")")
                            }
                        }
                    }
                }
            }
        }
    }

    private func blade(_ id: String, range: Int, about: String? = nil, melee: Bool = true) throws -> WeaponType {
        // Картинка — любая из пакета: у выдуманного оружия своей нет
        let json = """
        {"id": "\(id)", "name": "\(id)", "icon": "\(WeaponType.starting.iconName)", \(about.map { "\"about\": \"\($0)\"," } ?? "") \(melee ? #""melee": {"arc": 120},"# : "")
         "damage": 10, "fireMs": 500, "magazine": 1, "reload": 1, "range": \(range), "color": [1, 1, 1], "sound": "shot_heavy"}
        """
        return WeaponType(def: try JSONDecoder().decode(WeaponDef.self, from: Data(json.utf8)))
    }

    private func texts(_ node: SKNode) -> [String] {
        node.children.flatMap { [($0 as? SKLabelNode)?.text?.replacingOccurrences(of: "\u{A0}", with: " ")].compactMap { $0 } + texts($0) }
    }

    /// Эволюция бьёт заметно дальше — карточка говорит об этом рядом с уроном; своё описание пакета не трогаем
    func testEvolutionShowsLongerReach() throws {
        Localization.choice = .en
        let short = try blade("a", range: 100)
        XCTAssertNil(WeaponEvolution.rangeGain(.init(from: short, to: try blade("b", range: 104))), "почти не выросла")
        XCTAssertNil(WeaponEvolution.rangeGain(.init(from: short, to: try blade("b", range: 80))))
        XCTAssertNil(WeaponEvolution.rangeGain(.init(from: try blade("a", range: 800, melee: false), to: try blade("b", range: 900, melee: false))), "стрельба")
        let gain = try XCTUnwrap(WeaponEvolution.rangeGain(.init(from: short, to: try blade("b", range: 125))))
        XCTAssertEqual([gain.was, gain.now], [100, 125])

        let size = CGSize(width: 667, height: 375), perks = Array(RunPerk.allCases.prefix(2))
        for (about, shown) in [(nil, true), ("Hits everyone around", false)] as [(String?, Bool)] {
            let offer = WeaponEvolution.Offer(from: short, to: try blade("b", range: 125, about: about))
            let lines = texts(PerkChoiceOverlay(sceneSize: size, perks: perks, taken: [], evolution: offer)).joined(separator: " ")
            XCTAssertEqual(lines.contains("Range 100 → 125"), shown, lines)
        }
    }

    /// Урон и дальность вместе помещаются в карточку на всех языках. Кегль у ряда общий, и длинные описания
    /// усилений пакета могут ужать его сами — тогда строка дальности не должна ужимать его ещё сильнее
    func testEvolutionCardFits() throws {
        let perks = Array(RunPerk.allCases.prefix(2)), short = try blade("a", range: 100)
        let longer = WeaponEvolution.Offer(from: short, to: try blade("b", range: 125))
        let same = WeaponEvolution.Offer(from: short, to: try blade("b", range: 100))
        let tools = PerkTool.allCases.map { PerkChoiceOverlay.Tool(tool: $0, left: 1, cost: 50, enabled: true) }
        for (lang, tools) in Language.allCases.flatMap({ [($0, []), ($0, tools)] }) {
            Localization.choice = lang
            for size in [CGSize(width: 667, height: 375), CGSize(width: 844, height: 390), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                func labels(_ offer: WeaponEvolution.Offer) throws -> (area: CGRect, labels: [SKLabelNode]) {
                    let overlay = PerkChoiceOverlay(sceneSize: size, perks: perks, taken: [], evolution: offer, tools: tools)
                    let card = try XCTUnwrap(overlay.children.first { texts($0).contains { $0.contains("10 → 10") } }, "\(lang) \(size)")
                    let frame = try XCTUnwrap(card.children.first as? SKSpriteNode)
                    // 2 pt — отступ внутри рамки: в него заходят только знаки над заглавными (Ó) и под ними (Ç)
                    return (ChoiceCard.contentRect(frame.size).insetBy(dx: -0.5, dy: -2), card.children.compactMap { $0 as? SKLabelNode })
                }
                // В портрете окно увеличено: кегль — в точках экрана
                func smallest(_ labels: [SKLabelNode]) -> CGFloat {
                    (labels.map { $0.fontSize * $0.xScale }.min() ?? 0) * ScreenLayout.dialogScale(size)
                }
                let card = try labels(longer), before = try smallest(labels(same).labels)
                XCTAssertTrue(card.labels.contains { $0.text?.contains("125") == true }, "\(lang) \(size)")
                for label in card.labels {
                    XCTAssertTrue(card.area.contains(label.calculateAccumulatedFrame()), "\(lang) \(size) «\(label.text ?? "")»")
                }
                // 8,25 — немецкая строка «Reichweite 100 → 125» целиком в ширину карточки на самом узком телефоне
                XCTAssertGreaterThanOrEqual(smallest(card.labels), min(8.25, before), "\(lang) \(size) кнопок \(tools.count): без дальности \(before)")
            }
        }
    }
}
