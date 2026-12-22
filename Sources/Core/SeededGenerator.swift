extension RandomNumberGenerator {
    // Сейчас это ровно то же, что `Double.random(in: 0..<1, using:)`, `Int.random(in: 0..<count, using:)` и `shuffled(using:)`,
    // но записанное здесь: способ стандартной библиотеки от версии Swift может смениться, а у забега недели (`WeeklyRun`)
    // карточки и враги обязаны совпасть и у тех, кто обновил игру, и у тех, кто нет

    /// Число от 0 до 1, без единицы
    mutating func unit() -> Double { Double(next() & (1 << 53 - 1)) * 0x1p-53 }

    /// Номер от 0 до `count` − 1 (способ Лемира, без перекоса); `count` ≥ 1
    mutating func index(_ count: Int) -> Int {
        let bound = UInt64(count)
        var wide = next().multipliedFullWidth(by: bound)
        if wide.low < bound {
            let floor = (0 &- bound) % bound
            while wide.low < floor { wide = next().multipliedFullWidth(by: bound) }
        }
        return Int(wide.high)
    }

    mutating func shuffled<T>(_ list: [T]) -> [T] {
        var list = list
        for i in list.indices.dropLast() { list.swapAt(i, i + index(list.count - i)) }
        return list
    }
}

/// Повторяемая случайность (SplitMix64): одно зерно — один и тот же ряд чисел на любом устройстве
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
