import CoreGraphics
import Foundation

/// Замедление в ключевые моменты (`rules.json` → `slowMotion`): последний враг волны, гибель босса, герой на грани.
/// Время мира идёт медленнее, интерфейс — как обычно. Чистая логика: сцена спрашивает масштаб времени на кадр
struct SlowMotion {
    enum Moment: String { case lastEnemy, bossDeath, nearDeath }

    /// Плавное возвращение к обычной скорости, с
    static let release: TimeInterval = 0.25

    private var scale: Double = 1
    private var remaining: TimeInterval = 0

    var isActive: Bool { remaining > 0 }

    /// Начать; более медленное не перебивается менее медленным
    mutating func start(scale newScale: Double, seconds: TimeInterval) {
        guard !isActive || newScale <= scale else { return }
        scale = max(0.05, min(1, newScale))
        remaining = max(0, seconds) + Self.release
    }

    /// Масштаб времени этого кадра; `dt` — настоящее время
    mutating func advance(_ dt: TimeInterval) -> Double {
        guard remaining > 0 else { return 1 }
        let now = remaining >= Self.release ? scale : 1 - (1 - scale) * remaining / Self.release
        remaining -= dt
        return now
    }

    mutating func stop() { remaining = 0 }
}

extension GameRules {
    struct SlowMotionRules: Decodable {
        let lastEnemy: Moment?
        let bossDeath: Moment?
        let nearDeath: NearDeath?

        struct Moment: Decodable {
            /// Скорость времени (0,3 — втрое медленнее) и сколько секунд
            let scale: Double
            let seconds: Double
        }

        struct NearDeath: Decodable {
            let scale: Double
            let seconds: Double
            /// Здоровье упало ниже этой доли; следующий раз — не раньше чем через `everySeconds`
            let below: Double
            let everySeconds: Double
        }

        func validate() throws {
            let all: [(String, Double, Double)] = [lastEnemy.map { ("lastEnemy", $0.scale, $0.seconds) }, bossDeath.map { ("bossDeath", $0.scale, $0.seconds) },
                                                   nearDeath.map { ("nearDeath", $0.scale, $0.seconds) }].compactMap { $0 }
            for (name, scale, seconds) in all where !(0.05...1).contains(scale) || !(0...5).contains(seconds) {
                throw ContentError.badFile("rules", "slowMotion.\(name): scale — от 0,05 до 1, seconds — от 0 до 5")
            }
        }
    }
}
