import Foundation
import CoreGraphics

// Экипировка: слоты, редкости, статы и шаблоны вещей. Сами шаблоны (имена, описания, статы, цены, комплекты) —
// пакет игры (`content/items.json`, `GameContent.itemTemplates`); у первой игры на движке это каталог её версии 2.0.1
// (art/restore/strings-by-screen.md §2.6 и спецификация первой игры §3 + Приложение A: статы и цены из TS).

/// Слот / тип предмета. Raw-значения как в 2.0.1 (`weaponMod` — camelCase).
enum ItemType: String, Codable, CaseIterable {
    case helmet, armor, gloves, boots, weaponMod

    /// Подпись слота в инвентаре 2.0.1 («Helmet», …, пятый слот — короткое «Mod»)
    var title: String {
        switch self {
        case .helmet: return L("Helmet")
        case .armor: return L("Armor")
        case .gloves: return L("Gloves")
        case .boots: return L("Boots")
        case .weaponMod: return L("Mod")
        }
    }
}

/// Редкость. `set` — сетовые предметы (по одному на шлем/броню/перчатки/ботинки).
enum ItemRarity: String, Codable, CaseIterable {
    case common, magic, rare, legendary, set

    /// Подпись редкости (кнопки Sell All в 2.0.1: COMMON, MAGIC, RARE, LEGENDARY)
    var title: String {
        switch self {
        case .common: return L("COMMON")
        case .magic: return L("MAGIC")
        case .rare: return L("RARE")
        case .legendary: return L("LEGENDARY")
        case .set: return L("SET")
        }
    }

    /// Обещание награды, посреди фразы: «на дне: легендарная вещь»
    var promise: String {
        switch self {
        case .common: return L("common item")
        case .magic: return L("magic item")
        case .rare: return L("rare item")
        case .legendary: return L("legendary item")
        case .set: return L("set item")
        }
    }

    /// Цвет редкости для UI, 0…1. Взят из TS ItemDetails.tsx (getRarityColor):
    /// common #9ca3af, magic #60a5fa, rare #fbbf24, legendary #f97316, set #22c55e.
    var color: (r: CGFloat, g: CGFloat, b: CGFloat) {
        switch self {
        case .common: return (0x9c / 255.0, 0xa3 / 255.0, 0xaf / 255.0)
        case .magic: return (0x60 / 255.0, 0xa5 / 255.0, 0xfa / 255.0)
        case .rare: return (0xfb / 255.0, 0xbf / 255.0, 0x24 / 255.0)
        // В 2.0.1 рамка легендарного предмета фиолетовая (IMG_0314: броня и мод)
        case .legendary: return (0xa8 / 255.0, 0x55 / 255.0, 0xf7 / 255.0)
        case .set: return (0x22 / 255.0, 0xc5 / 255.0, 0x5e / 255.0)
        }
    }
}

/// Статы предмета / сет-бонуса.
///
/// ЕДИНИЦЫ (едины для предметов, сетов и потребителей; баги единиц TS из spec §9.4 не перенесены):
/// - Плоские значения: `armor` (единицы брони, урон ×100/(100+armor)), `maxHp` (HP),
///   `speed` (px/s мира, прибавляется к базовой скорости).
/// - Доли (0.1 = +10%), всё остальное:
///   - `damage`, `fireRate`, `reloadSpeed` — прибавка к множителю (mult = 1 + Σ);
///     задержка выстрела = base / fireRateMult, время перезарядки = base / reloadSpeedMult.
///   - `critChance`, `dodge` — прибавка к шансу (0.08 = +8 п.п.).
///   - `critDamage` — прибавка к бонусу крита (множитель крита = 1 + critDamage).
///   - `magazineSize` — магазин × (1 + Σ). В TS это ≈ ничего не давало (баг), здесь работает.
///   - `pickupRange` — радиус подбора × (1 + Σ).
///   - `statusEffectDuration` — длительность статусов от оружия × (1 + Σ).
///   - `cooldownReduction` — КД способностей × (1 − min(Σ, 0.75)).
///   - `minionDamage` — урон турели/мины × (1 + Σ).
///   - `dashCooldown` — КД рывка × (1 + Σ). ОТРИЦАТЕЛЬНОЕ значение УКОРАЧИВАЕТ КД
///     (−0.18 = на 18% короче; в TS знак был перевёрнут и КД удлинялся).
/// В TS у предметов critChance/critDamage/dodge/pickupRange хранились в процентах (8 = 8%);
/// здесь они уже поделены на 100.
struct ItemStats: Codable, Equatable {
    var damage: Double = 0
    var fireRate: Double = 0
    var critChance: Double = 0
    var critDamage: Double = 0
    var magazineSize: Double = 0
    var reloadSpeed: Double = 0
    var armor: Double = 0
    var maxHp: Double = 0
    var dodge: Double = 0
    var speed: Double = 0
    var pickupRange: Double = 0
    var cooldownReduction: Double = 0
    var dashCooldown: Double = 0
    var statusEffectDuration: Double = 0
    var minionDamage: Double = 0

