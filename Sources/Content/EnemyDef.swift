import CoreGraphics
import Foundation

/// Обычный враг в пакете игры (`content/enemies.json`). Единицы статов — как в TS-предке 2.0.1:
/// скорость (px/с) и рост (px) движок умножает на масштаб мира; расстояния блоков поведения
/// (`keepDistance`, `special`, `onDeath`) — уже в единицах мира (герой — 70 ростом).
final class EnemyDef: Decodable {
    struct Stats {
        let maxHP: Int
        /// Скорость погони, поинтов/сек
        let speed: CGFloat
        /// Урон за удар по игроку
        let damage: Int
        /// Высота спрайта в поинтах
        let height: CGFloat
        /// Дистанция атаки (от центра до центра)
        let attackRange: CGFloat
        /// Пауза между ударами, сек
        let attackCooldown: TimeInterval
        /// Плоское снижение входящего урона
        let armor: Int
        /// Вес в рулетке спавна (больше — чаще)
        let spawnWeight: Double
        /// Секунда забега, с которой тип попадает в пул спавна
        let unlockTime: TimeInterval
        /// Сколько особей появляется за один спавн
        let packSize: ClosedRange<Int>
        /// Умирает при собственной атаке, нанося АоЕ-взрыв
        let explodesOnAttack: Bool
        /// Игнорирует коллизии — проходит сквозь толпу и препятствия
        let isEthereal: Bool
    }

    /// Держится поодаль: подходит до `stop`, отступает ближе `retreat`
    struct KeepDistance: Decodable {
        let stop: CGFloat
        let retreat: CGFloat
    }

    /// Блок особой атаки: что делает и на каком расстоянии до героя (строго между `min` и `max`)
    struct Special: Decodable {
        enum Kind: String, Decodable {
            /// Плевок снарядом (`onShootRequest`)
            case spit
            /// Крик рядом: оглушение
            case scream
            /// Огонь конусом перед собой
            case flame
            /// Луч по линии с меткой
            case laser
            /// Граната в отмеченный круг
            case grenade
            /// Прыжок к герою по метке
            case leap
            /// Уходит под землю и ползёт к герою
            case burrow
            /// Поднимает убитых рядом (`charges` за жизнь, при неудаче — снова через `retry`)
            case raise
            /// Раздувается на подходе (подрывник) — только кадры атаки
            case windup
        }
        let kind: Kind
        var min: CGFloat = -.greatestFiniteMagnitude
        var max: CGFloat = .greatestFiniteMagnitude
        /// Откат после применения, с
        let cooldown: TimeInterval
        /// raise: повтор, если тел не нашлось
        var retry: TimeInterval = 1.5
        /// raise: сколько всего может поднять
        var charges: Int = 0
        /// windup: срабатывает ближе `attackRange × reachMultiple` (вместо `max`)
        var reachMultiple: CGFloat?
        /// Эффект блока (`effects/<effect>`): spit — вид снаряда (ряд `fly`, при попадании `splash`, если есть; без поля —
        /// кислота), grenade — летящий снаряд (ряд `fly`; без поля — граната движка), laser — вспышка у глаз при
        /// выстреле, raise — свечение над поднятым телом (оттенок `color`);
        /// нет — без эффекта
        var effect: String?
        /// spit — цвет запасного кружка, raise — оттенок свечения
        var color: ContentColor?
        /// grenade, leap, burrow: стиль метки на земле (`effects/telegraph_<стиль>`); нет — нарисованный круг
        var telegraph: String?
        /// Звук блока (звук движка или файл пакета `sfx/<имя>`): laser — выстрел луча (нет — общий энергетический),
        /// leap — приземление, raise — подъём тел; нет — тишина
        var sound: String?

