import SpriteKit
import XCTest
@testable import HordeEngine

/// Рюкзак: замки и «новое» в сохранении, продажа не трогает закреплённое
final class InventoryTests: XCTestCase {
    private var saved = InventoryData()

    override func setUp() {
        super.setUp()
        saved = InventoryStore.data
    }

    override func tearDown() {
        InventoryStore.data = saved
        super.tearDown()
    }

    private func item(_ rarity: ItemRarity) -> GameItem {
        ItemGenerator.random(allowed: [rarity])
    }

    /// Сохранение до замков: вещи на месте, всё в рюкзаке — уже увиденное, замков нет
    func testOldSaveDecodes() throws {
        var old = InventoryData()
        old.backpack = [item(.common), item(.rare)]
        old.equipment[.helmet] = item(.magic)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "locked")
        json.removeValue(forKey: "seen")
        let decoded = try JSONDecoder().decode(InventoryData.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.backpack.map(\.id), old.backpack.map(\.id))
        XCTAssertEqual(decoded.equipment[.helmet]?.id, old.equipment[.helmet]?.id)
        XCTAssertEqual(decoded.seen, Set(old.backpack.map(\.id)))
        XCTAssertTrue(decoded.locked.isEmpty)
    }

    /// Закреплённая вещь не уходит ни по «Продать всё», ни кнопкой; сетовые «всё, кроме сетов» не трогает
    func testLockedAndSetItemsSurviveSellAll() {
        let common = item(.common), keep = item(.legendary), set = item(.set)
        var data = InventoryData()
        data.backpack = [common, keep, set]
        InventoryStore.data = data
        InventoryStore.toggleLock(keep.id)
        XCTAssertEqual(InventoryStore.sell(keep.id), 0)
        let coins = InventoryStore.sellAll(rarities: [.common, .magic, .rare, .legendary])
        XCTAssertEqual(coins, PlayerStatsBuilder.coinsWithGreed(common.value))
        XCTAssertEqual(Set(InventoryStore.data.backpack.map(\.id)), [keep.id, set.id])
    }

    /// Новое — пока инвентарь не закрыли; снятая с героя вещь новой не считается
    func testNewUntilSeen() {
        let fresh = item(.common), worn = item(.rare)
        var data = InventoryData()
        data.backpack = [fresh]
        data.equipment[worn.type] = worn
        InventoryStore.data = data
        XCTAssertTrue(InventoryStore.isNew(fresh.id))
        InventoryStore.unequip(worn.type)
        XCTAssertFalse(InventoryStore.isNew(worn.id))
        InventoryStore.markAllSeen()
        XCTAssertFalse(InventoryStore.isNew(fresh.id))
    }

    /// Сеты под манекеном читаются на любом языке: не мельче 8 pt, внутри панели, строки не налезают
    /// друг на друга и на характеристики. Раньше длинная строка ужималась до 4–5 pt
    func testSetLinesReadable() {
        let language = Localization.choice
        defer { Localization.choice = language }
        // Сеты пакета по слотам: своя пара класса, чужой сет, сет третьего класса
        func piece(_ set: EquipmentSetDef, _ slot: ItemType) -> String { set.piece(slot).id }
        let sets = EquipmentSets.all
        let own = EquipmentSetDef.of(.slammer), foreign = EquipmentSetDef.of(.builder), brew = EquipmentSetDef.of(.brewer)
        let notForeign = sets.first { $0.id != foreign.id }!, notBrew = sets.first { $0.id != brew.id }!
        let combos: [(PlayerClass, [String])] = [
            // разные сеты по одной вещи — серые строки
            (.slammer, [piece(sets[0], .helmet), piece(sets[1 % sets.count], .armor),
                        piece(sets[2 % sets.count], .gloves), piece(sets[3 % sets.count], .boots)]),
            // три вещи чужого сета — два бонуса и «×½»: самая длинная строка
            (.slammer, [piece(foreign, .helmet), piece(foreign, .armor), piece(foreign, .gloves), piece(notForeign, .boots)]),
            (.brewer, [piece(brew, .helmet), piece(brew, .armor), piece(brew, .gloves), piece(notBrew, .boots)]),
            // два своих и два чужих
            (.slammer, [piece(own, .helmet), piece(own, .armor), piece(foreign, .gloves), piece(foreign, .boots)]),
        ]
        for lang in Language.allCases {
            Localization.choice = lang
            for (cls, gear) in combos {
                var data = InventoryData()
                for id in gear {
                    let t = ItemTemplate.named(id)!
                    data.equipment[t.type] = ItemGenerator.make(from: t, modifier: 1)
                }
                InventoryStore.data = data
                let overlay = InventoryOverlay(sceneSize: CGSize(width: 932, height: 430), playerClass: cls)
                var labels: [SKLabelNode] = []
                overlay.enumerateChildNodes(withName: "//*") { node, _ in
                    if let l = node as? SKLabelNode, l.parent?.parent === overlay { labels.append(l) }
                }
                // Панель манекена в координатах окна: x 66…334, y 38…386 от верха кадра 932×430
                let panel = CGRect(x: 66 - 466, y: 215 - 386, width: 268, height: 348)
                let sets = labels.filter { $0.text?.contains("/4") == true || $0.text?.hasPrefix("  ") == true }
                    .sorted { $0.frame.midY > $1.frame.midY }
                XCTAssertFalse(sets.isEmpty, "\(lang) \(gear)")
                let stats = labels.filter { $0.text?.contains(":") == true && !sets.contains($0) && $0.frame.midY < panel.minY + 120 }
                XCTAssertEqual(stats.count, 8, "\(lang): восемь характеристик")
                let lowestStat = stats.map(\.frame.minY).min() ?? 0
                XCTAssertLessThanOrEqual(sets[0].frame.maxY, lowestStat + 1, "\(lang): сеты на характеристиках")
                for (a, b) in zip(sets, sets.dropFirst()) {
                    // Рамка подписи выше букв (запас под «Ё» и выносные): сравниваем шаг строк с кеглем
                    let font = max(a.fontSize * a.xScale, b.fontSize * b.xScale)
                    XCTAssertGreaterThanOrEqual(a.frame.midY - b.frame.midY, font * 1.2, "\(lang): «\(a.text!)» и «\(b.text!)» налезают")
                }
                for line in sets {
                    let text = "\(lang) «\(line.text ?? "")»"
                    XCTAssertGreaterThanOrEqual(line.fontSize * line.xScale, 8, text)
                    XCTAssertTrue(panel.insetBy(dx: 2, dy: 2).contains(line.frame), "\(text) за панелью \(line.frame)")
                }
            }
        }
    }
}
