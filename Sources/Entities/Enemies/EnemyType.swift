import CoreGraphics
import Foundation

/// Вид врага — идентификатор из пакета игры (`content/enemies.json`). Все параметры и поведение — в `def`;
/// у зомби-игры это 20 видов зомби (`assets/content/enemies.json`). Идентификаторы хранятся в сохранении
/// (`enemyKills`, `bestiarySeen`) и называют файлы (`enemies/<id>.webp`, `characters/enemy_<id>/`).
/// Имя типа осталось от зомби-игры: это любой обычный враг пакета.
struct EnemyType: RawRepresentable, Hashable, CaseIterable, CustomStringConvertible {
    let rawValue: String
    /// Описание из пакета; ищется один раз при создании
    let def: EnemyDef

    init?(rawValue: String) {
        guard let def = GameContent.current.enemy(rawValue) else { return nil }
        self.init(def: def)
    }

    init(def: EnemyDef) {
        rawValue = def.id
        self.def = def
    }

    /// Все виды пакета в порядке файла (по нему крутится рулетка спавна — порядок важен)
    static var allCases: [EnemyType] { GameContent.current.enemyTypes }
    /// Бонусный враг события «золотой»: убегает от героя, убит — горсть монет (зомби-игра — бегун)
    static var golden: EnemyType { GameContent.current.goldenEnemy }

    static func == (a: EnemyType, b: EnemyType) -> Bool { a.rawValue == b.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    var description: String { rawValue }
    /// Имя картинок вида (`sprite` в пакете, по умолчанию — id)
    var art: String { def.sprite }

    /// Масштаб мира: TS/2.0.1 мерили в пикселях канваса (герой 29×53), у нас
    /// герой 70 единиц ростом → 1 px TS = 1.32 единицы мира
    static let worldScale: CGFloat = 1.32

    typealias Stats = EnemyDef.Stats
    var stats: Stats { def.stats }

    /// Выходит только по призыву (босса), не из пула волны
    var isSummonOnly: Bool { def.unlockWave == nil }
    /// Волна, с которой вид попадает в пул спавна (пороги кумулятивны)
    var unlockWave: Int { def.unlockWave ?? Int.max }
    /// Монеты за убийство
    var coinReward: Int { def.coins }
    /// Бьёт издалека или по площади — от этого уходят ногами; с поздних волн таких больше (`spawnWeight`)
    var isRangedThreat: Bool { def.rangedThreat }

    /// Вес в рулетке спавна на волне. С волны `waves.rangedRamp.fromWave` особых (`isRangedThreat`) становится больше
    /// (зомби-игра: с 40-й +10% веса за волну, до ×4 к 70-й). Иначе поздние волны проходились стоя: всё, что выходит,
    /// гибнет на подходе, а бьющих издалека было ~10% от всех появлений
    func spawnWeight(wave: Int) -> Double {
        guard isRangedThreat else { return stats.spawnWeight }
        #if DEBUG
        // `-demoNoRangedRamp` — прежние веса (замер «до/после»)
        if Self.noRangedRamp { return stats.spawnWeight }
        #endif
        let ramp = GameRules.current.waves.rangedRamp
        return stats.spawnWeight * min(ramp.max, 1 + Double(max(0, wave - ramp.fromWave)) * ramp.perWave)
    }

    #if DEBUG
    static let noRangedRamp = ProcessInfo.processInfo.arguments.contains("-demoNoRangedRamp")
    #endif

    /// Статус, который вид вешает на игрока при контакте (шанс за удар)
    var contactStatus: (kind: StatusKind, duration: TimeInterval, chance: Double)? {
        def.contact.map { ($0.kind, $0.duration, $0.chance) }
    }

    /// Множитель получаемого урона (бронированный — вдвое меньше, минимум 1)
    var damageTakenMultiplier: CGFloat { def.damageTaken }
}
