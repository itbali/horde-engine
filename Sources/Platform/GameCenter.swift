import GameKit
import UIKit

/// Очки задания дня для общей таблицы: выполнил — 10 000 и бонус за скорость, нет — доля задачи и убийства.
/// Любое выполненное выше любого невыполненного
enum DailyScore {
    static func points(won: Bool, progress: Int, target: Int, kills: Int, seconds: Int) -> Int {
        if won { return 10_000 + max(0, 3_600 - seconds) }
        let share = Double(min(progress, target)) / Double(max(1, target))
        return Int(share * 5_000) + min(max(0, kills), 4_999)
    }
}

/// Связь с сервисом: настоящая (`GameKitClient`), печать в лог (отладка) или запись для тестов
protocol GameCenterClient: AnyObject {
    var isAuthenticated: Bool { get }
    /// Чей это аккаунт: у другого игрока — свой счёт отправленного
    var playerKey: String? { get }
    /// `done(true)` — сервис принял
    func submit(score: Int, leaderboard: String, done: @escaping (Bool) -> Void)
    func unlock(achievement: String, done: @escaping (Bool) -> Void)
}

/// Таблицы рекордов и достижения (`skin.json` → `gameCenter`). Вход тихий: если система просит окно входа, оно
/// откроется только по кнопке в «Рекордах». Без входа и сети игра работает как прежде: лучшие результаты лежат в
/// очереди и уходят, когда связь появится. Отказ сервиса (нет такого id, нет прав) — запись остаётся в очереди,
/// игру это не трогает. Отладочные сборки и полигон ничего не отправляют
final class GameCenter {
    static let shared: GameCenter? = make()

    /// Что известно о прогрессе — по нему решается, какие достижения открыты
    struct Progress {
        var wave = 0
        var bosses: Set<String> = []
        var bossCount = 0
        var kills = 0
        var prestige = 0
        var bestiary = 0
        var evolutions: Set<String> = []
        var synergies: Set<String> = []
    }

    struct State: Codable, Equatable {
        /// Лучший ещё не принятый результат по таблице
        var scores: [String: Int] = [:]
        /// Результат задания дня: только за свой день, вчерашний в сегодняшнюю таблицу не идёт
        var daily: Int?
        var dailyDay: String?
        /// Лучшее принятое: слабее не отправляем
        var sent: [String: Int] = [:]
        var sentDaily: Int?
        var sentDailyDay: String?
        var pending: Set<String> = []
        var unlocked: Set<String> = []
        var evolutions: Set<String> = []
        var synergies: Set<String> = []
        var player: String?
        /// Результат забега недели — только за свою неделю. Поля, добавленные позже, — необязательные: иначе состояние
        /// прежней версии не прочтётся, и очередь пропадёт
        var weekly: Int?
        var weeklyWeek: String?
        var sentWeekly: Int?
        var sentWeeklyWeek: String?
    }

    /// Таблица, которая начинается заново: задание дня — каждый день, забег недели — каждую неделю
    private struct Recurring {
        let board: KeyPath<PlatformConfig.Leaderboards, String?>
        let points: WritableKeyPath<State, Int?>, period: WritableKeyPath<State, String?>
        let sent: WritableKeyPath<State, Int?>, sentPeriod: WritableKeyPath<State, String?>

        static let daily = Recurring(board: \.daily, points: \.daily, period: \.dailyDay, sent: \.sentDaily, sentPeriod: \.sentDailyDay)
        static let weekly = Recurring(board: \.weekly, points: \.weekly, period: \.weeklyWeek, sent: \.sentWeekly,
                                      sentPeriod: \.sentWeeklyWeek)
    }

    let config: PlatformConfig.GameCenter
    private let client: GameCenterClient
    private let defaults: UserDefaults
    private let key: String
    private(set) var state: State { didSet { if state != oldValue { save() } } }
    private var inFlight: Set<String> = []

    init(config: PlatformConfig.GameCenter, client: GameCenterClient, defaults: UserDefaults = .standard, key: String = "gamecenter_state") {
        self.config = config
        self.client = client
        self.defaults = defaults
        self.key = key
        state = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(state) { defaults.set(raw, forKey: key) }
    }

    private static func make() -> GameCenter? {
        guard let config = PlatformConfig.current.gameCenter else { return nil }
        #if DEBUG
        // Отладка: только `-gameCenterLog` — что ушло бы, печатается; настоящий сервис не трогается
        guard PlatformConfig.hasArgument("-gameCenterLog") else { return nil }
        return GameCenter(config: config, client: GameCenterLog(), key: "gamecenter_state_debug")
        #else
        return GameCenter(config: config, client: GameKitClient.shared)
        #endif
    }

    /// При запуске: вход и отправка накопленного
    static func start() {
        #if DEBUG
        if PlatformConfig.hasArgument("-demoGameCenter") { GameKitClient.shared.authenticate() }
        #endif
        guard let shared else { return }
        #if !DEBUG
        GameKitClient.shared.onLogin = { shared.sync() }
        GameKitClient.shared.authenticate()
        #endif
        shared.sync()
    }

