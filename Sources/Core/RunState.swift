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
        offer(taken: taken, loadout: nil, using: &rng)
    }
}

/// Цель забега: выдаётся в начале, награда — монеты, один раз за забег
struct RunGoal: Codable, Equatable {
    enum Kind: String, Codable { case reachWave, kills, elites, boss }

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
    /// Эволюции оружия этого забега: какое → в какое (`WeaponEvolution.apply`)
    var evolved: [String: String] = [:]
    /// Проклятия событий с оставшимся числом волн
    var curses: [ActiveCurse] = []
    /// Прошлое событие — чтобы не выпало подряд
    var lastEvent: String?
    /// Сочетания, о которых уже объявлено баннером
    var announced: Set<String> = []

    struct ActiveCurse {
        let effect: StatEffect
        var wavesLeft: Int
        /// Уже переведённые тексты
        let title: String
        let details: String
        let icon: String
        /// Откуда взялось — для записи забега (`RunSave`)
        var source: CurseSource?
    }

    /// Всё, что усиливает и ослабляет героя в забеге, по порядку: усиления, собранные сочетания, проклятия
    var effects: [StatEffect] {
        perks.map(\.def.effect) + SynergyDef.active(perks).compactMap(\.effect) + curses.map(\.effect)
    }

    /// Волна пройдена: проклятия короче на волну; true — какое-то кончилось (статы пересобрать)
    func waveCleared() -> Bool {
        let before = curses.count
        for i in curses.indices { curses[i].wavesLeft -= 1 }
        curses.removeAll { $0.wavesLeft <= 0 }
        return curses.count != before
    }

    /// Из него — всё повторяемое в забеге (`RunSeed`): погода, встречи, кто выйдет на волне, карточки усилений, события
    var seed = RunSeed.random()
    /// Сколько раз на этой волне уже тянули из ряда (`dice`)
    private var draws: [String: Int] = [:]
    /// Потрачено за забег — у забега недели свой кошелёк (`GameScene.purse`)
    var spent = 0

    /// Генератор для случая `stream` на волне: что выпадет, зависит только от зерна, волны и который это раз. Поэтому выход из игры
    /// карточки не перемешивает, а в забеге недели при тех же решениях у всех выпадает одно и то же
    func dice(_ stream: String, wave: Int) -> SeededGenerator {
        let key = "\(stream).\(wave)"
        defer { draws[key, default: 0] += 1 }
        return RunSeed.generator(seed, key, draws[key] ?? 0)
    }
    /// Волна, встреча которой уже сыграна (`RunSave.encounterWave`)
    var encounterWave: Int?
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
    /// Показанные, но не выбранные карточки усилений (`RunSave.pending`)
    var pending: PendingOffer?
    /// Босс этой волны побеждён, а выбор после него не закончен (`RunSave.afterBoss`)
    var afterBoss: Int?
    /// Забег начат с дальней волны и ещё добирает усиления (`perkChoice.catchUp`); nil — нечего
    var catchUp: CatchUp?
    /// Перевыбор усилений: сколько раз пользовались, что убрано и что отложено (`perkTools`)
    var tools = PerkToolState()
    /// Забег продолжен из записи: здоровье и оружие — оттуда (читает первая сцена, `GameScene+Resume`)
    var resumed: Resumed?

    struct Resumed {
        let hp: Int
        let weapons: [String]
        let weaponIndex: Int
    }

    init() {}
}

extension RunState.ActiveCurse {
    /// Проклятие исхода события; `wavesLeft` nil — полный срок. nil — такого в пакете нет
    init?(source: CurseSource, wavesLeft: Int? = nil, events: [RunEventDef]) {
        guard let event = events.first(where: { $0.id == source.event }), event.choices.indices.contains(source.choice),
              let outcomes = event.choices[source.choice].outcomes, outcomes.indices.contains(source.outcome),
              let curse = outcomes[source.outcome].curse else { return nil }
        self.init(effect: curse.effect, wavesLeft: wavesLeft ?? curse.waves, title: curse.title.map { L($0) } ?? L(event.title),
                  details: curse.details.map { L($0) } ?? event.choices[source.choice].details.map { L($0) } ?? "",
                  icon: curse.icon ?? event.icon, source: source)
    }
}
