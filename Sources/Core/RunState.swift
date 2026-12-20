import CoreGraphics
import Foundation

/// Усиление забега: после каждого босса — выбор 1 из 3 (`PerkChoiceOverlay`). Действует до конца
/// забега (и после «Продолжить» — `RunState` переходит в новую сцену), в Armory и в меню теряется.
/// Список, значки, тексты, предел за забег и эффект (`StatEffect`) — пакет (`content/perks.json`); id в сохранение
/// не идёт. Как предлагаются (три разных, без взятых до предела) — код
struct RunPerk: RawRepresentable, Hashable, CaseIterable, CustomStringConvertible {
    let rawValue: String
    let def: PerkDef

    init?(rawValue: String) {
        guard let def = GameContent.current.perk(rawValue) else { return nil }
        self.init(def: def)
    }

    init(def: PerkDef) {
        rawValue = def.id
        self.def = def
    }

    /// Все усиления пакета в порядке файла (порядок важен: по нему тасует `offer`)
    static var allCases: [RunPerk] { GameContent.current.perks.map(RunPerk.init(def:)) }

    static func == (a: RunPerk, b: RunPerk) -> Bool { a.rawValue == b.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    var description: String { rawValue }

    var icon: String { def.icon }
    var title: String { L(def.title) }
    var details: String { L(def.details) }
    /// Сколько раз можно взять за забег (зомби-игра: «Жажда крови» и «Мина» — по одной, остальное — до 3;
    /// без предела «Тяжёлые патроны» за 10 боссов давали ×6 урона)
    var maxStacks: Int { def.maxStacks }

    func apply(to s: inout PlayerStats) { def.effect.apply(to: &s) }

    /// Три разных усиления на выбор (без взятых до предела)
    static func offer(taken: [RunPerk], using rng: inout some RandomNumberGenerator) -> [RunPerk] {
        let pool = allCases.filter { perk in taken.filter { $0 == perk }.count < perk.maxStacks }
        return Array(pool.shuffled(using: &rng).prefix(3))
    }
}

/// Цель забега: выдаётся в начале, награда — монеты, один раз за забег
struct RunGoal: Equatable {
    enum Kind: String { case reachWave, kills, elites, boss }

    let kind: Kind
    let target: Int
    let reward: Int

    var title: String {
        switch kind {
        case .reachWave: return L("Reach wave %d", target)
        case .kills: return L("Kill %d enemies", target)
        case .elites: return L("Kill %d elite enemies", target)
        case .boss: return L("Defeat a boss")
        }
    }

    /// Цель под стартовую волну (`rules.json` → `runGoals`): дойти на `reachAhead` волн дальше, убить N врагов,
    /// N элитных (со стартовой `elitesFromWave`) или босса (только если он не дальше `bossWithin` волн).
    /// Награда — по стартовой волне (дальше умножается Greed и т.д.)
    static func make(startWave: Int, using rng: inout some RandomNumberGenerator) -> RunGoal {
        let rules = GameRules.current.runGoals
        let waves = GameRules.current.waves
        let reward = rules.reward.int(startWave)
        var kinds: [Kind] = [.reachWave, .kills]
        if startWave >= rules.elitesFromWave { kinds.append(.elites) }
        if waves.nextBossWave(after: startWave) - startWave <= rules.bossWithin || waves.isBossWave(startWave) { kinds.append(.boss) }
        switch kinds.randomElement(using: &rng)! {
        case .reachWave: return RunGoal(kind: .reachWave, target: startWave + rules.reachAhead, reward: reward)
        case .kills: return RunGoal(kind: .kills, target: rules.kills.int(startWave), reward: reward)
        case .elites: return RunGoal(kind: .elites, target: GameRules.Step.at(rules.elites, wave: startWave), reward: reward)
        case .boss: return RunGoal(kind: .boss, target: 1, reward: reward)
        }
    }
}

/// Состояние забега, которое переходит в новую сцену после «Продолжить» (после босса сцена новая):
/// усиления, цель и её прогресс. «Заново», Armory и меню начинают с нового `RunState`
final class RunState {
    var perks: [RunPerk] = []
    var goal: RunGoal?
    var goalProgress = 0
    var goalDone = false
    /// Волна, с которой начался забег (после «Продолжить» сцена новая, а забег тот же)
    var firstWave: Int?
    /// Забег уже засчитан в недельное «сыграйте N забегов»
    var countedForWeekly = false
    /// Уже возрождался за видео (раз за забег, `Ads`)
    var revived = false
    /// Итоги всех сцен забега (до «Продолжить» и после) — для `run_end` аналитики (`Telemetry`)
    var kills = 0
    var coins = 0
    var bosses = 0
    var seconds = 0

    init() {}
}