        private enum Keys: String, CodingKey {
            case kind, min, max, cooldown, retry, charges, reachMultiple, effect, color, telegraph, sound
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            kind = try c.decode(Kind.self, forKey: .kind)
            min = try c.decodeIfPresent(CGFloat.self, forKey: .min) ?? min
            max = try c.decodeIfPresent(CGFloat.self, forKey: .max) ?? max
            cooldown = try c.decode(TimeInterval.self, forKey: .cooldown)
            retry = try c.decodeIfPresent(TimeInterval.self, forKey: .retry) ?? retry
            charges = try c.decodeIfPresent(Int.self, forKey: .charges) ?? charges
            reachMultiple = try c.decodeIfPresent(CGFloat.self, forKey: .reachMultiple)
            effect = try c.decodeIfPresent(String.self, forKey: .effect) ?? (kind == .spit ? "acid" : nil)
            color = try c.decodeIfPresent(ContentColor.self, forKey: .color)
            telegraph = try c.decodeIfPresent(String.self, forKey: .telegraph)
            sound = try c.decodeIfPresent(String.self, forKey: .sound)
        }
    }

    /// Блок «при смерти»
    enum DeathEffect: Decodable {
        /// Распадается на `count` врагов вида `enemy` в радиусе `radius` (×0,5–1 случайно)
        case spawn(enemy: String, count: Int, radius: CGFloat)
        /// Взрыв: урон и статус герою в радиусе, эффект `effect` с оттенком `color`, звук `sound`
        case blast(radius: CGFloat, damage: Int, status: ContentStatus?, effect: String, color: ContentColor?, sound: String?)
        /// Ядовитое облако на месте смерти: урон за тик (растёт с волной)
        case toxicCloud(tick: Int)
        /// Делится на меньших себя (поколения — `EnemyEntity.Split`), звук `sound` (нет — тишина)
        case split(sound: String?)
        /// Скользкая наледь на месте смерти
        case iceSlick