    // MARK: Результаты

    func runFinished(wave: Int, kills: Int) {
        record(wave, on: config.leaderboards.bestWave)
        record(kills, on: config.leaderboards.kills)
        flush()
    }

    func dailyFinished(day: String, points: Int) { finished(.daily, period: day, points: points) }
    func weeklyFinished(week: String, points: Int) { finished(.weekly, period: week, points: points) }

    private func finished(_ kind: Recurring, period: String, points: Int) {
        guard config.leaderboards[keyPath: kind.board] != nil else { return }
        if state[keyPath: kind.period] != period {
            state[keyPath: kind.points] = nil
            state[keyPath: kind.period] = period
        }
        if state[keyPath: kind.sentPeriod] == period, let sent = state[keyPath: kind.sent], sent >= points { return }
        state[keyPath: kind.points] = max(state[keyPath: kind.points] ?? 0, points)
        flush()
    }

    func evolved(to weapon: String) { state.evolutions.insert(weapon) }
    func synergyReady(_ id: String) { state.synergies.insert(id) }

    private func record(_ value: Int, on board: String?) {
        guard let board, value > 0, value > state.sent[board] ?? 0 else { return }
        state.scores[board] = max(state.scores[board] ?? 0, value)
    }

    // MARK: Достижения

    static func isMet(_ a: PlatformConfig.Achievement, _ p: Progress) -> Bool {
        switch (a.kind, a.value) {
        case (.boss, .id(let id)): return p.bosses.contains(id)
        case (.evolution, .id(let id)): return p.evolutions.contains(id)
        case (.synergy, .id(let id)): return p.synergies.contains(id)
        case (_, .id): return false
        case (.wave, .count(let n)): return p.wave >= n
        case (.boss, .count(let n)): return p.bossCount >= n
        case (.kills, .count(let n)): return p.kills >= n
        case (.evolution, .count(let n)): return p.evolutions.count >= n
        case (.synergy, .count(let n)): return p.synergies.count >= n
        case (.prestige, .count(let n)): return p.prestige >= n
        case (.bestiary, .count(let n)): return p.bestiary >= n
        }
    }

    /// Открыть всё, что заслужено (и до появления Game Center тоже)
    func evaluate(_ progress: Progress) {
        var p = progress
        p.evolutions.formUnion(state.evolutions)
        p.synergies.formUnion(state.synergies)
        for a in config.achievements where !state.unlocked.contains(a.id) && !state.pending.contains(a.id) && Self.isMet(a, p) {
            state.pending.insert(a.id)
            Telemetry.achievementUnlocked(a.id)
        }
        flush()
    }

    // MARK: Отправка

    /// Прошлые рекорды, достижения и очередь — при запуске, входе и после облака
    func sync() {
        let records = RunHistory.records
        record(records.bestWave, on: config.leaderboards.bestWave)
        record(records.mostKills, on: config.leaderboards.kills)
        // Сыграл без сети или пришло из облака — лучший результат этой недели ещё не поздно отправить
        if let weekly = ProgressionStore.data.weeklyRun, let best = weekly.best, best > 0 { weeklyFinished(week: weekly.week, points: best) }
        evaluate(Self.currentProgress())
    }

    static func currentProgress() -> Progress {
        let data = ProgressionStore.data
        return Progress(wave: max(data.maxWaveReached, RunHistory.records.bestWave), bosses: Set(data.defeatedBosses),
                        bossCount: RunHistory.records.bosses, kills: data.totalKills, prestige: data.prestige,
                        bestiary: Bestiary.all.filter { Bestiary.isKnown($0, data: data) }.count)
    }

