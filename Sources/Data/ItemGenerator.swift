import Foundation

/// Конкретный выпавший предмет (экземпляр шаблона с модификатором качества).
/// Сохраняется в инвентаре через Codable.
struct GameItem: Codable, Identifiable, Equatable {
    let id: UUID
    /// id шаблона = имя иконки в assets/items
    let templateId: String
    /// Имя с префиксом качества: «Tempered Basic Helmet», «Damaged Field Helm», «Basic Barrel»
    let name: String
    let type: ItemType
    let rarity: ItemRarity
    /// Статы после модификатора (единицы — см. ItemStats)
    let stats: ItemStats
    /// Цена продажи в монетах (до Greed: продажа идёт через addCoins, Greed её умножает — spec §3.3)
    let value: Int
    let set: EquipmentSetID?
    /// Модификатор качества 0.85…1.15 (поле `modifier` в 2.0.1)
    let modifier: Double

    var iconName: String { templateId }
    var template: ItemTemplate? { ItemTemplate.named(templateId) }
    /// Описание шаблона (поле `itemDescription` в 2.0.1), на языке игры
    var itemDescription: String { template.map { L($0.description) } ?? "" }

    /// Имя для показа на языке игры. В сохранении `name` английское («Tempered Basic Helmet»):
    /// переводится шаблон, приставка качества — целой фразой (в языках с родами слова не склеиваются)
    var displayName: String {
        guard let t = template else { return name }
        let base = L(t.name)
        if name.hasPrefix("Tempered ") { return L("Tempered %@", base) }
        if name.hasPrefix("Damaged ") { return L("Damaged %@", base) }
        return base
    }
}

/// Генерация предметов (spec §3.2, TS utils/ItemGenerator.ts). Числа дропа — пакет (`rules.json` → `drops.items`).
enum ItemGenerator {
    private static var rules: GameRules.Drops.Items { GameRules.current.drops.items }

    /// Диапазон модификатора качества: 1 + (rand·2s − s), s — `modifierSpread` (зомби-игра: 0.15 → 0.85…1.15)
    static var modifierRange: ClosedRange<Double> { (1 - rules.modifierSpread)...(1 + rules.modifierSpread) }

    /// Случайный модификатор качества (тот же бросок, что в TS: 1 + (rand·0.3 − 0.15))
    private static func randomModifier(rng: inout some RandomNumberGenerator) -> Double {
        let s = rules.modifierSpread
        return 1 + (Double.random(in: 0..<1, using: &rng) * (2 * s) - s)
    }

    /// Экземпляр предмета из шаблона с заданным модификатором.
    /// Префикс имени появляется, только если хотя бы один стат изменился после округления.
    static func make(from t: ItemTemplate, modifier m: Double) -> GameItem {
        let stats = t.stats.scaled(by: m)
        var name = t.name
        if stats != t.stats {
            if m > 1 { name = "Tempered \(t.name)" } else if m < 1 { name = "Damaged \(t.name)" }
        }
        let value = max(1, Int(ItemStats.jsRound(Double(t.baseValue) * m)))
        return GameItem(id: UUID(), templateId: t.id, name: name, type: t.type, rarity: t.rarity,
                        stats: stats, value: value, set: t.set, modifier: m)
    }

    /// Случайный предмет. Шаблон выбирается РАВНОВЕРОЯТНО среди шаблонов разрешённых редкостей
    /// (у редкостей нет своих весов — шанс = доля шаблонов). Пустой набор = все шаблоны.
    static func random(allowed: Set<ItemRarity>, rng: inout some RandomNumberGenerator) -> GameItem {
        var pool = ItemTemplate.all.filter { allowed.contains($0.rarity) }
        if pool.isEmpty { pool = ItemTemplate.all }
        let t = pool.randomElement(using: &rng)!
        return make(from: t, modifier: randomModifier(rng: &rng))
    }