    static let zero = ItemStats()

    init(damage: Double = 0, fireRate: Double = 0, critChance: Double = 0, critDamage: Double = 0,
         magazineSize: Double = 0, reloadSpeed: Double = 0, armor: Double = 0, maxHp: Double = 0,
         dodge: Double = 0, speed: Double = 0, pickupRange: Double = 0, cooldownReduction: Double = 0,
         dashCooldown: Double = 0, statusEffectDuration: Double = 0, minionDamage: Double = 0) {
        self.damage = damage
        self.fireRate = fireRate
        self.critChance = critChance
        self.critDamage = critDamage
        self.magazineSize = magazineSize
        self.reloadSpeed = reloadSpeed
        self.armor = armor
        self.maxHp = maxHp
        self.dodge = dodge
        self.speed = speed
        self.pickupRange = pickupRange
        self.cooldownReduction = cooldownReduction
        self.dashCooldown = dashCooldown
        self.statusEffectDuration = statusEffectDuration
        self.minionDamage = minionDamage
    }

    /// Все поля по порядку: (ключ, keyPath, плоский ли стат)
    static let fields: [(key: String, path: WritableKeyPath<ItemStats, Double>, isFlat: Bool)] = [
        ("damage", \.damage, false),
        ("fireRate", \.fireRate, false),
        ("critChance", \.critChance, false),
        ("critDamage", \.critDamage, false),
        ("magazineSize", \.magazineSize, false),
        ("reloadSpeed", \.reloadSpeed, false),
        ("armor", \.armor, true),
        ("maxHp", \.maxHp, true),
        ("dodge", \.dodge, false),
        ("speed", \.speed, true),
        ("pickupRange", \.pickupRange, false),
        ("cooldownReduction", \.cooldownReduction, false),
        ("dashCooldown", \.dashCooldown, false),
        ("statusEffectDuration", \.statusEffectDuration, false),
        ("minionDamage", \.minionDamage, false),
    ]

    /// Ненулевые статы в порядке полей (для карточки предмета)
    var nonZero: [(key: String, value: Double, isFlat: Bool)] {
        ItemStats.fields.compactMap { f in
            let v = self[keyPath: f.path]
            return v == 0 ? nil : (f.key, v, f.isFlat)
        }
    }

    static func + (lhs: ItemStats, rhs: ItemStats) -> ItemStats {
        var r = lhs
        for f in fields { r[keyPath: f.path] += rhs[keyPath: f.path] }
        return r
    }

    static func += (lhs: inout ItemStats, rhs: ItemStats) { lhs = lhs + rhs }

    /// Простое умножение без округления (сет-бонус ×0.5 вне класса).
    func multiplied(by k: Double) -> ItemStats {
        var r = self
        for f in ItemStats.fields { r[keyPath: f.path] *= k }
        return r
    }