    func flush(today: String = DailyChallenge.todayKey, week: String = WeeklyRun.weekKey()) {
        // Вчерашнее в сегодняшнюю таблицу не идёт, прошлая неделя — в эту
        let recurring = [(Recurring.daily, today), (.weekly, week)]
        for (kind, now) in recurring {
            guard let period = state[keyPath: kind.period], period != now else { continue }
            state[keyPath: kind.points] = nil
            state[keyPath: kind.period] = nil
        }
        guard client.isAuthenticated else { return }
        if let player = client.playerKey, player != state.player {
            // Другой аккаунт: принятое прежним — не его
            if state.player != nil {
                for (board, value) in state.sent { state.scores[board] = max(state.scores[board] ?? 0, value) }
                state.pending.formUnion(state.unlocked)
                state.sent = [:]; state.unlocked = []
                for (kind, now) in recurring {
                    if let sent = state[keyPath: kind.sent], state[keyPath: kind.sentPeriod] == now {
                        state[keyPath: kind.points] = max(state[keyPath: kind.points] ?? 0, sent)
                        state[keyPath: kind.period] = now
                    }
                    state[keyPath: kind.sent] = nil
                    state[keyPath: kind.sentPeriod] = nil
                }
            }
            state.player = player
        }
        let player = state.player
        for (board, value) in state.scores where inFlight.insert(board).inserted {
            client.submit(score: value, leaderboard: board) { [weak self] ok in
                guard let self else { return }
                self.inFlight.remove(board)
                guard ok, self.state.player == player else { return }
                self.state.sent[board] = max(self.state.sent[board] ?? 0, value)
                if self.state.scores[board] == value { self.state.scores[board] = nil }
            }
        }
        for (kind, _) in recurring {
            guard let board = config.leaderboards[keyPath: kind.board], let points = state[keyPath: kind.points],
                  let period = state[keyPath: kind.period], inFlight.insert(board).inserted else { continue }
            client.submit(score: points, leaderboard: board) { [weak self] ok in
                guard let self else { return }
                self.inFlight.remove(board)
                guard ok, self.state.player == player else { return }
                self.state[keyPath: kind.sent] = points
                self.state[keyPath: kind.sentPeriod] = period
                if self.state[keyPath: kind.points] == points, self.state[keyPath: kind.period] == period { self.state[keyPath: kind.points] = nil }
            }
        }
        for id in state.pending where inFlight.insert(id).inserted {
            client.unlock(achievement: id) { [weak self] ok in
                guard let self else { return }
                self.inFlight.remove(id)
                guard ok, self.state.player == player else { return }
                self.state.pending.remove(id)
                self.state.unlocked.insert(id)
            }
        }
    }

    // MARK: Окно таблиц (кнопка в «Рекордах»)

    static var signInHint: [String] { [L("You are not signed in to Game Center."), L("Sign in: iOS Settings, Game Center.")] }

    /// false — игрок не вошёл, и окна входа система не дала: сказать, где войти (`signInHint`)
    static func openLeaderboards(from controller: UIViewController?) -> Bool {
        #if DEBUG
        // `-demoGameCenter` — настоящее окно из отладочной сборки (результаты при этом не отправляются)
        guard PlatformConfig.hasArgument("-demoGameCenter") else { return false }
        #endif
        return GameKitClient.shared.open(from: controller)
    }
}

#if DEBUG
/// Отладка `-gameCenterLog`: «сервис», который всё принимает и только печатает
final class GameCenterLog: GameCenterClient {
    let isAuthenticated = true
    let playerKey: String? = "debug"
    func submit(score: Int, leaderboard: String, done: @escaping (Bool) -> Void) {
        NSLog("[gamecenter] score %@ = %d", leaderboard, score)
        done(true)
    }
    func unlock(achievement: String, done: @escaping (Bool) -> Void) {
        NSLog("[gamecenter] achievement %@", achievement)
        done(true)
    }
}
#endif

final class GameKitClient: NSObject, GameCenterClient {
    static let shared = GameKitClient()
    var onLogin: (() -> Void)?
    /// Окно входа, которое предложила система: само не показывается
    private var login: UIViewController?

    var isAuthenticated: Bool { GKLocalPlayer.local.isAuthenticated }
    var playerKey: String? { isAuthenticated ? GKLocalPlayer.local.gamePlayerID : nil }

    func authenticate() {
        GKLocalPlayer.local.authenticateHandler = { [weak self] controller, error in
            self?.login = controller
            if let error { NSLog("[gamecenter] вход: %@", error.localizedDescription) }
            if GKLocalPlayer.local.isAuthenticated { self?.onLogin?() }
        }
    }

    func submit(score: Int, leaderboard: String, done: @escaping (Bool) -> Void) {
        GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [leaderboard]) { error in
            if let error { NSLog("[gamecenter] %@: %@", leaderboard, error.localizedDescription) }
            DispatchQueue.main.async { done(error == nil) }
        }
    }

    /// По одному: неизвестный id не должен задержать остальные
    func unlock(achievement: String, done: @escaping (Bool) -> Void) {
        let item = GKAchievement(identifier: achievement)
        item.percentComplete = 100
        item.showsCompletionBanner = true
        GKAchievement.report([item]) { error in
            if let error { NSLog("[gamecenter] %@: %@", achievement, error.localizedDescription) }
            DispatchQueue.main.async { done(error == nil) }
        }
    }

    func open(from controller: UIViewController?) -> Bool {
        guard let controller, controller.presentedViewController == nil else { return true }
        if isAuthenticated {
            // Не GKGameCenterViewController: с iOS 26 он устарел, а на iOS 27 его показ подвешивал игру. Плавающий значок
            // Access Point не включаем; на обработчик не опираемся — на iOS 26 он может не вызваться
            guard !GKAccessPoint.shared.isPresentingGameCenter else { return true }
            GKAccessPoint.shared.trigger(state: .leaderboards) {}
            return true
        }
        guard let login else { return false }
        // Окно входа одноразовое: второй показ того же контроллера недопустим
        self.login = nil
        controller.present(login, animated: true)
        return true
    }
}
