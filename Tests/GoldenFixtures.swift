import Foundation

/// Слепки движка: базовый пакет (`assets/content`, демо-игра движка) — `Tests/Fixtures/base_*.golden.txt`.
/// Игра, которая берёт тесты слепков из engine/Tests, кладёт в свой таргет свой такой файл.
enum GoldenFixtures {
    static let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    static let prefix = "base"
}
