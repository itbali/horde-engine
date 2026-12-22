import XCTest
import SpriteKit
@testable import HordeEngine

/// Слепок правил игры, которые до 20.12.2026 жили в коде движка: вещи и комплекты, дроп, усиления и цели забега,
/// недельные задания, задание дня, мастерство и престиж, волны и сложность, способности, статусы, баффы,
/// стартовое сохранение. Записан до переноса этих правил в данные пакета — расхождение значит, что игра поменялась.
final class RulesGoldenTests: XCTestCase {

    func testUnchanged() throws {
        try Golden.english { try Golden.check(dump(), name: "rules") }
    }

    private func f(_ v: Double) -> String { String(format: "%.4f", v) }
    private func f(_ v: CGFloat) -> String { String(format: "%.4f", Double(v)) }

    private func item(_ i: GameItem) -> String {
        "\(i.templateId)/\(i.rarity.rawValue)/\(i.type.rawValue)/\(i.set?.rawValue ?? "-")/v\(i.value) " + Golden.fields(i.stats)
    }

    private func dump() -> [String] {
        var out: [String] = []
        let waves = [1, 2, 5, 9, 10, 11, 15, 20, 21, 25, 29, 30, 31, 40, 41, 50, 60, 75, 99, 100, 101, 150, 200]

        // Вещи и комплекты
        out.append("items=\(ItemTemplate.all.count)")
        for t in ItemTemplate.all {
            out.append("item \(t.id): name=\(t.name) desc=\(t.description) type=\(t.type.rawValue) rarity=\(t.rarity.rawValue) "
                       + "value=\(t.baseValue) set=\(t.set?.rawValue ?? "-") icon=\(t.iconName) " + Golden.fields(t.stats))
        }
        out.append("itemTypes=" + ItemType.allCases.map(\.rawValue).joined(separator: ","))
        out.append("rarities=" + ItemRarity.allCases.map(\.rawValue).joined(separator: ","))
        out.append("sets offClass=\(f(EquipmentSets.offClassMultiplier)) setReward=\(HordeEngine.Collection.setReward)")
        for s in EquipmentSets.all {
            out.append("set \(s.id.rawValue): name=\(s.name) class=\(s.targetClass ?? "-") pieces="
                       + HordeEngine.Collection.pieces(of: s.id).joined(separator: ","))
            for tier in s.bonuses { out.append("set \(s.id.rawValue) tier: " + Golden.fields(tier)) }
        }
        for key in ItemStats.fields.map(\.key) {
            out.append("stat \(key): name=\(ItemStats.statName(key)) text=\(ItemStats.statText(key, 0.12)) short=\(ItemStats.shortText(key, 0.12))")
        }

        // Дроп
        out.append("dropChance=" + waves.map { f(ItemGenerator.enemyDropChance(wave: $0)) }.joined(separator: ","))
        out.append("modifierRange=\(f(ItemGenerator.modifierRange.lowerBound))...\(f(ItemGenerator.modifierRange.upperBound))")
        for seed: UInt64 in [1, 2, 3, 42] {
            var rng = Golden.RNG(seed)
            let drops = [5, 30, 90].map { ItemGenerator.enemyDrop(wave: $0, rng: &rng).map(item) ?? "-" }
            out.append("drop seed\(seed): " + drops.joined(separator: " | "))
            for cls in [nil] + PlayerClass.allCases.map(\.rawValue) {
                out.append("bossDrops seed\(seed) \(cls ?? "none"): " + ItemGenerator.bossDrops(playerClassRaw: cls, rng: &rng).map(item).joined(separator: " | "))
            }
            out.append("random seed\(seed): " + item(ItemGenerator.random(allowed: Set(ItemRarity.allCases), rng: &rng)))
        }

        // Усиления и цели забега
        for p in RunPerk.allCases {
            var stats = PlayerStatsBuilder.build(playerClass: nil, upgrades: [:], equipped: [], prestige: 0, classKills: [:], specs: ItemStats())
            p.apply(to: &stats)
            out.append("perk \(p.rawValue): icon=\(p.icon) title=\(p.title) details=\(p.details) max=\(p.maxStacks) -> " + Golden.fields(stats))
        }
        for seed: UInt64 in [1, 7] {
            var rng = Golden.RNG(seed)
            var taken: [RunPerk] = []
            var offers: [String] = []
            for _ in 0..<8 {
                let offer = RunPerk.offer(taken: taken, using: &rng)
                offers.append(offer.map(\.rawValue).joined(separator: "+"))
                if let first = offer.first { taken.append(first) }
            }
            out.append("perkOffers seed\(seed): " + offers.joined(separator: " "))
        }
        for seed: UInt64 in [1, 2, 3] {
            var rng = Golden.RNG(seed)
            out.append("goals seed\(seed): " + waves.map { w in
                let g = RunGoal.make(startWave: w, using: &rng)
                return "\(w):\(g.kind.rawValue)/\(g.target)/\(g.reward)"
            }.joined(separator: " "))
        }
        out.append("goalTitles: " + [RunGoal(kind: .reachWave, target: 5, reward: 1), RunGoal(kind: .kills, target: 120, reward: 1),
                                    RunGoal(kind: .elites, target: 3, reward: 1), RunGoal(kind: .boss, target: 1, reward: 1)]
            .map(\.title).joined(separator: " | "))

        // Недельные задания, задание дня, серия
        for week in ["2026-W51", "2026-W52", "2027-W01", "2027-W02", "2027-W10", "2027-W33"] {
            out.append("weekly \(week): " + WeeklyTasks.tasks(week: week).map { "\($0.id)/\($0.goal)/\($0.reward) \($0.title)" }.joined(separator: " | "))
        }
        out.append("daily bossWarmup=\(DailyChallenge.bossWarmup) killSeconds=\(DailyChallenge.killSeconds) maxKill=\(DailyChallenge.maxKillTarget)")
        for r in DailyChallenge.Rule.allCases {
            out.append("dailyRule \(r.rawValue): \(r.title) — \(r.details) killTarget="
                       + [1, 10, 30, 60].map { "\(DailyChallenge.killTarget(wave: $0, rule: r, seconds: 100))" }.joined(separator: ","))
        }
        for day in ["2026-12-20", "2026-12-21", "2027-01-01", "2027-03-15", "2027-07-04"] {
            for maxWave in [1, 12, 60] {
                let d = DailyChallenge.forDay(day, maxWave: maxWave)
                out.append("daily \(day) max\(maxWave): " + Golden.fields(d))
            }
        }
        out.append("streak=" + (0...8).map { f(DailyStreak.bonus(streak: $0)) }.joined(separator: ","))

        // Мастерство, престиж, монеты
        out.append("weaponMastery=" + WeaponMastery.thresholds.map(String.init).joined(separator: ",")
                   + " dmg=" + (0...10).map { f(WeaponMastery.damageBonus(level: $0)) }.joined(separator: ","))
        out.append("prestige wave=\(Prestige.requiredWave) max=\(Prestige.maxLevel) dmg="
                   + (0...10).map { f(Prestige.damageMultiplier($0)) }.joined(separator: ",")
                   + " coins=" + (0...10).map { f(Prestige.coinMultiplier($0)) }.joined(separator: ","))
        out.append("coins maxMult=\(f(CoinMath.maxMultiplier)) combo=" + [0, 9, 10, 25, 99, 150].map { f(CoinMath.comboMultiplier($0)) }.joined(separator: ",")
                   + " greed=" + [0, 3, 10].map { "\(CoinMath.coins(100, greedLevel: $0, combo: 1.5, perk: 1.2, prestige: 2))" }.joined(separator: ","))

        // Волны и сложность
        out.append("enemyCount=" + waves.map { "\(WaveSystem.enemyCount(for: $0))" }.joined(separator: ","))
        out.append("wave break=\(f(WaveSystem.breakDuration)) bossIntro=\(f(WaveSystem.bossIntroDuration)) miniAt=\(f(WaveSystem.miniBossAt))")
        out.append("difficulty lateStart=\(Difficulty.lateStart) eliteHP=\(f(Difficulty.eliteHP)) eliteDmg=\(f(Difficulty.eliteDamage)) eliteScale=\(f(Difficulty.eliteScale))")
        for w in waves {
            out.append("wave \(w): hp=\(f(Difficulty.hpMod(wave: w))) dmg=\(f(Difficulty.damageMod(wave: w))) "
                       + "batch=\(Difficulty.spawnBatch(wave: w)) elite=\(f(Difficulty.eliteChance(wave: w))) "
                       + "boss=\(WaveSystem(startWave: w).isBossWave)")
        }

        // Способности, статусы, баффы
        for a in AbilityType.allCases { out.append("ability \(a.rawValue): cd=\(f(a.cooldown))") }
        for s in StatusKind.allCases {
            out.append("status \(s.rawValue): control=\(s.isControl) icon=\(s.iconName) hud=\(s.hudIconName) dps=\(f(s.dps))")
        }
        for b in PlayerBuff.allCases { out.append("buff \(b.rawValue): icon=\(b.iconName) title=\(b.title)") }

        // Стартовое сохранение
        // Спутники и забег недели появились позже слепков игр: пока в новом сохранении их нет, слепок прежний
        out.append("newSave: " + Golden.fields(ProgressionData())
            .replacingOccurrences(of: " companion=nil companions=[] weeklyRun=nil", with: ""))
        return out
    }
}
