import Foundation

/// Экипировка и рюкзак 2.0.1 (`InventoryManager`: equipment, backpack, maxBackpackSize;
/// ключ сохранения `zs_ios_inventory`). На скриншоте инвентаря «Backpack (18/20)» —
/// в рюкзаке 20 мест.
struct InventoryData: Codable {
    var equipment: [ItemType: GameItem] = [:]
    var backpack: [GameItem] = []
    /// Закреплённые вещи (замок в карточке): ни «Продать всё», ни кнопка продажи их не трогают
    var locked: Set<UUID> = []
    /// Вещи, которые игрок уже видел в рюкзаке; остальные помечены «НОВОЕ»
    var seen: Set<UUID> = []

    init() {}

    /// Старые сохранения — без замков и «увиденного»: всё, что уже лежит в рюкзаке, считается увиденным
    /// Терпимо (2.1): настоящий формат рюкзака 2.0.1 по бинарнику не восстановить — нечитаемая вещь выпадает
    /// одна, а не стирает весь рюкзак; экипировка — словарём по слоту или объектом со слотами (`EquipmentSlots` 2.0.1)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let dict = try? c.decodeIfPresent([ItemType: LossyItem].self, forKey: .equipment) {
            equipment = dict.compactMapValues(\.item)
        } else if let slots = try? c.decodeIfPresent([String: LossyItem].self, forKey: .equipment) {
            for (slot, value) in slots {
                if let type = ItemType(rawValue: slot), let item = value.item { equipment[type] = item }
            }
        }
        backpack = ((try? c.decodeIfPresent([LossyItem].self, forKey: .backpack)) ?? []).compactMap(\.item)
        locked = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .locked)) ?? []
        seen = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .seen)) ?? Set(backpack.map(\.id))
    }
}

/// Вещь, которая может не прочитаться (чужой формат, пустой слот): тогда nil, а не ошибка всего рюкзака
private struct LossyItem: Decodable {
    let item: GameItem?
    init(from decoder: Decoder) throws { item = try? GameItem(from: decoder) }
}

enum InventoryStore {
    static let maxBackpackSize = 20
    private static let key = "zs_ios_inventory"

    static var data: InventoryData = load() {
        didSet { save() }
    }

    private static func load() -> InventoryData {
        if let raw = UserDefaults.standard.object(forKey: key),
           UserDefaults.standard.object(forKey: key + "_original_backup") == nil {
            UserDefaults.standard.set(raw, forKey: key + "_original_backup")
        }
        guard let raw = UserDefaults.standard.data(forKey: key) else { return InventoryData() }
        guard let decoded = try? JSONDecoder().decode(InventoryData.self, from: raw) else {
            // Не читается (новое поле, чужой формат) — копию в сторону, чтобы следующее
            // сохранение не стёрло вещи безвозвратно
            UserDefaults.standard.set(raw, forKey: key + "_unreadable_\(Int(Date().timeIntervalSince1970))")
            return InventoryData()
        }
        return refreshedStats(decoded)
    }

    /// Вещи хранят свои числа. После правки шаблонов (сила по редкости, 10.12.2026) характеристики
    /// пересчитываются из текущего шаблона с прежним качеством (modifier); имя, цена, id не меняются.
    /// Владелец согласился пересчитать и уже лежащие вещи. Вещь без шаблона остаётся как есть.
    static func refreshedStats(_ data: InventoryData) -> InventoryData {
        func refresh(_ item: GameItem) -> GameItem {
            guard let t = item.template else { return item }
            let stats = ItemGenerator.make(from: t, modifier: item.modifier).stats
            #if DEBUG
            if stats != item.stats { print("INV refresh \(item.templateId) ×\(item.modifier): \(item.stats.nonZero.map { "\($0.key) \($0.value)" }) → \(stats.nonZero.map { "\($0.key) \($0.value)" })") }
            #endif
            return GameItem(id: item.id, templateId: item.templateId, name: item.name, type: item.type,
                            rarity: item.rarity, stats: stats, value: item.value, set: item.set, modifier: item.modifier)
        }
        var d = data
        d.equipment = d.equipment.mapValues(refresh)
        d.backpack = d.backpack.map(refresh)
        return d
    }

