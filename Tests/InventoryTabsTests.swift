import SpriteKit
import XCTest
@testable import HordeEngine

/// Вкладки инвентаря «Герой и баффы» и «Сеты»: что добирает сет, что видно и читается ли на пяти языках
final class InventoryTabsTests: XCTestCase {
    private var inventory = InventoryData()
    private var progress = ProgressionData()

    override func setUp() {
        super.setUp()
        inventory = InventoryStore.data
        progress = ProgressionStore.data
    }

    override func tearDown() {
        InventoryStore.data = inventory
        ProgressionStore.data = progress
        super.tearDown()
    }

    private func pieces(_ set: EquipmentSetDef) -> [GameItem] {
        Collection.pieces(of: set.id).compactMap(ItemTemplate.named).map { ItemGenerator.make(from: $0, modifier: 1) }
    }

    /// Надето две вещи первого сета, в рюкзаке — остальные, дубль надетой и вещь другого сета
    private func fill() -> (set: EquipmentSetDef, worn: [GameItem], spare: [GameItem], double: GameItem, other: GameItem) {
        let set = EquipmentSets.all[0], all = pieces(set)
        let double = pieces(set)[0], other = pieces(EquipmentSets.all[1])[0]
        var data = InventoryData()
        for item in all.prefix(2) { data.equipment[item.type] = item }
        data.backpack = Array(all.dropFirst(2)) + [double, other]
        InventoryStore.data = data
        return (set, Array(all.prefix(2)), Array(all.dropFirst(2)), double, other)
    }

    func testSparesCompleteWornSet() {
        let f = fill(), data = InventoryStore.data
        XCTAssertEqual(Set(EquipmentSets.spares(of: f.set.id, equipment: data.equipment, backpack: data.backpack).map(\.id)),
                       Set(f.spare.map(\.id)), "дубль надетой вещи сет не добирает")
        for item in f.spare { XCTAssertEqual(EquipmentSets.wornCount(completedBy: item, equipment: data.equipment), 2) }
        XCTAssertNil(EquipmentSets.wornCount(completedBy: f.double, equipment: data.equipment), "слот этим сетом уже занят")
        XCTAssertNil(EquipmentSets.wornCount(completedBy: f.other, equipment: data.equipment), "от этого сета ничего не надето")
    }

    /// На слот — лучшая из лежащих
    func testSparesTakeBestPiece() {
        let template = ItemTemplate.named(Collection.pieces(of: EquipmentSets.all[0].id)[0])!
        let weak = ItemGenerator.make(from: template, modifier: 0.8), strong = ItemGenerator.make(from: template, modifier: 1.2)
        for backpack in [[weak, strong], [strong, weak]] {
            XCTAssertEqual(EquipmentSets.spares(of: template.set!, equipment: [:], backpack: backpack).map(\.id), [strong.id])
        }
    }

    func testWearSetButton() {
        let f = fill()
        let tab = SetsTabNode(playerClass: nil, onItem: { _, _ in }, onWear: { set in
            let data = InventoryStore.data
            for item in EquipmentSets.spares(of: set, equipment: data.equipment, backpack: data.backpack) { InventoryStore.equip(item.id) }
        })
        // Первый ряд: гнёзда вещей (все четыре есть), затем «Надеть сет»
        tab.regions[f.worn.count + f.spare.count].action()
        XCTAssertEqual(EquipmentSets.pieceCounts(equipped: InventoryStore.equipped)[f.set.id], f.worn.count + f.spare.count)
        XCTAssertEqual(Set(InventoryStore.data.backpack.map(\.id)), [f.double.id, f.other.id], "ничего не пропало")
    }

    /// Баффы, клич и вражеский статус попадают в список с оставшимся временем; баффы — раньше вреда
    func testHeroEffects() {
        let player = PlayerEntity(playerClass: nil)
        XCTAssertTrue(player.heroEffects.isEmpty)
        for buff in PlayerBuff.allCases { player.grant(buff, duration: 10) }
        player.shoutRemaining = 4
        player.statuses.apply(.poison, duration: 3)
        let effects = player.heroEffects
        XCTAssertEqual(effects.count, PlayerBuff.allCases.count + 2)
        XCTAssertTrue(effects.last!.harmful)
        XCTAssertEqual(effects.last!.remaining, 3, accuracy: 0.01)
        XCTAssertFalse(effects.dropLast().contains { $0.harmful || $0.title.contains(":") })
    }

    /// Характеристики в инвентаре — с усилениями забега (их даёт сцена), а не голая сборка
    func testStatsComeFromRun() {
        InventoryStore.data = InventoryData()
        let overlay = InventoryOverlay(sceneSize: CGSize(width: 932, height: 430), playerClass: nil, stats: { _ in
            var s = PlayerStats()
            s.maxHP = 4321
            return s
        })
        var found = false
        overlay.enumerateChildNodes(withName: "//*") { node, _ in
            if (node as? SKLabelNode)?.text?.contains("4321") == true { found = true }
        }
        XCTAssertTrue(found)
    }

