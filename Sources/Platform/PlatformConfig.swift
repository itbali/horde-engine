import Foundation

/// Службы платформы (просьба об оценке, «Поделиться», Game Center, напоминание о задании дня, облако) —
/// что включила игра в СВОЁМ `skin.json`. Нет поля — службы нет, игра ведёт себя как прежде.
/// Настройки не наследуются от базы движка: иначе пример демо-игры включился бы во всех играх на нём
struct PlatformConfig: Decodable {
    struct Share {
        /// Текст рядом с картинкой (ключ перевода)
        var title: String?
        /// Ссылка на игру; нет — картинка и текст без ссылки
        var url: URL?
    }

    struct Leaderboards {
        /// Лучшая волна обычного забега
        var bestWave: String?
        /// Очки задания дня (`DailyScore`)
        var daily: String?
        /// Больше всего убийств за один забег
        var kills: String?
        /// Очки забега недели (`WeeklyRun.points`): таблица, которая начинается заново в понедельник в 00:00 UTC
        var weekly: String?
    }

    struct Achievement {
        enum Kind: String { case wave, boss, kills, evolution, synergy, prestige, bestiary }
        enum Value: Equatable { case count(Int), id(String) }
        let id: String
        let kind: Kind
        let value: Value
    }

    struct GameCenter {
        var leaderboards = Leaderboards()
        var achievements: [Achievement] = []
    }

    struct Reminder {
        /// Час местного времени, 0…23
        var hour = 19
        /// Тексты (ключи перевода), по одному на день по кругу
        var texts: [String] = []
    }

    var review = false
    var share: Share?
    var gameCenter: GameCenter?
    var dailyReminder: Reminder?
    var cloudSave = false

    init() {}

    private struct Flag: Decodable { var enabled: Bool? }
    private struct RawShare: Decodable { var enabled: Bool?; var title: String?; var url: String? }
    private struct RawReminder: Decodable { var enabled: Bool?; var hour: Int?; var texts: [String]? }
    private struct RawGameCenter: Decodable {
        struct Boards: Decodable { var bestWave: String?; var daily: String?; var kills: String?; var weekly: String? }
        struct Achievement: Decodable {
            struct When: Decodable {
                let kind: String
                let value: PlatformConfig.Achievement.Value
                enum CodingKeys: String, CodingKey { case kind, value }
                init(from decoder: Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    kind = try c.decode(String.self, forKey: .kind)
                    if let n = try? c.decode(Int.self, forKey: .value) { value = .count(n) }
                    else { value = .id(try c.decode(String.self, forKey: .value)) }
                }
            }
            let id: String
            let when: When
        }
        var enabled: Bool?
        var leaderboards: Boards?
        var achievements: [Achievement]?
    }
    private enum CodingKeys: String, CodingKey { case review, share, gameCenter, dailyReminder, cloudSave }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        review = try c.decodeIfPresent(Flag.self, forKey: .review)?.enabled ?? false
        if let raw = try c.decodeIfPresent(RawShare.self, forKey: .share), raw.enabled != false {
            share = Share(title: raw.title, url: raw.url.flatMap { $0.isEmpty ? nil : URL(string: $0) })
        }
        if let raw = try c.decodeIfPresent(RawGameCenter.self, forKey: .gameCenter), raw.enabled != false {
            let boards = raw.leaderboards
            gameCenter = GameCenter(
                leaderboards: Leaderboards(bestWave: boards?.bestWave, daily: boards?.daily, kills: boards?.kills, weekly: boards?.weekly),
                achievements: (raw.achievements ?? []).compactMap { a in
                    guard let kind = Achievement.Kind(rawValue: a.when.kind) else {
                        assertionFailure("skin.json: достижение \(a.id) — неизвестный вид «\(a.when.kind)»")
                        return nil
                    }
                    return Achievement(id: a.id, kind: kind, value: a.when.value)
                })
        }
        if let raw = try c.decodeIfPresent(RawReminder.self, forKey: .dailyReminder), raw.enabled == true {
            dailyReminder = Reminder(hour: min(23, max(0, raw.hour ?? 19)), texts: raw.texts ?? [])
        }
        cloudSave = try c.decodeIfPresent(Bool.self, forKey: .cloudSave) ?? false
    }

    static var current: PlatformConfig { Skin.current.platform }

    /// Отладочный запуск по сценарию (`-demo…`, тесты): службы сами себя не показывают, чтобы не перекрыть экран.
    /// Без звука и с языком — запуск как у игрока. У игрока всегда false
    static let isScripted: Bool = {
        #if DEBUG
        let quiet: Set<String> = ["-demoMute", "-demoLang"]
        let process = ProcessInfo.processInfo
        return process.environment["XCTestConfigurationFilePath"] != nil
            || process.arguments.contains { $0.hasPrefix("-demo") && !quiet.contains($0) }
        #else
        return false
        #endif
    }()

    static func hasArgument(_ name: String) -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(name)
        #else
        return false
        #endif
    }
}
