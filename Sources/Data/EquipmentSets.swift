import Foundation

/// Тир сет-бонуса (`SetBonusTier` в 2.0.1: piecesRequired, description, stats)
struct SetBonusTier {
    let piecesRequired: Int
    /// Текст бонуса — ключ перевода (у зомби-игры — из бинаря 2.0.1, strings-by-screen §6)
    let description: String
    /// Единицы — см. ItemStats (доли для процентов, плоские armor/maxHp/speed)
    let stats: ItemStats
}

/// Определение сета (`EquipmentSetDef` в 2.0.1: name, targetClass, bonuses) — из пакета (`items.json` → `sets[]`)
struct EquipmentSetDef {
    let id: EquipmentSetID
    /// Ключи перевода: полное имя («Plague Doctor Set») и короткое для строк под манекеном («Plague Doctor»)
    let name: String
    let shortName: String
    /// id класса (`classes.json`); nil — сет для всех (у зомби-игры scavenger)
    let targetClass: String?
    /// Тиры накопительные: при 3 надетых действуют и 2-, и 3-предметный бонус
    let bonuses: [SetBonusTier]
}

/// Сеты экипировки (spec §3.4, TS SetDefinitions.ts + inventoryUtils.calculateSetBonuses): список, имена, класс
/// и бонусы — пакет (`content/items.json`). У зомби-игры в каждом сете 4 предмета: шлем, броня, перчатки, ботинки;
/// тексты бонусов — дословно из 2.0.1 («+20 Armor», «+15 Speed» — плоские; в TS подписи «+20% Armor» врали;
/// «+30 Pickup Range» — доля 0.30, как pickupRange предметов и апгрейд Magnetism). Новые сеты 18.12.2026 —
/// сила сетовой редкости; крит берсерка урезан до +8%/+25% (замер — история EquipmentSets.swift в git)
enum EquipmentSets {
    /// Множитель бонусов, если сет чужого класса (`items.json` → `offClassMultiplier`; зомби-игра: 0.5)
    static var offClassMultiplier: Double { GameContent.current.setOffClassMultiplier }

    /// Все сеты пакета в порядке файла
    static var all: [EquipmentSetDef] { GameContent.current.equipmentSets }

    static func def(_ id: EquipmentSetID) -> EquipmentSetDef {
        GameContent.current.equipmentSet(id.rawValue)!
    }

    /// Сколько предметов каждого сета надето (по одному на слот)
    static func pieceCounts(equipped: [GameItem]) -> [EquipmentSetID: Int] {
        var slots: [EquipmentSetID: Set<ItemType>] = [:]
        for item in equipped {
            guard let s = item.set else { continue }
            slots[s, default: []].insert(item.type)
        }
        return slots.mapValues { $0.count }
    }

    /// Чего не хватает надетому до целого сета и что из этого лежит в рюкзаке: по одной, лучшей, вещи на слот,
    /// в порядке слотов. Слот, где уже надета вещь этого сета, не считается
    static func spares(of set: EquipmentSetID, equipment: [ItemType: GameItem], backpack: [GameItem]) -> [GameItem] {
        ItemType.allCases.compactMap { slot in
            guard equipment[slot]?.set != set else { return nil }
            return backpack.filter { $0.set == set && $0.type == slot }.max { $0.stats.power < $1.stats.power }
        }
    }

    /// Вещь рюкзака добирает сет, который уже надет: сколько вещей сета на герое сейчас (станет на одну больше).
    /// nil — не из сета, от сета ничего не надето или этот слот им уже занят
    static func wornCount(completedBy item: GameItem, equipment: [ItemType: GameItem]) -> Int? {
        guard let set = item.set, equipment[item.type]?.set != set else { return nil }
        let worn = pieceCounts(equipped: Array(equipment.values))[set] ?? 0
        return worn > 0 ? worn : nil
    }

    /// Множитель сета для класса игрока: ×1 своему классу, сету без класса (scavenger)
    /// и игроку без класса (nil / "" / "none" — Survivor); иначе `offClassMultiplier`.
    static func multiplier(for set: EquipmentSetDef, playerClassRaw: String?) -> Double {
        guard let target = set.targetClass else { return 1 }
        guard let cls = playerClassRaw, !cls.isEmpty, cls != "none" else { return 1 }
        return cls == target ? 1 : offClassMultiplier
    }

    /// Активные тиры (для UI): сет, тир, применённый множитель
    static func activeTiers(equipped: [GameItem], playerClassRaw: String?)
        -> [(set: EquipmentSetDef, tier: SetBonusTier, multiplier: Double)] {
        let counts = pieceCounts(equipped: equipped)
        var result: [(set: EquipmentSetDef, tier: SetBonusTier, multiplier: Double)] = []
        for def in all {
            let n = counts[def.id] ?? 0
            let k = multiplier(for: def, playerClassRaw: playerClassRaw)
            for tier in def.bonuses where n >= tier.piecesRequired {
                result.append((def, tier, k))
            }
        }
        return result
    }

    /// Суммарный бонус всех сетов (без статов самих предметов).
    /// Тиры накопительные; чужой класс — ×`offClassMultiplier` без округления.
    static func bonus(equipped: [GameItem], playerClassRaw: String?) -> ItemStats {
        activeTiers(equipped: equipped, playerClassRaw: playerClassRaw)
            .reduce(ItemStats.zero) { $0 + $1.tier.stats.multiplied(by: $1.multiplier) }
    }

    /// Статы экипировки целиком: сумма предметов + сет-бонусы
    static func totalStats(equipped: [GameItem], playerClassRaw: String?) -> ItemStats {
        equipped.reduce(ItemStats.zero) { $0 + $1.stats } + bonus(equipped: equipped, playerClassRaw: playerClassRaw)
    }
}

extension EquipmentSetID {
    var def: EquipmentSetDef { EquipmentSets.def(self) }
    var name: String { def.name }
}
