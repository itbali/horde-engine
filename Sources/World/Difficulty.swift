import CoreGraphics

/// Рост сложности по волнам — числа из пакета (`rules.json` → `difficulty`, `GameRules.Difficulty`). У зомби-игры:
/// до 30-й волны — как в 2.0.1/TS: HP и урон ×(1 + 0,01·(волна−1)), по одному врагу за такт спавна, элит нет.
/// Дальше прокачка и вещи игрока растут быстрее линии, поэтому сверху добавлен квадратичный рост, спавн пачками
/// и элитные враги (замер — DECISIONS).
enum Difficulty {
    private static var rules: GameRules.Difficulty { GameRules.current.difficulty }

    /// С какой волны включается поздняя добавка
    static var lateStart: Int { rules.lateStart }

    private static func late(_ wave: Int) -> CGFloat {
        let w = CGFloat(max(0, wave - lateStart))
        return CGFloat(rules.lateQuadratic) * w * w
    }

    /// Множитель HP врагов и боссов (зомби-игра: волна 50 — ×1,61, 85 — ×2,75, 100 — ×3,46)
    static func hpMod(wave: Int) -> CGFloat {
        1 + CGFloat(rules.perWave) * CGFloat(max(0, wave - 1)) + late(wave)
    }

    /// Множитель урона: поздняя добавка — её долей `lateDamageShare` (зомби-игра: вполовину, волна 85 — ×2,3)
    static func damageMod(wave: Int) -> CGFloat {
        1 + CGFloat(rules.perWave) * CGFloat(max(0, wave - 1)) + late(wave) * CGFloat(rules.lateDamageShare)
    }

    /// Сколько врагов выходит за один такт спавна: +1 каждые `batchEvery` волн после `lateStart`
    /// (зомби-игра: 1 до 89-й волны, 2 — с 90-й, 3 — со 150-й)
    static func spawnBatch(wave: Int) -> Int {
        1 + max(0, wave - lateStart) / rules.batchEvery
    }

    /// Шанс элитного врага (зомби-игра: с 21-й волны +0,3% за волну, не больше 15%)
    static func eliteChance(wave: Int) -> Double {
        min(rules.elite.maxChance, Double(max(0, wave - rules.elite.fromWave)) * rules.elite.perWave)
    }

    /// Элита (зомби-игра: ×3 HP, ×1,4 урона, на четверть крупнее, втрое больше монет)
    static var eliteHP: CGFloat { CGFloat(rules.elite.hp) }
    static var eliteDamage: CGFloat { CGFloat(rules.elite.damage) }
    static var eliteScale: CGFloat { CGFloat(rules.elite.scale) }
    static var eliteCoins: Int { rules.elite.coins }
}
