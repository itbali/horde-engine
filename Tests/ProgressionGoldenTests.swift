import XCTest
import SpriteKit
@testable import HordeEngine

/// Слепок прогрессии базового пакета (демо-игры; у игры на движке — её пакета): апгрейды Арсенала, баффы сундука, классы (бонусы, перки мастерства, развилки
/// 30/100, навыки класса) и итоговые статы героя на матрице «класс × апгрейды × мастерство × престиж × путь развилок».
/// Записан 20.12.2026 до переноса апгрейдов и классов из Swift в данные пакета (`content/upgrades.json`,
/// `content/classes.json`): любое расхождение значит, что игра поменялась.
/// Файла нет — тест записывает его и падает (перезапись после осознанной правки баланса: удалить
/// `Tests/Fixtures/base_progression.golden.txt` и прогнать тест).
final class ProgressionGoldenTests: XCTestCase {

    func testUnchanged() throws {
        try Golden.english { try Golden.check(dump(), name: "progression") }
    }

    // MARK: - Слепок

    /// Все поля значения (через Mirror): числа с 4 знаками, остальное как есть
    private func fields(_ value: Any) -> String {
        Mirror(reflecting: value).children.map { child in
            let v: String
            switch child.value {
            case let x as CGFloat: v = String(format: "%.4f", Double(x))
            case let x as Double: v = String(format: "%.4f", x)
            case let x as Float: v = String(format: "%.4f", Double(x))
            default: v = "\(child.value)"
            }
            return "\(child.label ?? "?")=\(v)"
        }.joined(separator: " ")
    }

    private func dump() -> [String] {
        var out: [String] = []

        // Апгрейды Арсенала: поля и цены всех уровней (до 12-го)
        out.append("upgrades=" + UpgradeDef.all.map(\.id).joined(separator: ","))
        for u in UpgradeDef.all {
            out.append("upgrade \(u.id): name=\(u.name) desc=\(u.description) icon=\(u.icon) max=\(u.maxLevel) "
                       + "base=\(u.baseCost) mult=\(u.costMultiplier) per=\(u.effectPerLevel)")
            out.append("upgrade \(u.id) costs: " + (0..<min(u.maxLevel, 12)).map { "\(u.cost(atLevel: $0))" }.joined(separator: ","))
        }
        out.append("chest=" + PlayerBuff.chestPool.map(\.rawValue).joined(separator: ","))

        // Классы: описание на карточке выбора, перки мастерства, навыки класса по уровням
        out.append("mastery=" + ClassMastery.thresholds.map(String.init).joined(separator: ",")
                   + " perkLevels=" + ClassMastery.perkLevels.map(String.init).joined(separator: ","))
        for p in PlayerClass.allCases {
            out.append("class \(p.rawValue): " + ClassChoiceOverlay.descriptionLines(p).joined(separator: " | "))
            for perk in ClassMastery.perks(p) { out.append("perk \(p.rawValue) \(perk.level): \(perk.title) — \(perk.details)") }
            for skill in ClassSkillUpgrade.skills(for: p) {
                out.append("class skill \(p.rawValue): \(skill.id) " + (0...ClassSkillUpgrade.maxLevel)
                    .map { ClassSkillUpgrade.summary(skill.id, level: $0) }.joined(separator: " | "))
            }
        }
        out.append("skill costs: " + (0..<ClassSkillUpgrade.maxLevel).map { "\(ClassSkillUpgrade.cost(atLevel: $0))" }
            .joined(separator: ","))
        for lvl in 0...ClassSkillUpgrade.maxLevel {
            out.append("skill levels \(lvl): slam=\(ClassSkillUpgrade.slam(lvl)) mine=\(ClassSkillUpgrade.mine(lvl)) "
                       + "wall=\(ClassSkillUpgrade.barricade(lvl)) cloud=\(ClassSkillUpgrade.cloud(lvl))")
        }

        // Развилки: всё, что в описании
        out.append("tiers=" + ClassSpecs.tiers.map(String.init).joined(separator: ",")
                   + " respec=\(ClassSpecs.respecCost(tier: 30)),\(ClassSpecs.respecCost(tier: 100))")
        for spec in ClassSpecs.all {
            out.append("spec \(spec.id): class=\(spec.playerClass.rawValue) tier=\(spec.tier) parent=\(spec.parent ?? "-") "
                       + "name=\(spec.name) desc=\(spec.description) note=\(spec.skillNote) icon=\(spec.icon)")
            out.append("spec \(spec.id) stats: " + fields(spec.stats))
            out.append("spec \(spec.id) skill: " + fields(spec.skill))
            for lvl in [0, 3, 5] {
                for skill in ClassSkillUpgrade.skills(for: spec.playerClass) {
                    let mod = ClassSpecs.children(of: spec).first.map { spec.skill + $0.skill } ?? spec.skill
                    out.append("spec \(spec.id) \(skill.id) L\(lvl): " + ClassSkillUpgrade.summary(skill.id, level: lvl, mod: mod))
                }
            }
        }

        // Статы героя: класс × апгрейды × мастерство × престиж × путь развилок (без экипировки)
        let upgradeSets: [(String, [String: Int])] = [
            ("none", [:]),
            ("all3", Dictionary(uniqueKeysWithValues: UpgradeDef.all.map { ($0.id, 3) })),
            ("max", Dictionary(uniqueKeysWithValues: UpgradeDef.all.map { ($0.id, min($0.maxLevel, 10)) })),
        ]
        let classes: [PlayerClass?] = [nil] + PlayerClass.allCases
        for playerClass in classes {
            var paths: [(String, ItemStats)] = [("nospec", ItemStats())]
            if let playerClass {
                for first in ClassSpecs.all where first.playerClass == playerClass && first.tier == 30 {
                    paths.append((first.id, first.stats))
                    for second in ClassSpecs.children(of: first) {
                        paths.append((first.id + "+" + second.id, first.stats + second.stats))
                    }
                }
            }
            for (upName, ups) in upgradeSets {
                for kills in [0, 1000, 10000] {
                    for prestige in [0, 2] {
                        for (pathName, specs) in paths where upName == "all3" || pathName == "nospec" {
                            let s = PlayerStatsBuilder.build(playerClass: playerClass, upgrades: ups, equipped: [],
                                                             prestige: prestige,
                                                             classKills: playerClass.map { [$0.rawValue: kills] } ?? [:],
                                                             specs: specs)
                            out.append("stats \(playerClass?.rawValue ?? "none") \(upName) k\(kills) p\(prestige) \(pathName): "
                                       + fields(s))
                        }
                    }
                }
            }
        }
        return out
    }
}
