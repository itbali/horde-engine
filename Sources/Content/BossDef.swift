import SpriteKit

/// Механика босса — готовый блок поведения движка (`BossMechanics.swift`). Названия — по поведению (до 20.12.2026 —
/// по боссам первой игры, карта — docs/RENAMES.md); босс любой игры берёт любую (медведь-громила — `charge`).
/// Что делает каждая — `content/README.md`. Механика, которой здесь нет, — новый код.
enum BossMechanic: String, Decodable {
    /// Замах и рывок по стрелке
    case charge
    /// Прыжок на метку и подкрепление
    case leap_summon
    /// Огонь очередями и лазер по метке
    case gunner
    /// Кристальный импульс по огромной площади с замедлением
    case pulse
    /// Стоит на месте и рожает рой
    case brood
    /// Рожает рой, держится поодаль, отскакивает от подошедшего героя и стреляет очередью с места
    case brood_kite
    /// Зовёт орду на порогах здоровья (75%, 50%, 25%)
    case horde_call
    /// Заряжается и взрывается кольцом огня
    case fire_nova
    /// Ядовитая волна каждые три секунды
    case poison_wave
    /// Исчезает: неуязвим и быстрее, пока в фазе
    case phase
    /// Стреляет издали, вблизи бьёт оземь и оглушает
    case shooter_slam
    /// Мини-босс: рывок с тесаком и взмах вокруг себя
    case cleaver
    /// Мини-босс: выпускает стаю, раненый — сразу целую
    case pack_release
    /// Мини-босс: за щитом, зовёт подмогу в мегафон (щит опущен, пока кричит)
    case shield_shout
    /// Мини-босс: держится поодаль, огоньки-самонаводки, ядовитая лужа, телепорт
    case wisp_caster
}

/// Босс в пакете игры (`content/bosses.json`). Статы — в единицах TS 2.0.1, как у врагов (×масштаб мира)
final class BossDef: Decodable {
    struct Stats {
        let baseHP: Int
        let speed: CGFloat
        let damage: Int
        let height: CGFloat
        /// Кого и сколько призывает (nil — не призывает)
        let summons: (type: EnemyType, count: Int, interval: TimeInterval)?
        /// Проходит сквозь всё
        let isEthereal: Bool
        /// Атака накладывает статус на игрока
        let inflicts: (kind: StatusKind, duration: TimeInterval)?
    }

    /// Призыв по таймеру: кто, сколько и как часто
    struct Summons: Decodable {
        let enemy: String
        let count: Int
        let interval: TimeInterval
    }

    /// Как выходят призванные (любой механикой): предел живых, «прислуга», звук, вылупление
    struct SummonStyle: Decodable {
        /// Предел живых призванных из `summonPool` (nil — без предела)
        var cap: Int?
        /// Призванные — «прислуга»: 2 монеты, без вещей; в предел идут только они
        var minions = false
        /// Звук призыва и громкость
        var sound: String?
        var volume: Float = 0.6
        /// Призванный вылупляется из эффекта (кокон матки) и выходит на его 4-м кадре
        var birthEffect: String?

