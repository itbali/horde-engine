import XCTest
import SpriteKit
@testable import HordeEngine

/// Слепки чисел игры (golden): текст сравнивается построчно с файлом `GoldenFixtures.directory/<prefix>_<name>.golden.txt`.
/// Где лежат слепки и как называются — решает игра: у движка — `Tests/GoldenFixtures.swift`, у игры со своим таргетом
/// тестов — свой файл с тем же `enum GoldenFixtures` (тесты движка берутся из engine/Tests, слепки — её).
/// Файла нет — тест записывает его и падает (перезапись после осознанной правки: удалить файл и прогнать тест).
enum Golden {
    static func check(_ lines: [String], name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let fixture = GoldenFixtures.directory.appendingPathComponent("\(GoldenFixtures.prefix)_\(name).golden.txt")
        let text = lines.joined(separator: "\n") + "\n"
        guard let golden = try? String(contentsOf: fixture, encoding: .utf8) else {
            try FileManager.default.createDirectory(at: fixture.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: fixture, atomically: true, encoding: .utf8)
            XCTFail("слепок записан: \(fixture.path) — прогоните ещё раз", file: file, line: line)
            return
        }
        let a = golden.split(separator: "\n", omittingEmptySubsequences: false)
        let b = text.split(separator: "\n", omittingEmptySubsequences: false)
        var diffs = 0
        for i in 0..<max(a.count, b.count) where diffs < 40 {
            let was = i < a.count ? String(a[i]) : "<нет>", now = i < b.count ? String(b[i]) : "<нет>"
            if was != now { XCTFail("\(name) строка \(i + 1):\n  было: \(was)\n  стало: \(now)", file: file, line: line); diffs += 1 }
        }
    }

    /// Все поля значения (через Mirror): числа с 4 знаками, остальное как есть
    static func fields(_ value: Any) -> String {
        Mirror(reflecting: value).children.map { child in "\(child.label ?? "?")=\(number(child.value))" }.joined(separator: " ")
    }

    static func number(_ value: Any) -> String {
        // Словари и множества — по порядку ключей (у Swift он случайный от запуска к запуску)
        let m = Mirror(reflecting: value)
        if m.displayStyle == .dictionary {
            return "[" + m.children.map { pair -> String in
                let kv = Array(Mirror(reflecting: pair.value).children)
                return "\(number(kv[0].value)): \(number(kv[1].value))"
            }.sorted().joined(separator: ", ") + "]"
        }
        if m.displayStyle == .set { return "[" + m.children.map { number($0.value) }.sorted().joined(separator: ", ") + "]" }
        switch value {
        case let x as CGFloat: return String(format: "%.4f", Double(x))
        case let x as Double: return String(format: "%.4f", x)
        case let x as Float: return String(format: "%.4f", Double(x))
        default: return "\(value)"
        }
    }

    /// Предсказуемый генератор (SplitMix64) — случайные функции движка в слепке
    struct RNG: RandomNumberGenerator {
        var state: UInt64
        init(_ seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Слепок пишется по-английски: тексты — ключи перевода
    static func english<T>(_ body: () throws -> T) rethrows -> T {
        let saved = Localization.choice
        Localization.choice = .en
        defer { Localization.choice = saved }
        return try body()
    }
}