        private enum Keys: String, CodingKey { case kind, enemy, count, radius, damage, status, effect, color, sound, tick }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            switch try c.decode(String.self, forKey: .kind) {
            case "spawn":
                self = .spawn(enemy: try c.decode(String.self, forKey: .enemy), count: try c.decode(Int.self, forKey: .count),
                              radius: try c.decode(CGFloat.self, forKey: .radius))
            case "blast":
                let radius = try c.decode(CGFloat.self, forKey: .radius)
                let damage = try c.decode(Int.self, forKey: .damage)
                let status = try c.decodeIfPresent(ContentStatus.self, forKey: .status)
                let effect = try c.decodeIfPresent(String.self, forKey: .effect) ?? "explosion"
                let color = try c.decodeIfPresent(ContentColor.self, forKey: .color)
                let sound = try c.decodeIfPresent(String.self, forKey: .sound)
                self = .blast(radius: radius, damage: damage, status: status, effect: effect, color: color, sound: sound)
            case "toxicCloud": self = .toxicCloud(tick: try c.decode(Int.self, forKey: .tick))
            case "split": self = .split(sound: try c.decodeIfPresent(String.self, forKey: .sound))
            case "iceSlick": self = .iceSlick
            case let other:
                throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "нет блока смерти «\(other)»")
            }
        }
    }

    let id: String
    /// Картинки и кадры: `enemies/<sprite>.webp`, `characters/enemy_<sprite>/` (по умолчанию — id).
    /// Пакет может взять чужие (волк лесоруба — кадры бегуна), а id в сохранении останется своим
    let sprite: String
    /// Ключи перевода: имя и описание в бестиарии
    let name: String
    let about: String
    /// Необязательно: ключ перевода — совет на экране гибели, если добил этот враг (нет — общий по виду удара)
    let deathTip: String?
    /// Волна появления в пуле спавна; nil — только по призыву босса
    let unlockWave: Int?
    let coins: Int
    let rangedThreat: Bool
    let contact: ContentStatus?
    let damageTaken: CGFloat
    /// Стихийные варианты (`enemies/<id>_<стихия>.webp`)
    let elements: [EnemyElement]
    /// Статусы, которые на него не действуют
    let immune: Set<StatusKind>
    /// Вес цели для автоприцела (меньше — целится охотнее, как в более близкого)
    let aimWeight: CGFloat
    /// Щит спереди: держит пули, взрывы проходят
    let shield: Bool
    /// Некромант может поднять его тело
    let raisable: Bool
    let keepDistance: KeepDistance?
    let special: Special?
    let onDeath: [DeathEffect]
    /// Как появляется в кадре (вылезает из земли) — стиль `EnemyEmerge.script(style:)`
    let emerge: String
    /// Падает и лежит (кадры смерти); взрывающийся при смерти — нет
    var leavesCorpse: Bool { !onDeath.contains { if case .blast = $0 { return true } else { return false } } }
    let stats: Stats

    private enum Keys: String, CodingKey {
        case id, sprite, name, about, deathTip, unlockWave, coins, rangedThreat, contact, damageTaken, elements, immune, aimWeight, shield
        case raisable, keepDistance, special, onDeath, emerge
        case hp, speed, height, damage, weight, reach, explodesOnAttack, ethereal
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        sprite = try c.decodeIfPresent(String.self, forKey: .sprite) ?? id
        name = try c.decode(String.self, forKey: .name)
        about = try c.decodeIfPresent(String.self, forKey: .about) ?? ""
        deathTip = try c.decodeIfPresent(String.self, forKey: .deathTip)
        unlockWave = try c.decodeIfPresent(Int.self, forKey: .unlockWave)
        coins = try c.decodeIfPresent(Int.self, forKey: .coins) ?? 10
        rangedThreat = try c.decodeIfPresent(Bool.self, forKey: .rangedThreat) ?? false
        contact = try c.decodeIfPresent(ContentStatus.self, forKey: .contact)
        damageTaken = try c.decodeIfPresent(CGFloat.self, forKey: .damageTaken) ?? 1
        elements = try c.decodeIfPresent([EnemyElement].self, forKey: .elements) ?? []
        immune = Set(try c.decodeIfPresent([StatusKind].self, forKey: .immune) ?? [])
        aimWeight = try c.decodeIfPresent(CGFloat.self, forKey: .aimWeight) ?? 1
        shield = try c.decodeIfPresent(Bool.self, forKey: .shield) ?? false
        raisable = try c.decodeIfPresent(Bool.self, forKey: .raisable) ?? true
        keepDistance = try c.decodeIfPresent(KeepDistance.self, forKey: .keepDistance)
        special = try c.decodeIfPresent(Special.self, forKey: .special)
        onDeath = try c.decodeIfPresent([DeathEffect].self, forKey: .onDeath) ?? []
        emerge = try c.decodeIfPresent(String.self, forKey: .emerge) ?? EnemyEmerge.defaultStyle

        // Статы 2.0.1/TS (статы врагов TS-предка первой игры): HP, скорость px/s и высота ×масштаб мира,
        // урон — контактный в секунду (удар раз в секунду), вес в рулетке спавна
        let k = EnemyType.worldScale
        let height: CGFloat = try c.decode(CGFloat.self, forKey: .height)
        let hp = try c.decode(Int.self, forKey: .hp)
        let speed: CGFloat = try c.decode(CGFloat.self, forKey: .speed)
        let damage = try c.decode(Int.self, forKey: .damage)
        // Без поля — 0,55 роста. Низкий враг (ниже ~50 px TS) так не достаёт: тела врага и героя упираются раньше
        let reach = try c.decodeIfPresent(CGFloat.self, forKey: .reach) ?? height * k * 0.55
        let weight = try c.decode(Double.self, forKey: .weight)
        let explodes = try c.decodeIfPresent(Bool.self, forKey: .explodesOnAttack) ?? false
        let ethereal = try c.decodeIfPresent(Bool.self, forKey: .ethereal) ?? false
        stats = Stats(maxHP: hp, speed: speed * k, damage: damage, height: height * k,
                      attackRange: reach, attackCooldown: 1.0, armor: 0,
                      spawnWeight: weight, unlockTime: 0, packSize: 1...1,
                      explodesOnAttack: explodes, isEthereal: ethereal)
    }
}

/// Файл `content/enemies.json`
struct EnemiesFile: Decodable {
    let enemies: [EnemyDef]
    /// Вид бонусного «золотого» врага события
    let golden: String
    /// Рыки врагов (звуки движка или файлы пакета): фоном, пока враги на карте, и крик блока `scream`; нет — тишина
    var roars: [String]?
}

extension EnemyElement: Decodable {}