    /// Навыки под манекеном целиком на экране любой высоты, не на слотах и не на характеристиках
    func testSkillsStayOnScreen() {
        InventoryStore.data = InventoryData()
        let ids = SkillDef.all.prefix(4).map(\.id)
        for size in [CGSize(width: 812, height: 375), CGSize(width: 844, height: 390), CGSize(width: 874, height: 402),
                     CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
            for count in 1...ids.count {
                ProgressionStore.data.skillLoadout = Array(ids.prefix(count))
                let overlay = InventoryOverlay(sceneSize: size, playerClass: nil)
                var boxes: [CGRect] = [], stats: [CGRect] = []
                overlay.enumerateChildNodes(withName: "//*") { node, _ in
                    if node.name == "skill" { boxes.append(CGRect(x: node.position.x - 17, y: node.position.y - 17, width: 34, height: 34)) }
                    if let label = node as? SKLabelNode, label.parent?.parent === overlay, label.text?.contains(": ") == true { stats.append(label.frame) }
                }
                XCTAssertEqual(boxes.count, count, "\(size)")
                XCTAssertGreaterThanOrEqual(stats.count, 8, "\(size)")
                let height = size.height / overlay.yScale, width = size.width / overlay.xScale
                let screen = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
                // Слоты на манекене (центры — `InventoryOverlay.Layout`), 52 pt
                let slots = [(200, 80), (200, 141), (112, 189), (288, 189), (200, 245)].map {
                    CGRect(x: CGFloat($0.0) - 466 - 26, y: height / 2 - CGFloat($0.1) - 26, width: 52, height: 52)
                }
                for (i, box) in boxes.enumerated() {
                    XCTAssertTrue(screen.contains(box), "\(size): навык за краем \(box)")
                    for other in slots + stats + boxes.dropFirst(i + 1) {
                        XCTAssertFalse(box.intersects(other), "\(size): навык \(box) налезает на \(other)")
                    }
                }
            }
        }
    }

    /// Обе вкладки и кнопки вкладок на пяти языках: не мельче 8,5 pt, ничего не шире списка, подписи не налезают
    func testTabsReadable() {
        let language = Localization.choice
        defer { Localization.choice = language }
        let effects = PlayerEntity(playerClass: nil)
        for buff in PlayerBuff.allCases { effects.grant(buff, duration: 20) }
        effects.shoutRemaining = 10
        for kind in StatusKind.allCases { effects.statuses.apply(kind, duration: 3) }
        for lang in Language.allCases {
            Localization.choice = lang
            for cls in PlayerClass.allCases {
                var data = ProgressionData()
                data.selectedClass = cls.rawValue
                data.classKills = [cls.rawValue: 1_000_000]
                data.maxWaveReached = 200
                for spec in ClassSpecs.all where spec.classID == cls.rawValue { data.specChoices[ClassSpecs.storageKey(for: spec)] = spec.id }
                ProgressionStore.data = data
                // По вещи каждого сета в рюкзаке, первый сет надет
                var gear = InventoryData()
                for item in pieces(EquipmentSets.all[0]).prefix(2) { gear.equipment[item.type] = item }
                gear.backpack = EquipmentSets.all.map { pieces($0).last! }
                InventoryStore.data = gear

                check(HeroTabNode(playerClass: cls, effects: effects.heroEffects, perks: RunPerk.allCases + RunPerk.allCases), "\(lang) \(cls.rawValue) герой")
                check(SetsTabNode(playerClass: cls, onItem: { _, _ in }, onWear: { _ in }), "\(lang) \(cls.rawValue) сеты")
                for tab in InventoryOverlay.Tab.allCases {
                    let overlay = InventoryOverlay(sceneSize: CGSize(width: 844, height: 390), playerClass: cls, tab: tab,
                                                   effects: effects.heroEffects)
                    var buttons: [SKLabelNode] = []
                    overlay.enumerateChildNodes(withName: "//tab") { node, _ in
                        if let label = (node as? GameButton)?.label { buttons.append(label) }
                    }
                    XCTAssertEqual(buttons.count, 3)
                    for label in buttons { XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 8.5, "\(lang) вкладка «\(label.text ?? "")»") }
                }
            }
        }
    }

    private func check(_ list: InventoryListNode, _ name: String) {
        let labels = list.children.compactMap { $0 as? SKLabelNode }
        XCTAssertFalse(labels.isEmpty, name)
        for label in labels {
            let text = "\(name): «\(label.text ?? "")»"
            XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 8.5, text)
            XCTAssertGreaterThanOrEqual(label.frame.minX, -1, text)
            XCTAssertLessThanOrEqual(label.frame.maxX, InventoryListNode.width + 1, text)
            XCTAssertGreaterThanOrEqual(label.frame.midY, -list.height, text)
        }
        // Рамка подписи выше букв — сравниваем строки по центрам
        for (i, a) in labels.enumerated() {
            for b in labels.dropFirst(i + 1) where abs(a.frame.midY - b.frame.midY) < 9 {
                XCTAssertFalse(a.frame.minX < b.frame.maxX - 1 && b.frame.minX < a.frame.maxX - 1,
                               "\(name): «\(a.text ?? "")» и «\(b.text ?? "")» налезают")
            }
        }
    }
}
