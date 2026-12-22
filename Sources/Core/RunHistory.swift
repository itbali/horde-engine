import Foundation

/// Один забег: с какой волны начал, до какой дошёл, убийства, монеты, время, класс, стволы.
struct RunRecord: Codable, Equatable {
    var date: Date
    var startWave: Int
    var endWave: Int
    var kills: Int
    var coins: Int
    var seconds: Int
    var bosses: Int
    var playerClass: String?
    var weapons: [String]
    /// Погиб (иначе вышел сам — из паузы или после победы над боссом)
    var died: Bool
    /// Ежедневное испытание (`DailyChallenge`)
    var daily: Bool = false
    /// Забег недели (`WeeklyRun`). Необязательное: в прежних записях поля нет, а без него не прочлась бы вся история
    var weekly: Bool? = nil
}

/// Рекорды по истории (наше, в 2.0.1 было только «Best: Wave N | coins | kills» в меню)
struct RunRecords: Equatable {
    var runs = 0
    var bestWave = 0
    var mostKills = 0
    var mostCoins = 0
    var longestSeconds = 0
    var bosses = 0
    var totalSeconds = 0
    var dailyWins = 0
}

/// История забегов: последние `limit` штук, отдельно от прогресса (ключ `zs_run_history`).
/// Рекорды копятся за всё время и не теряются, когда старые забеги вытесняются из списка.
enum RunHistory {
    static let limit = 50
    private static let runsKey = "zs_run_history"

    struct Stored: Codable {
        var runs: [RunRecord] = []
        var runsTotal = 0
        var bestWave = 0
        var mostKills = 0
        var mostCoins = 0
        var longestSeconds = 0
        var bosses = 0
        var totalSeconds = 0
        var dailyWins = 0
    }

    private(set) static var stored: Stored = load()

    static var runs: [RunRecord] { stored.runs }

    static var records: RunRecords {
        RunRecords(runs: stored.runsTotal, bestWave: stored.bestWave, mostKills: stored.mostKills,
                   mostCoins: stored.mostCoins, longestSeconds: stored.longestSeconds, bosses: stored.bosses,
                   totalSeconds: stored.totalSeconds, dailyWins: stored.dailyWins)
    }

    /// Добавить забег в историю (новые — первыми) и обновить рекорды. Чистая функция — для тестов
    static func adding(_ run: RunRecord, to s: Stored, dailyWin: Bool = false) -> Stored {
        var s = s
        s.runs.insert(run, at: 0)
        if s.runs.count > limit { s.runs.removeLast(s.runs.count - limit) }
        s.runsTotal += 1
        // Волну задания дня выбирает игра — в рекорд волны она не идёт
        if !run.daily, run.weekly != true { s.bestWave = max(s.bestWave, run.endWave) }
        // В забеге недели герой чужой: рекорды там свои (`WeeklyRunState`)
        if run.weekly != true {
            s.mostKills = max(s.mostKills, run.kills)
            s.mostCoins = max(s.mostCoins, run.coins)
            s.longestSeconds = max(s.longestSeconds, run.seconds)
        }
        s.bosses += run.bosses
        s.totalSeconds += run.seconds
        if dailyWin { s.dailyWins += 1 }
        return s
    }

    static func add(_ run: RunRecord, dailyWin: Bool = false) {
        stored = adding(run, to: stored, dailyWin: dailyWin)
        save()
    }

    #if DEBUG
    /// Выход из полигона (`Sandbox`): история и рекорды — как до входа
    static func debugRestore(_ snapshot: Stored) { stored = snapshot }
    #endif

    /// Сохранение из облака (`CloudSave`)
    static func replace(with other: Stored) {
        stored = other
        save()
    }

    /// NEW GAME — история и рекорды тоже с нуля
    static func reset() {
        stored = Stored()
        save()
    }

    private static func load() -> Stored {
        guard let raw = UserDefaults.standard.data(forKey: runsKey),
              let decoded = try? JSONDecoder().decode(Stored.self, from: raw) else { return Stored() }
        return decoded
    }

    private static func save() {
        guard !ProgressionStore.savingDisabled, let raw = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(raw, forKey: runsKey)
    }
}
