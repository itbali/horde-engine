import Foundation

/// Незаконченный забег на диске (`rules.json` → `"resumeRun": true`): усиления, эволюции, проклятия, цель и здоровье.
/// Своя запись, отдельно от прогресса: в iCloud не идёт, сбрасывается вместе с сохранением. Пишется в начале и в конце
/// каждой волны, после выбора усиления и при уходе приложения в фон (`GameScene+Resume`). Волна, на которой прервались,
/// начинается заново, но здоровье остаётся как было, а гибель стирает запись сразу — закрыть игру ради спасения не выйдет
struct RunSave: Codable, Equatable {
    static let currentVersion = 1

    var version = Self.currentVersion
    /// Пакет игры: усиления и оружие чужого пакета не подойдут
    var pack: String
    var date: Date
    var playerClass: String?
    var prestige: Int
    /// Оружие забега до эволюций: лоадаут Арсенала мог поменяться
    var weapons: [String]
    var weaponIndex: Int
    /// С какой волны продолжать
    var wave: Int
    var hp: Int
    var maxHP: Int

    var perks: [String]
    var evolved: [String: String]
    var curses: [Curse]
    var lastEvent: String?
    var announced: [String]
    var goal: RunGoal?
    var goalProgress: Int
    var goalDone: Bool
    var firstWave: Int
    var countedForWeekly: Bool
    var revived: Bool
    /// Карточки, которые уже показаны, но не выбраны: выход из игры их не перемешивает
    var pending: PendingOffer?
    /// Побеждён босс этой волны, а выбор после него (усиление, класс, ветка) не закончен
    var afterBoss: Int?
    var tools: PerkToolState

    /// Итоги прошлых сцен забега и отрезок, который ещё не попал в историю (игру закрыли из системы)
    var kills: Int
    var coins: Int
    var bosses: Int
    var seconds: Int
    var segment: RunSegment?
    /// Зерно забега (`RunSeed`): после выхода из игры погода та же. Нет — запись старой версии
    var seed: UInt64?
    /// На какой волне встреча (`encounters.json`) уже сыграна: волна начнётся заново, а награда второй раз — нет
    var encounterWave: Int?
    /// Забег начат с дальней волны, усиления за неё выбраны не все. Нет — все или запись старой версии
    var catchUp: CatchUp?

    /// Проклятие события — ссылкой на пакет: эффект и тексты берутся оттуда
    struct Curse: Codable, Equatable {
        let source: CurseSource
        var wavesLeft: Int
    }
}

/// Откуда проклятие: событие пакета, номер варианта и номер исхода
struct CurseSource: Codable, Equatable {
    let event: String
    let choice: Int
    let outcome: Int
}

/// Предложенные карточки усилений
struct PendingOffer: Codable, Equatable {
    var perks: [String]
    /// Откуда выбор: wave, boss, catch_up (аналитика)
    var source: String
}

/// Выборы усилений за пропущенные волны: сколько уже сделано и сколько всего (`perkChoice.catchUp`)
struct CatchUp: Codable, Equatable {
    var taken = 0
    let total: Int
}

/// Отрезок забега — одна сцена: что записать в историю и счётчики в её конце
struct RunSegment: Codable, Equatable {
    var startWave: Int
    var endWave: Int
    var kills: Int
    var coins: Int
    var bosses: Int
    var seconds: Int
    var weapons: [String]
    var playerClass: String?
}

extension RunState {
    /// Конец сцены забега: недельные задания, история и рекорды, итоги забега
    func close(_ s: RunSegment, died: Bool, daily: Bool = false, dailyWon: Bool = false, record: Bool = true, weekly: Bool = false) {
        let week = WeeklyTasks.weekKey(Date())
        // «Продолжить» после босса — тот же забег: засчитываем его один раз, волны — от его начала
        if !daily, !weekly {
            if !countedForWeekly {
                countedForWeekly = true
                WeeklyTasks.record(.runs, amount: 1, state: &ProgressionStore.data.weekly, week: week)
            }
            WeeklyTasks.record(.reachWave, amount: s.endWave - (firstWave ?? s.startWave), state: &ProgressionStore.data.weekly, week: week)
        }
        // История забегов и рекорды (`RunHistory`) — до обнуления счётчиков
        if record {
            RunHistory.add(RunRecord(date: Date(), startWave: s.startWave, endWave: s.endWave, kills: s.kills, coins: s.coins,
                                     seconds: s.seconds, bosses: s.bosses, playerClass: s.playerClass, weapons: s.weapons,
                                     died: died, daily: daily, weekly: weekly ? true : nil), dailyWin: dailyWon)
        }
        // Итоги сцены — в итоги забега (`run_end` аналитики)
        kills += s.kills
        coins += s.coins
        bosses += s.bosses
        seconds += s.seconds
        ProgressionStore.data.totalKills += s.kills
    }