        init() {}
        private enum Keys: String, CodingKey { case cap, minions, sound, volume, birthEffect }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            cap = try c.decodeIfPresent(Int.self, forKey: .cap)
            minions = try c.decodeIfPresent(Bool.self, forKey: .minions) ?? false
            sound = try c.decodeIfPresent(String.self, forKey: .sound)
            volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? volume
            birthEffect = try c.decodeIfPresent(String.self, forKey: .birthEffect)
        }
    }

    /// Здоровье мини-босса: mul × (base + perWave × волна), волна — по кругу в пределах сотни (не меньше 5)
    struct MiniHP: Decodable {
        var mul: Double = 3
        var base: Double = 15
        var perWave: Double = 1

        init() {}
        private enum Keys: String, CodingKey { case mul, base, perWave }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            mul = try c.decodeIfPresent(Double.self, forKey: .mul) ?? mul
            base = try c.decodeIfPresent(Double.self, forKey: .base) ?? base
            perWave = try c.decodeIfPresent(Double.self, forKey: .perWave) ?? perWave
        }
    }

    /// Выстрел босса (механики shooter_slam, gunner, brood_kite): эффект снаряда и звук
    struct Shot: Decodable {
        var effect: String?
        var sound: String?
        var volume: Float = 0.7

        init() {}
        private enum Keys: String, CodingKey { case effect, sound, volume }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            effect = try c.decodeIfPresent(String.self, forKey: .effect)
            sound = try c.decodeIfPresent(String.self, forKey: .sound)
            volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? volume
        }
    }

    /// Удар по площади: эффект (нет — по статусу удара), звук (нет — общий взрыв), лужа крови
    struct Area: Decodable {
        var effect: String?
        var sound: String?
        var splat = false

        init() {}
        private enum Keys: String, CodingKey { case effect, sound, splat }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            effect = try c.decodeIfPresent(String.self, forKey: .effect)
            sound = try c.decodeIfPresent(String.self, forKey: .sound)
            splat = try c.decodeIfPresent(Bool.self, forKey: .splat) ?? false
        }
    }

    let id: String
    /// Картинки и кадры: `enemies/boss_<sprite>.webp`, `characters/boss_<sprite>/`, звук смерти
    /// `sfx/boss_death_<sprite>` (по умолчанию — id)
    let sprite: String
    let name: String
    let about: String
    /// Необязательно: ключ перевода — совет на экране гибели, если добил этот босс
    let deathTip: String?
    let mechanic: BossMechanic
    let summonsDef: Summons?
    /// Кого зовёт механика (повелитель орды: танк, бегуны, стайные — доли по порядку; мерзость — случайного)
    private let summonPoolIDs: [String]
    private(set) var summonPool: [EnemyType] = []
    let summonStyle: SummonStyle
    let miniHP: MiniHP
    /// Пороги здоровья для навыка (повелитель орды, король, капитан)
    let thresholds: [CGFloat]
    let keepDistance: EnemyDef.KeepDistance?
    let shield: Bool
    /// Доля роста здоровья с волной (ведьма — 0,5: на поздних волнах её заслоняет орда)
    let hpGrowth: CGFloat
    /// Вес цели для автоприцела; нет — 0,5 у мини-босса, 1 у большого
    let aimWeight: CGFloat?
    /// Стили рисованных меток (`telegraph_<стиль>`): стрелка и круг; нет — по id. `shout` — круг крика механики
    /// shield_shout (нет — как `circle`)
    let telegraphArrow: String
    let telegraphCircle: String
    let telegraphShout: String
    /// Звуки механики по событию (звук движка или файл пакета `sfx/<имя>`): `charge` — рывок (механики charge, cleaver) и отскок (brood_kite),
    /// `shout` — крик (shield_shout), `vanish` — исчезновение (wisp_caster, phase), `wisps` — огоньки (wisp_caster); нет — тишина
    let sounds: [String: String]
    static let soundCues: Set<String> = ["charge", "shout", "vanish", "wisps"]
    /// Туман исчезновения (механики wisp_caster — телепорт, phase — фаза): эффект (ряды `burst` и `loop`) и оттенок;
    /// нет — без тумана
    let mist: Mist?

    struct Mist: Decodable {
        let effect: String
        var tint: ContentColor?
    }
    let shot: Shot
    let area: Area
    /// Выход в кадре (`EnemyEmerge.boss(style:death:)`) и постановка смерти (`BossDeathScript.script(style:)`)
    let emerge: String
    let death: String
    /// Статы собираются после загрузки врагов (призыв ссылается на вид врага)
    private(set) var stats: Stats!

    private let hp: Int, speed: CGFloat, height: CGFloat, damage: Int
    private let ethereal: Bool
    private let inflicts: ContentStatus?

    private enum Keys: String, CodingKey {
        case id, sprite, name, about, deathTip, mechanic, summons, summonPool, summonStyle, miniHP, thresholds, keepDistance, shield, hpGrowth, aimWeight
        case telegraph, shot, area, emerge, death, mist, sounds, hp, speed, height, damage, ethereal, inflicts
    }
    private struct Telegraph: Decodable { var arrow: String?; var circle: String?; var shout: String? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        sprite = try c.decodeIfPresent(String.self, forKey: .sprite) ?? id
        name = try c.decode(String.self, forKey: .name)
        about = try c.decodeIfPresent(String.self, forKey: .about) ?? ""
        deathTip = try c.decodeIfPresent(String.self, forKey: .deathTip)
        mechanic = try c.decode(BossMechanic.self, forKey: .mechanic)
        summonsDef = try c.decodeIfPresent(Summons.self, forKey: .summons)
        summonPoolIDs = try c.decodeIfPresent([String].self, forKey: .summonPool) ?? summonsDef.map { [$0.enemy] } ?? []
        summonStyle = try c.decodeIfPresent(SummonStyle.self, forKey: .summonStyle) ?? SummonStyle()
        miniHP = try c.decodeIfPresent(MiniHP.self, forKey: .miniHP) ?? MiniHP()
        thresholds = try c.decodeIfPresent([CGFloat].self, forKey: .thresholds) ?? [0.75, 0.5, 0.25]
        keepDistance = try c.decodeIfPresent(EnemyDef.KeepDistance.self, forKey: .keepDistance)
        shield = try c.decodeIfPresent(Bool.self, forKey: .shield) ?? false
        hpGrowth = try c.decodeIfPresent(CGFloat.self, forKey: .hpGrowth) ?? 1
        aimWeight = try c.decodeIfPresent(CGFloat.self, forKey: .aimWeight)
        let telegraph = try c.decodeIfPresent(Telegraph.self, forKey: .telegraph)
        telegraphArrow = telegraph?.arrow ?? id
        telegraphCircle = telegraph?.circle ?? id
        telegraphShout = telegraph?.shout ?? telegraphCircle
        mist = try c.decodeIfPresent(Mist.self, forKey: .mist)
        sounds = try c.decodeIfPresent([String: String].self, forKey: .sounds) ?? [:]
        shot = try c.decodeIfPresent(Shot.self, forKey: .shot) ?? Shot()
        area = try c.decodeIfPresent(Area.self, forKey: .area) ?? Area()
        emerge = try c.decodeIfPresent(String.self, forKey: .emerge) ?? EnemyEmerge.bossDefaultStyle
        death = try c.decodeIfPresent(String.self, forKey: .death) ?? BossDeathScript.defaultStyle
        hp = try c.decode(Int.self, forKey: .hp)
        speed = try c.decode(CGFloat.self, forKey: .speed)
        height = try c.decode(CGFloat.self, forKey: .height)
        damage = try c.decode(Int.self, forKey: .damage)
        ethereal = try c.decodeIfPresent(Bool.self, forKey: .ethereal) ?? false
        inflicts = try c.decodeIfPresent(ContentStatus.self, forKey: .inflicts)
    }

    /// Статы 2.0.1/TS (статы TS-предка первой игры, §8.2 спеки): HP, скорость и высота ×1.32, урон — контактный в секунду
    func resolve(enemy: (String) -> EnemyDef?) throws {
        let k = EnemyType.worldScale
        var summons: (type: EnemyType, count: Int, interval: TimeInterval)?
        if let s = summonsDef {
            guard let def = enemy(s.enemy) else { throw ContentError.unknownID("bosses.\(id).summons", s.enemy) }
            summons = (EnemyType(def: def), s.count, s.interval)
        }
        summonPool = try summonPoolIDs.map { other in
            guard let def = enemy(other) else { throw ContentError.unknownID("bosses.\(id).summonPool", other) }
            return EnemyType(def: def)
        }
        stats = Stats(baseHP: hp, speed: speed * k, damage: damage, height: height * k, summons: summons,
                      isEthereal: ethereal, inflicts: inflicts.map { ($0.kind, $0.duration) })
    }
}

/// Файл `content/bosses.json`
struct BossesFile: Decodable {
    let bosses: [BossDef]
    /// Большие боссы по порядку: волна 10, 20, … (после последнего — по кругу)
    let rotation: [String]
    /// Мини-боссы по порядку: волна 5, 15, … (по кругу)
    let miniRotation: [String]
    /// Рыки боссов (звуки движка или файлы пакета): «BOSS IS COMING…» и выход босса; нет — тишина
    var roars: [String]?
}