    /// Шанс дропа с обычного врага. В TS было min(0.01 + 0.005·wave, 0.3), но на скриншоте
    /// 2.0.1 с 102-й волны (IMG_0313, 43 врага) на земле только ящики монет и ни одного
    /// предмета, а рюкзак всего на 20 мест [догадка, точной формулы 2.0.1 нет].
    /// Задаём не процент, а сколько предметов в среднем выпадет за волну — `drops.items.perWave` (зомби-игра:
    /// 0.7 + 0.04·wave, не больше 4 — волна 10 — ~1, 30 — ~2, 60 — ~3, с 83-й — 4). Прежний кап 3% с убийства
    /// на волне 100 давал ~15 предметов за волну — рюкзак забивался за полторы волны.
    static func enemyDropChance(wave: Int) -> Double {
        rules.perWave.value(wave) / Double(WaveSystem.enemyCount(for: wave))
    }

    /// Дроп с обычного врага: вещь редкостей `fromEnemies` (зомби-игра: common/magic/rare) или nil.
    /// `mult` — множитель шанса от погоды и времени суток
    static func enemyDrop(wave: Int, mult: Double = 1, rng: inout some RandomNumberGenerator) -> GameItem? {
        // TS: if (Math.random() > chance) return null
        guard Double.random(in: 0..<1, using: &rng) <= enemyDropChance(wave: wave) * mult else { return nil }
        return random(allowed: Set(rules.fromEnemies), rng: &rng)
    }

    /// Вещь с мини-босса (редкости `fromMiniBoss`; зомби-игра: редкая или легендарная)
    static func miniBossDrop() -> GameItem { random(allowed: Set(rules.fromMiniBoss)) }

    /// Дроп с босса (`drops.items.boss`; зомби-игра — 2–4 предмета), первый — всегда сетовый (в доле `ownClassSet`,
    /// у зомби-игры 65%, — из сетов своего класса),
    /// остальные — любой редкости. В TS все 2–4 были случайными: три вещи своего сета к волне 100
    /// собирал 1 игрок из 10, теперь — 8 из 10 (симуляция, DECISIONS.md, 10.12.2026). С тремя новыми
    /// сетами (18.12.2026, свой — из трёх, а не двух) при 50% стало бы 7,4 из 10 — доля своих 0,5 → 0,65.
    static func bossDrops(playerClassRaw: String?, rng: inout some RandomNumberGenerator) -> [GameItem] {
        let boss = rules.boss
        let count = Int.random(in: boss.min...boss.max, using: &rng)
        let sets = ItemTemplate.all.filter { $0.rarity == .set }
        // Без класса своих сетов нет (иначе совпал бы бесклассовый scavenger)
        let own = playerClassRaw == nil ? [] : sets.filter { t in t.set.map { $0.def.targetClass == playerClassRaw } ?? false }
        let pool = (!own.isEmpty && Double.random(in: 0..<1, using: &rng) < boss.ownClassSet) ? own : sets
        let t = pool.randomElement(using: &rng)!
        let setItem = make(from: t, modifier: randomModifier(rng: &rng))
        return [setItem] + (1..<count).map { _ in random(allowed: Set(ItemRarity.allCases), rng: &rng) }
    }

    // MARK: Удобные варианты на системном генераторе

    static func random(allowed: Set<ItemRarity> = Set(ItemRarity.allCases)) -> GameItem {
        var g = SystemRandomNumberGenerator()
        return random(allowed: allowed, rng: &g)
    }

    static func enemyDrop(wave: Int, mult: Double = 1) -> GameItem? {
        var g = SystemRandomNumberGenerator()
        return enemyDrop(wave: wave, mult: mult, rng: &g)
    }

    static func bossDrops(playerClassRaw: String?) -> [GameItem] {
        var g = SystemRandomNumberGenerator()
        return bossDrops(playerClassRaw: playerClassRaw, rng: &g)
    }
}
