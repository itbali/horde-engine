import Foundation

/// Зерно забега: из него по отдельным рядам берётся всё, что должно повторяться, — погода, враги и усиления забега недели.
/// Ряд задаётся именем и номером (обычно волной), поэтому ответ зависит только от них, а не от того, что случалось раньше:
/// выход из игры погоду не перемешивает, а у забега недели (`WeeklyRun`) на волне N у всех одно и то же
enum RunSeed {
    static func random() -> UInt64 { UInt64.random(in: UInt64.min...UInt64.max) }

    /// Одно число того же потока — зерно для чужого генератора
    static func generatorValue(_ seed: UInt64, _ stream: String, _ index: Int = 0) -> UInt64 {
        var rng = generator(seed, stream, index)
        return rng.next()
    }

    /// FNV-1a: `Hasher` в каждом запуске свой, а нужен один и тот же ответ
    static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }

    static func generator(_ seed: UInt64, _ stream: String, _ index: Int = 0) -> SeededGenerator {
        var mix = SeededGenerator(seed: seed ^ hash(stream))
        var next = SeededGenerator(seed: mix.next() &+ UInt64(bitPattern: Int64(index)))
        return SeededGenerator(seed: next.next())
    }
}
