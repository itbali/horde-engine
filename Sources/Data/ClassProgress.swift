import CoreGraphics
import Foundation

// Развитие класса (18.12.2026, просьба владельца: «прокачка специального навыка класса и развилка
// специализации после 30го уровня. а после 100го дополнительная развилка»). Уровень — волна.
// Всё покупается и выбирается в Арсенале, вкладка CLASS; развилку можно взять и сразу после боссов
// 30-й и 100-й волны (окно выбора в бою).

/// Прокачка классового навыка (`SkillDef.requiredClass`): солдат — Ground Slam, инженер — Trap Mine
/// и Barricade, экспериментатор — Poison Cloud. Пять уровней за монеты, навсегда (престиж не сбрасывает).
enum ClassSkillUpgrade {
    static let maxLevel = 5

    /// Цена следующего уровня: 400, 800, 1600, 3200, 6400 — всего 12 400
    static func cost(atLevel level: Int) -> Int { 400 << max(0, min(level, maxLevel - 1)) }

    static func level(_ id: String, _ data: ProgressionData = ProgressionStore.data) -> Int {
        min(maxLevel, max(0, data.skillLevels[id] ?? 0))
    }

    /// Навыки класса — их и качаем (у инженера два)
    static func skills(for playerClass: PlayerClass) -> [SkillDef] {
        SkillDef.all.filter { $0.requiredClass == playerClass.rawValue }
    }

    /// Ground Slam: радиус +10%, оглушение +0,3 с, урон +8 за уровень (было 2 урона и 2 с)
    static func slam(_ level: Int) -> (radius: CGFloat, stun: TimeInterval, damage: Int) {
        (1 + 0.1 * CGFloat(level), 2 + 0.3 * TimeInterval(level), 2 + 8 * level)
    }

    /// Trap Mine: урон +25%, радиус взрыва +6% за уровень
    static func mine(_ level: Int) -> (damage: CGFloat, radius: CGFloat) {
        (1 + 0.25 * CGFloat(level), 1 + 0.06 * CGFloat(level))
    }

    /// Barricade: прочность +25% за уровень
    static func barricade(_ level: Int) -> CGFloat { 1 + 0.25 * CGFloat(level) }

    /// Poison Cloud: радиус +8%, держится на 2 с дольше за уровень (было 15 с)
    static func cloud(_ level: Int) -> (radius: CGFloat, duration: TimeInterval) {
        (1 + 0.08 * CGFloat(level), 15 + 2 * TimeInterval(level))
    }

    /// Что даёт уровень — для карточки: «Radius +30% · stun 2.9 s · damage 26». Вместе со специализациями
    /// (`mod`: Подрывник — радиус и урон удара, Оружейник — урон мины, Фортификатор — прочность стены)
    static func summary(_ id: String, level: Int, mod: SkillMod = SkillMod()) -> String {
        func pct(_ x: CGFloat) -> Int { Int(((x - 1) * 100).rounded()) }
        switch id {
        case "ground_slam":
            let s = slam(level)
            return L("Radius +%d%% · stun %.1f s · damage %d", pct(s.radius * (1 + mod.slamRadius)), s.stun,
                     Int((CGFloat(s.damage) * (1 + mod.slamDamage)).rounded()))
        case "trap_mine":
            let m = mine(level)
            return L("Damage +%d%% · blast radius +%d%%", pct(m.damage * (1 + mod.mineDamage)), pct(m.radius))
        case "barricade":
            return L("Durability +%d%%", pct(barricade(level) * (1 + mod.wallDurability)))
        case "poison_cloud":
            let c = cloud(level)
            return L("Radius +%d%% · lasts %d s", pct(c.radius), Int(c.duration))
        default:
            return ""
        }
    }
}

/// Как специализация меняет классовый навык (вторая просьба владельца 18.12.2026: «каждая профессия меняет особый
/// навык на твое усмотрение»). Поля выбранных специализаций складываются: 30-я + 100-я её ветки.
struct SkillMod: Equatable {
    // Удар оземь (солдат)
    /// +доля радиуса и урона удара
    var slamRadius: CGFloat = 0
    var slamDamage: CGFloat = 0
    /// Удар перезаряжает оружие
    var slamReload = false
    /// Ярость после удара, с: темп огня и бег ×1,5 (как стимулятор)
    var slamFrenzy: TimeInterval = 0
    /// Задетые получают больше урона 5 с (+доля)
    var slamExpose: CGFloat = 0
    /// После удара герой получает вдвое меньше урона, с
    var slamGuard: TimeInterval = 0
    /// Второй удар через 0,6 с
    var slamAftershock = false
    /// Обычные враги (не боссы) с долей здоровья ниже этой — насмерть
    var slamExecute: CGFloat = 0
    // Мина и баррикада (инженер)
    var mineDamage: CGFloat = 0
    /// Сколько раз мина взводится снова после взрыва
    var mineRearm = 0
    /// Задетые взрывом замерзают, с
    var mineFreeze: TimeInterval = 0
    /// Взрыв мины даёт ещё столько малых вокруг
    var mineCluster = 0
    var wallDurability: CGFloat = 0
    /// Стена чинится: доля прочности в секунду
    var wallRepair: CGFloat = 0
    /// Шипы: враги вплотную к стене получают урон
    var wallSpikes = false
    /// Стена лечит героя рядом
    var wallHeal = false
    /// Стена стреляет, как турель
    var wallTurret = false
    // Ядовитое облако (экспериментатор)
    /// Враги внутри замедлены
    var cloudSlow = false
    /// Герой внутри лечится: доля здоровья в секунду
    var cloudHeal: CGFloat = 0
    /// Облако идёт за героем
    var cloudFollow = false
    /// Враги внутри получают больше урона (+доля)
    var cloudExpose: CGFloat = 0
    /// Герой внутри — в ярости
    var cloudFrenzy = false
    /// Герой внутри получает вдвое меньше урона
    var cloudGuard = false

