import CoreGraphics
import Foundation

/// Файл `content/companions.json` (необязательный): спутники героя — пёс, дрон, фея. Покупаются в Арсенале за монеты, один ходит
/// с героем: стреляет, носит добычу или то и другое, и растёт от убийств. Нет файла — нет ни вкладки, ни спутников.
/// Поля — `content/README.md`
struct CompanionsFile: Decodable {
    /// Сколько убийств вместе с героем нужно на 2-й, 3-й… уровень; нет порогов — спутники не растут
    let levels: [Int]
    let companions: [CompanionDef]
}

struct CompanionDef: Decodable {
    let id: String
    /// Ключи перевода
    let name: String
    let details: String
    /// Картинка `companions/<sprite>.webp` (карточка Арсенала и вид без своих кадров); есть набор кадров `characters/<sprite>/` — ходит он.
    /// Смотрит вправо
    let sprite: String
    let price: Int
    /// С какой волны можно купить (нет — сразу)
    let unlockWave: Int?
    /// Рост в мире (герой — 70) и на какую долю подрастает за уровень
    let height: CGFloat?
    let growth: CGFloat?
    /// Летает: держится выше и парит на месте
    let flies: Bool?
    let shoot: Shoot?
    let collect: Collect?

    /// Стрельба. Сила — доля урона в секунду оружия в руках героя вместе с его прокачкой: спутник не отстаёт на поздних волнах
    /// и не решает бой на первых
    struct Shoot: Decodable {
        let share: Double
        let sharePerLevel: Double?
        /// Раз в сколько секунд; слабый выстрел копится дольше, чтобы не бить нулём
        let every: Double
        /// Дальность и скорость снаряда — в тех же единицах, что у оружия
        let range: CGFloat
        let speed: CGFloat?
        let pierce: Int?
        let aoe: CGFloat?
        let color: ContentColor?
        let look: ProjectileLook?
        let status: ContentStatus?
        let sound: String?
    }

    /// Носит добычу: бежит за ней, если она не дальше `radius` от героя
    struct Collect: Decodable {
        let radius: CGFloat
        let radiusPerLevel: CGFloat?
        /// Что берёт; нет — всё
        let loot: [Loot]?
        /// Во сколько раз быстрее героя (1.5)
        let speed: CGFloat?
    }

    enum Loot: String, Decodable, CaseIterable { case coin, medkit, ammo, item, chest }

    /// Доля урона героя на уровне
    func share(_ level: Int) -> Double {
        guard let shoot else { return 0 }
        return shoot.share + (shoot.sharePerLevel ?? 0) * Double(max(0, level - 1))
    }

    /// Как далеко от героя бегает за добычей
    func radius(_ level: Int) -> CGFloat {
        guard let collect else { return 0 }
        return collect.radius + (collect.radiusPerLevel ?? 0) * CGFloat(max(0, level - 1))
    }

    func height(_ level: Int) -> CGFloat { (height ?? 40) * (1 + (growth ?? 0) * CGFloat(max(0, level - 1))) }
}

extension CompanionsFile {
    static let shape = PackShape.object([
        "levels": .any,
        "companions": .list(.object([
            "id": .any, "name": .any, "details": .any, "sprite": .any, "price": .any, "unlockWave": .any, "height": .any, "growth": .any, "flies": .any,
            "shoot": .fields("share", "sharePerLevel", "every", "range", "speed", "pierce", "aoe", "color", "look", "status", "sound"),
            "collect": .fields("radius", "radiusPerLevel", "loot", "speed"),
        ])),
    ])

    func validate() throws {
        func bad(_ why: String) -> ContentError { .badFile("companions", why) }
        guard !companions.isEmpty else { throw bad("ни одного спутника") }
        guard zip(levels, levels.dropFirst()).allSatisfy(<), levels.allSatisfy({ $0 > 0 }) else { throw bad("levels — убийства по возрастанию") }
        var seen = Set<String>()
        for c in companions {
            guard seen.insert(c.id).inserted else { throw ContentError.duplicateID("companions", c.id) }
            if c.shoot == nil, c.collect == nil { throw bad("\(c.id): нужен shoot или collect") }
            if c.price < 0 { throw bad("\(c.id): price < 0") }
            if let s = c.shoot {
                if s.share <= 0 || c.share(levels.count + 1) > 1 { throw bad("\(c.id): share — доля урона героя, больше 0 и не больше 1 на последнем уровне") }
                if s.every < 0.1 || s.range <= 0 { throw bad("\(c.id): every от 0.1, range больше 0") }
            }
            if let g = c.collect, g.radius < 50 { throw bad("\(c.id): radius от 50") }
            if (c.height ?? 40) <= 0 { throw bad("\(c.id): height ≤ 0") }
        }
    }
}