    /// Забег из записи. Незнакомые усиления, события и сочетания (их убрали из пакета) пропадают молча
    convenience init(save: RunSave) {
        self.init()
        perks = save.perks.compactMap(RunPerk.init(rawValue:))
        evolved = save.evolved.filter { WeaponType(rawValue: $0.key) != nil && WeaponType(rawValue: $0.value) != nil }
        let events = GameContent.current.windows
        curses = save.curses.compactMap { ActiveCurse(source: $0.source, wavesLeft: $0.wavesLeft, events: events) }
        lastEvent = save.lastEvent
        announced = Set(save.announced)
        goal = save.goal
        goalProgress = save.goalProgress
        goalDone = save.goalDone
        firstWave = save.firstWave
        countedForWeekly = save.countedForWeekly
        revived = save.revived
        kills = save.kills
        coins = save.coins
        bosses = save.bosses
        seconds = save.seconds
        pending = save.pending
        afterBoss = save.afterBoss
        tools = save.tools
        if let seed = save.seed { self.seed = seed }
        encounterWave = save.encounterWave
        catchUp = save.catchUp
        resumed = Resumed(hp: save.hp, weapons: save.weapons, weaponIndex: save.weaponIndex)
    }
}

/// Хранилище незаконченного забега
enum RunSaveStore {
    static let key = "run_in_progress"

    static var isEnabled: Bool { GameRules.current.resumeRun == true }

    /// Запись, которую можно продолжить: тот же пакет, класс и престиж, всё оружие на месте. Иначе nil
    static func current(_ defaults: UserDefaults = .standard) -> RunSave? {
        guard isEnabled, let raw = defaults.data(forKey: key), let save = try? JSONDecoder().decode(RunSave.self, from: raw),
              isValid(save, progress: ProgressionStore.data) else { return nil }
        return save
    }

    static func isValid(_ save: RunSave, progress: ProgressionData) -> Bool {
        save.version == RunSave.currentVersion && save.pack == Skin.current.id && save.wave >= 1 && save.hp > 0
            && save.playerClass == progress.selectedClass && save.prestige == progress.prestige
            && !save.weapons.isEmpty && save.weapons.allSatisfy { WeaponType(rawValue: $0) != nil }
    }

    static func write(_ save: RunSave, _ defaults: UserDefaults = .standard) {
        guard !ProgressionStore.savingDisabled, let raw = try? JSONEncoder().encode(save) else { return }
        defaults.set(raw, forKey: key)
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        guard !ProgressionStore.savingDisabled else { return }
        defaults.removeObject(forKey: key)
    }

    /// Забрать запись, чтобы продолжить: незаписанный отрезок — в историю
    static func take() -> (save: RunSave, run: RunState)? {
        guard var save = current() else { return nil }
        let run = RunState(save: save)
        if let segment = save.segment {
            // Закрыли, не убив никого (выбирали усиления), — в истории такому забегу делать нечего, как при выходе из паузы
            run.close(segment, died: false, record: segment.kills > 0)
            save.segment = nil
        }
        clear()
        return (save, run)
    }

    /// Игрок начал новый забег: прежний закончен — история, счётчики, аналитика и таблицы, как при выходе из паузы
    static func abandon() {
        guard let (save, run) = take() else { clear(); return }
        Telemetry.runEnd(result: .quit, startWave: save.firstWave, endWave: save.wave, seconds: run.seconds, kills: run.kills,
                         coins: run.coins, bosses: run.bosses, classID: save.playerClass, daily: false)
        GameCenter.shared?.runFinished(wave: save.wave, kills: run.kills)
        ProgressionStore.saveNow()
    }
}