    static func + (a: SkillMod, b: SkillMod) -> SkillMod {
        var r = a
        r.slamRadius += b.slamRadius; r.slamDamage += b.slamDamage; r.slamReload = a.slamReload || b.slamReload
        r.slamFrenzy += b.slamFrenzy; r.slamExpose += b.slamExpose; r.slamGuard += b.slamGuard
        r.slamAftershock = a.slamAftershock || b.slamAftershock; r.slamExecute = max(a.slamExecute, b.slamExecute)
        r.mineDamage += b.mineDamage; r.mineRearm += b.mineRearm; r.mineFreeze += b.mineFreeze
        r.mineCluster += b.mineCluster; r.wallDurability += b.wallDurability; r.wallRepair += b.wallRepair
        r.wallSpikes = a.wallSpikes || b.wallSpikes; r.wallHeal = a.wallHeal || b.wallHeal
        r.wallTurret = a.wallTurret || b.wallTurret
        r.cloudSlow = a.cloudSlow || b.cloudSlow; r.cloudHeal += b.cloudHeal; r.cloudFollow = a.cloudFollow || b.cloudFollow
        r.cloudExpose += b.cloudExpose; r.cloudFrenzy = a.cloudFrenzy || b.cloudFrenzy; r.cloudGuard = a.cloudGuard || b.cloudGuard
        return r
    }
}

/// Специализация класса: на развилке после 30-й волны — одна из двух, после 100-й — одна из двух своих для
/// выбранной на 30-й (`parent`; вторая просьба владельца: «развилка после 100-й должна зависеть от прошлой
/// профессии, по 2 на каждую предыдущую»). Бонус — характеристики, как у сет-бонусов (`ItemStats`), складывается
/// с экипировкой в `PlayerStatsBuilder`, и изменение классового навыка (`skill`, `skillNote` — строка на карточке).
/// Сила по весам `ItemStats.power`: развилка 30-й ≈ 25–30 (как бонусы сета), 100-й ≈ 37–47. Урон в секунду
/// с винтовкой — тест `testSpecDamagePerSecond` (по путям 30-я + 100-я)
struct ClassSpec: Equatable {
    let id: String
    /// Класс, к которому относится (id из пакета)
    let classID: String
    let tier: Int
    /// Для 100-й: специализация 30-й, из которой она растёт
    var parent: String? = nil
    let name: String
    let description: String
    let stats: ItemStats
    let skillNote: String
    let skill: SkillMod

    /// Значок `assets/classes/spec_<id>`
    var icon: String { "spec_" + id }
    var playerClass: PlayerClass { PlayerClass(rawValue: classID)! }

    static func == (a: ClassSpec, b: ClassSpec) -> Bool { a.id == b.id }
}

enum ClassSpecs {
    /// Ярусы развилок — волны (`rules.json` → `progression.specTiers`; зомби-игра: 30 и 100). Первый — выбор из
    /// вариантов класса, каждый следующий — из веток выбранного на предыдущем
    static var tiers: [Int] { GameRules.current.progression.specTiers }

    /// Ярус перед `tier` (nil — это первый)
    private static func parentTier(of tier: Int) -> Int? { tiers.last { $0 < tier } }

    /// Развилки всех классов пакета (`content/classes.json`, `specs` каждого класса)
    static var all: [ClassSpec] { GameContent.current.classSpecs }

    static func named(_ id: String) -> ClassSpec? { all.first { $0.id == id } }

    /// Варианты развилки: на первом ярусе (зомби-игра: 30-я) — варианты класса; на следующих (100-я) — ветки
    /// выбранной на предыдущем (без неё — пусто)
    static func options(_ playerClass: PlayerClass, tier: Int, _ data: ProgressionData = ProgressionStore.data) -> [ClassSpec] {
        guard let parentTier = parentTier(of: tier) else { return all.filter { $0.classID == playerClass.rawValue && $0.tier == tier } }
        guard let parent = chosen(playerClass, tier: parentTier, data) else { return [] }
        return children(of: parent)
    }