    /// Модификатор качества предмета (spec §3.2, TS applyItemModifier):
    /// положительные статы ×m, отрицательные (штрафы) ÷m — Tempered (m>1) делает штраф меньше,
    /// Damaged (m<1) — больше. Округление: плоские (целые ≥1 в TS) — до целого,
    /// доли — до 0.01. Округление как JS Math.round (половина вверх).
    /// Так как проценты здесь хранятся долями, «0.01» для них = «до целого процента» в TS.
    func scaled(by m: Double) -> ItemStats {
        var r = self
        for f in ItemStats.fields {
            let v = self[keyPath: f.path]
            if v == 0 { continue }
            // Отрицательный КД рывка — бонус, а не штраф: Tempered должен быть лучше Damaged
            let raw = (v < 0 && f.path != \.dashCooldown) ? v / m : v * m
            r[keyPath: f.path] = f.isFlat ? ItemStats.jsRound(raw) : ItemStats.jsRound(raw * 100) / 100
        }
        return r
    }

    /// Аналог JS Math.round: floor(x + 0.5)
    static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

    // Codable: отсутствующие ключи = 0 (сохранения могут писать только ненулевые)
    private enum CodingKeys: String, CodingKey {
        case damage, fireRate, critChance, critDamage, magazineSize, reloadSpeed, armor, maxHp,
             dodge, speed, pickupRange, cooldownReduction, dashCooldown, statusEffectDuration, minionDamage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d(_ k: CodingKeys) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? 0 }
        self.init(damage: try d(.damage), fireRate: try d(.fireRate), critChance: try d(.critChance),
                  critDamage: try d(.critDamage), magazineSize: try d(.magazineSize),
                  reloadSpeed: try d(.reloadSpeed), armor: try d(.armor), maxHp: try d(.maxHp),
                  dodge: try d(.dodge), speed: try d(.speed), pickupRange: try d(.pickupRange),
                  cooldownReduction: try d(.cooldownReduction), dashCooldown: try d(.dashCooldown),
                  statusEffectDuration: try d(.statusEffectDuration), minionDamage: try d(.minionDamage))
    }
}

/// Комплект экипировки — id из пакета (`items.json` → `sets[].id`), как `WeaponType` и `PlayerClass`.
/// Raw-значение — в сохранении (`GameItem.set`, `ProgressionData.claimedSets`): не менять после выпуска
/// (у зомби-игры — как в 2.0.1: `soldier_set` … `scavenger_set` и три сета 18.12.2026)
struct EquipmentSetID: RawRepresentable, Hashable, CaseIterable, Codable, CustomStringConvertible {
    let rawValue: String

    init?(rawValue: String) {
        guard GameContent.current.equipmentSet(rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    /// Без проверки по пакету — только для самого пакета, пока он читается
    init(packID: String) { rawValue = packID }

    /// Все комплекты пакета в порядке файла
    static var allCases: [EquipmentSetID] { GameContent.current.equipmentSets.map(\.id) }

    var description: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let id = EquipmentSetID(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "нет комплекта «\(raw)» в пакете"))
        }
        self = id
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// Шаблон предмета (`items.json` → `items[]`). `id` = имя файла иконки в assets/items/<id>.webp (уникален;
/// в сохранении — `GameItem.templateId`, не менять после выпуска).
struct ItemTemplate {
    let id: String
    /// Ключи перевода (английский текст)
    let name: String
    let description: String
    let type: ItemType
    let rarity: ItemRarity
    /// Базовая цена продажи до модификатора качества (зомби-игра: spec §3.3, TS estimateItemValue,
    /// посчитано в TS-единицах — пересчитывать по нормализованным статам НЕЛЬЗЯ)
    let baseValue: Int
    let stats: ItemStats
    let set: EquipmentSetID?

    var iconName: String { id }

    /// Поиск шаблона по id
    static func named(_ id: String) -> ItemTemplate? { GameContent.current.itemTemplate(id) }

    /// Все шаблоны пакета в порядке файла (порядок важен: по нему выбирает генератор дропа). У зомби-игры — 115:
    /// внутри слота — порядок __cstring из бинаря 2.0.1, номерные иконки 01–05 = «Basic …», 06–10 = «Field …»
    static var all: [ItemTemplate] { GameContent.current.itemTemplates }
}