    private static func save() {
        guard !ProgressionStore.savingDisabled else { return }
        if let raw = try? JSONEncoder().encode(data) {
            UserDefaults.standard.set(raw, forKey: key)
        }
    }

    static func reset() { data = InventoryData() }

    static var equipped: [GameItem] { ItemType.allCases.compactMap { data.equipment[$0] } }
    static var isBackpackFull: Bool { data.backpack.count >= maxBackpackSize }

    /// Подобрать предмет; false — рюкзак полон («INVENTORY FULL!»)
    @discardableResult
    static func add(_ item: GameItem) -> Bool {
        guard !isBackpackFull else { return false }
        data.backpack.append(item)
        // Коллекция (за собранный сет — монеты) и недельное задание «найти вещи»
        var progress = ProgressionStore.data
        let coins = Collection.find(item.templateId, data: &progress)
        WeeklyTasks.record(.findItems, amount: 1, state: &progress.weekly, week: WeeklyTasks.weekKey(Date()))
        ProgressionStore.data = progress
        if coins > 0 { onCollectionReward?(coins) }
        return true
    }

    /// Сцена показывает «Сет собран! +N»
    static var onCollectionReward: ((Int) -> Void)?

    /// Коллекция появилась позже рюкзака: всё, что уже лежит в рюкзаке и надето, — найдено
    static func seedCollection() {
        guard ProgressionStore.data.foundItems.isEmpty else { return }
        var progress = ProgressionStore.data
        for item in data.backpack + Array(data.equipment.values) { Collection.find(item.templateId, data: &progress) }
        ProgressionStore.data = progress
    }

    /// Надеть из рюкзака; снятый предмет встаёт на его место
    static func equip(_ id: UUID) {
        guard let index = data.backpack.firstIndex(where: { $0.id == id }) else { return }
        let item = data.backpack[index]
        if let current = data.equipment[item.type] {
            // Снятая вещь — не «новая»
            data.seen.insert(current.id)
            data.backpack[index] = current
        } else {
            data.backpack.remove(at: index)
        }
        data.equipment[item.type] = item
    }

    static func unequip(_ type: ItemType) {
        guard let item = data.equipment[type], !isBackpackFull else { return }
        data.equipment[type] = nil
        data.seen.insert(item.id)
        data.backpack.append(item)
    }

    /// Продажа: выручка × Greed идёт в монеты (как в 2.0.1/TS)
    @discardableResult
    static func sell(_ id: UUID) -> Int {
        guard !data.locked.contains(id), let index = data.backpack.firstIndex(where: { $0.id == id }) else { return 0 }
        let item = data.backpack.remove(at: index)
        let coins = PlayerStatsBuilder.coinsWithGreed(item.value)
        ProgressionStore.data.coins += coins
        return coins
    }

    /// «Sell items by rarity»: продать всё в рюкзаке выбранных редкостей
    @discardableResult
    /// Продать все вещи этих редкостей, кроме закреплённых
    static func sellAll(rarities: Set<ItemRarity>) -> Int {
        let ids = sellable(rarities: rarities).map(\.id)
        return ids.reduce(0) { $0 + sell($1) }
    }

    /// Что уйдёт по «Продать всё» этих редкостей: незакреплённые
    static func sellable(rarities: Set<ItemRarity>) -> [GameItem] {
        data.backpack.filter { rarities.contains($0.rarity) && !data.locked.contains($0.id) }
    }

    /// Монеты за продажу этих вещей (с Greed)
    static func price(_ items: [GameItem]) -> Int {
        items.reduce(0) { $0 + PlayerStatsBuilder.coinsWithGreed($1.value) }
    }

    static func isLocked(_ id: UUID) -> Bool { data.locked.contains(id) }

    static func toggleLock(_ id: UUID) {
        if data.locked.contains(id) { data.locked.remove(id) } else { data.locked.insert(id) }
    }

    static func isNew(_ id: UUID) -> Bool { !data.seen.contains(id) }

    /// Инвентарь закрыт: всё в рюкзаке увидено; id проданных и надетых из списков убираются
    static func markAllSeen() {
        let present = Set(data.backpack.map(\.id))
        let worn = Set(equipped.map(\.id))
        var d = data
        d.seen = present
        d.locked = d.locked.intersection(present.union(worn))
        data = d
    }
}