    static func children(of parent: ClassSpec) -> [ClassSpec] { all.filter { $0.parent == parent.id } }

    /// Развилка открыта, когда волна `tier` пройдена: начата следующая или только что побеждён её босс
    /// (`completedWave`). После престижа — все: он сбрасывает `maxWaveReached` (у зомби-игры возможен только с сотой).
    /// Следующий ярус — ещё и только при выбранном предыдущем (его варианты растут из него)
    static func isUnlocked(tier: Int, _ data: ProgressionData = ProgressionStore.data, completedWave: Int = 0) -> Bool {
        data.prestige > 0 || data.maxWaveReached > tier || completedWave >= tier
    }

    /// Ключ выбора (в сохранении — не менять): «soldier_30», «soldier_100_assault» — у каждой ветки 30-й свой выбор
    /// на 100-й, поэтому при смене 30-й и возврате прежний выбор 100-й сохраняется
    private static func key(_ playerClass: PlayerClass, _ tier: Int, parent: String? = nil) -> String {
        "\(playerClass.rawValue)_\(tier)" + (parent.map { "_" + $0 } ?? "")
    }

    /// Ключ, под которым хранится выбор этой специализации (`-demoSpecs`, DEV-панель: выбор без волны и монет)
    static func storageKey(for spec: ClassSpec) -> String { key(spec.playerClass, spec.tier, parent: spec.parent) }

    static func chosen(_ playerClass: PlayerClass, tier: Int, _ data: ProgressionData = ProgressionStore.data) -> ClassSpec? {
        func valid(_ id: String?) -> ClassSpec? {
            id.flatMap(named).flatMap { $0.classID == playerClass.rawValue && $0.tier == tier ? $0 : nil }
        }
        guard let parentTier = parentTier(of: tier) else { return valid(data.specChoices[key(playerClass, tier)]) }
        guard let parent = chosen(playerClass, tier: parentTier, data) else { return nil }
        if let spec = valid(data.specChoices[key(playerClass, tier, parent: parent.id)]) { return spec }
        // Сохранения до дерева (18.12.2026): «soldier_100» без ветки — годен, если растёт из выбранной на 30-й
        if let legacy = valid(data.specChoices[key(playerClass, tier)]), legacy.parent == parent.id { return legacy }
        return nil
    }

    /// Развилки, которые открыты, а выбора нет — окно выбора после босса и метка на вкладке CLASS.
    /// Следующий ярус без выбора предыдущего не ждёт: сначала предыдущий
    static func pendingTiers(_ playerClass: PlayerClass?, _ data: ProgressionData = ProgressionStore.data,
                             completedWave: Int = 0) -> [Int] {
        guard let playerClass else { return [] }
        return tiers.filter {
            isUnlocked(tier: $0, data, completedWave: completedWave) && chosen(playerClass, tier: $0, data) == nil
                && !options(playerClass, tier: $0, data).isEmpty
        }
    }

    /// Выбранные специализации класса (по ярусам: 30-я и 100-я её ветки)
    static func path(_ playerClass: PlayerClass?, _ data: ProgressionData = ProgressionStore.data) -> [ClassSpec] {
        guard let playerClass else { return [] }
        return tiers.compactMap { chosen(playerClass, tier: $0, data) }
    }

    /// Сумма бонусов выбранных специализаций класса
    static func bonus(_ playerClass: PlayerClass?, _ data: ProgressionData = ProgressionStore.data) -> ItemStats {
        path(playerClass, data).map(\.stats).reduce(.zero, +)
    }

    /// Изменения классового навыка от выбранных специализаций
    static func skillMod(_ playerClass: PlayerClass?, _ data: ProgressionData = ProgressionStore.data) -> SkillMod {
        path(playerClass, data).map(\.skill).reduce(SkillMod(), +)
    }

    /// Сменить выбор: первый — даром, потом — за монеты по ярусу (`progression.respecCosts`; зомби-игра: 30-я — 1500,
    /// 100-я — 5000)
    static func respecCost(tier: Int) -> Int {
        let p = GameRules.current.progression
        return p.respecCosts[max(0, p.specTiers.lastIndex { $0 <= tier } ?? 0)]
    }

    /// Выбрать специализацию: false — развилка закрыта, вариант не из этой ветки, уже выбрана эта же или не хватает
    /// монет на смену
    @discardableResult
    static func choose(_ spec: ClassSpec, _ data: inout ProgressionData, completedWave: Int = 0) -> Bool {
        guard isUnlocked(tier: spec.tier, data, completedWave: completedWave),
              options(spec.playerClass, tier: spec.tier, data).contains(spec) else { return false }
        let current = chosen(spec.playerClass, tier: spec.tier, data)
        if current == spec { return false }
        if current != nil {
            let cost = respecCost(tier: spec.tier)
            guard data.coins >= cost else { return false }
            data.coins -= cost
        }
        data.specChoices[key(spec.playerClass, spec.tier, parent: spec.parent)] = spec.id
        return true
    }
}
