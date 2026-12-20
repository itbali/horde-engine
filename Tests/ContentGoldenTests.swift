import XCTest
import SpriteKit
@testable import HordeEngine

/// Слепок содержимого базового пакета (демо-игры; у игры на движке — её пакета): все параметры врагов, боссов, оружия и классов, которые движок берёт
/// из описания игры (до 20.12.2026 — из перечислений Swift, теперь — из пакета `content/`).
/// У первой игры записан до переноса в данные; любое расхождение значит, что игра поменялась.
/// Слепок — `GoldenFixtures` (у каждой игры свой).
final class ContentGoldenTests: XCTestCase {

    func testUnchanged() throws {
        try Golden.english { try Golden.check(dump(), name: "content") }
    }

    // MARK: - Слепок

    private func f(_ v: CGFloat) -> String { String(format: "%.4f", Double(v)) }
    private func f(_ v: Double) -> String { String(format: "%.4f", v) }
    private func c(_ color: SKColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { f($0) }.joined(separator: ",")
    }
    private func status(_ s: (kind: StatusKind, duration: TimeInterval)?) -> String {
        s.map { "\($0.kind)/\(f($0.duration))" } ?? "-"
    }

    private func dump() -> [String] {
        var out: [String] = []
        let hero = PlayerEntity(playerClass: nil, weapon: .starting)

        // Враги
        out.append("enemies=" + EnemyType.allCases.map(\.rawValue).joined(separator: ","))
        for t in EnemyType.allCases {
            let s = t.stats
            var line = "enemy \(t.rawValue): hp=\(s.maxHP) speed=\(f(s.speed)) dmg=\(s.damage) h=\(f(s.height))"
            line += " range=\(f(s.attackRange)) cd=\(f(s.attackCooldown)) armor=\(s.armor) weight=\(f(s.spawnWeight))"
            line += " unlockTime=\(f(s.unlockTime)) pack=\(s.packSize) explodes=\(s.explodesOnAttack) ethereal=\(s.isEthereal)"
            out.append(line)
            out.append("enemy \(t.rawValue): unlock=\(t.unlockWave) summonOnly=\(t.isSummonOnly) ranged=\(t.isRangedThreat)"
                       + " coins=\(t.coinReward) taken=\(f(t.damageTakenMultiplier))"
                       + " contact=\(t.contactStatus.map { "\($0.kind)/\(f($0.duration))/\(f($0.chance))" } ?? "-")"
                       + " weights=" + [1, 40, 41, 50, 60, 70, 100].map { f(t.spawnWeight(wave: $0)) }.joined(separator: ","))
            out.append("enemy \(t.rawValue): elements=" + EnemyElement.available(for: t).map(\.rawValue).joined(separator: ","))
            let entry = Bestiary.Entry.enemy(t)
            out.append("enemy \(t.rawValue): name=\(entry.name) first=\(entry.firstWave) about=\(entry.description)")

            // Сущность: погоня, физика, щит, удар, прицел, иммунитеты
            let z = EnemyEntity(type: t, wave: 1, target: hero)
            let chase = z.component(ofType: ChaseComponent.self)!
            let melee = z.component(ofType: MeleeAttackComponent.self)!
            z.receiveStatus(.slow, duration: 1)
            out.append("entity \(t.rawValue): stop=\(f(chase.stopDistance)) retreat=\(f(chase.retreatDistance))"
                       + " collide=\(z.physicsBody!.collisionBitMask) alpha=\(f(z.sprite.alpha)) shield=\(z.shield != nil)"
                       + " meleeRange=\(f(melee.range)) meleeCd=\(f(melee.cooldown)) explodes=\(melee.explodesOnAttack)"
                       + " inflicts=\(status(melee.inflicts)) chance=\(f(melee.inflictChance)) aim=\(f(z.aimWeight))"
                       + " slowable=\(z.statuses.active[.slow] != nil)")

            // Особая атака: на каких расстояниях срабатывает и какой откат ставит
            var specials: [String] = []
            for d: CGFloat in [40, 90, 120, 145, 160, 175, 185, 200, 250, 300, 360, 420, 470, 520, 600, 690, 750, 850, 950] {
                let probe = EnemyEntity(type: t, wave: 1, target: hero)
                probe.position = .zero
                hero.position = CGPoint(x: d, y: 0)
                var fired = "none"
                probe.onShootRequest = { _ in fired = "spit" }
                probe.onScreamRequest = { _ in fired = "scream" }
                probe.onFlameRequest = { _ in fired = "flame" }
                probe.onLaserRequest = { _ in fired = "laser" }
                probe.onGrenadeRequest = { _ in fired = "grenade" }
                probe.onLeapRequest = { _ in fired = "leap" }
                probe.onRaiseRequest = { _ in fired = "raise"; return 1 }
                probe.updateComponents(deltaTime: 2)
                if probe.isBurrowed { fired = "burrow" }
                specials.append("\(Int(d)):\(fired)/\(f(probe.specialCooldown))")
            }
            hero.position = .zero
            out.append("special \(t.rawValue): " + specials.joined(separator: " "))
        }

        // Боссы
        out.append("bosses=" + BossType.allCases.map(\.rawValue).joined(separator: ","))
        out.append("rotation=" + BossType.rotation.map(\.rawValue).joined(separator: ","))
        out.append("miniRotation=" + BossType.miniRotation.map(\.rawValue).joined(separator: ","))
        out.append("forWave=" + stride(from: 10, through: 220, by: 10).map { BossType.forWave($0).rawValue }.joined(separator: ","))
        out.append("miniForWave=" + stride(from: 5, through: 215, by: 10).map { BossType.miniForWave($0).rawValue }.joined(separator: ","))
        for b in BossType.allCases {
            let s = b.stats
            out.append("boss \(b.rawValue): mini=\(b.isMini) name=\(b.title) hp=\(s.baseHP) speed=\(f(s.speed)) dmg=\(s.damage)"
                       + " h=\(f(s.height)) summons=\(s.summons.map { "\($0.type.rawValue)x\($0.count)/\(f($0.interval))" } ?? "-")"
                       + " ethereal=\(s.isEthereal) inflicts=\(status(s.inflicts))"
                       + " tele=\(b.telegraphStyle(arrow: true))/\(b.telegraphStyle(arrow: false))")
            out.append("boss \(b.rawValue): miniHP=" + [1, 5, 15, 25, 35, 45, 55, 95, 105, 205].map { "\(BossType.miniBaseHP(b, wave: $0))" }.joined(separator: ","))
            let entry = Bestiary.Entry.boss(b)
            out.append("boss \(b.rawValue): first=\(entry.firstWave) about=\(entry.description)")
            let boss = BossEntity(type: b, wave: b.isMini ? 15 : 10, target: hero)
            out.append("bossEntity \(b.rawValue): maxHP=\(boss.maxHP) stop=\(f(boss.chase.stopDistance))"
                       + " retreat=\(f(boss.chase.retreatDistance)) speed=\(f(boss.chase.speed)) shield=\(boss.shield != nil)")
        }
        out.append("bestiary=" + Bestiary.all.map(\.id).joined(separator: ","))

        // Оружие
        out.append("weapons=" + WeaponType.allCases.map(\.rawValue).joined(separator: ","))
        out.append("armoryOrder=" + WeaponType.armoryOrder.map(\.rawValue).joined(separator: ","))
        for w in WeaponType.allCases {
            let s = w.stats
            out.append("weapon \(w.rawValue): dmg=\(s.damage) interval=\(f(s.fireInterval)) mag=\(s.magazine) reload=\(f(s.reload))"
                       + " speed=\(f(s.projectileSpeed)) range=\(f(s.range)) pellets=\(s.pellets) spread=\(f(s.spread))"
                       + " pierce=\(s.pierce) aoe=\(f(s.aoeRadius)) color=\(c(s.color))")
            out.append("weapon \(w.rawValue): chain=\(w.chain) burst=\(w.burst) price=\(w.price) rpm=\(w.rpm) name=\(w.title)"
                       + " status=\(w.statusEffect.map { "\($0.kind)/\(f($0.chance))/\(f($0.duration))" } ?? "-")"
                       + " frozen=\(f(w.bonusFrozenChance)) sound=\(w.shotSound) icon=\(w.iconName)")
            let look = w.projectileLook.map {
                "\($0.effect)/\($0.fly)/\($0.impact ?? "nil")/\(f($0.extent))/\($0.burnsOut)/\($0.blast.effect).\($0.blast.anim)/\($0.muzzleFlash)"
            } ?? "-"
            out.append("weapon \(w.rawValue): look=\(look)")
        }

        // Биомы: состав, порядок по волнам, задание дня
        for b in Biome.all {
            let items = { (list: [Biome.Item]) in list.map { "\($0.name)/\(self.f(Double($0.weight)))/\(self.f($0.scale))" }.joined(separator: ",") }
            out.append("biome \(b.name): obstacles=\(items(b.obstacles)) props=\(items(b.props))")
        }
        out.append("biomeByWave=" + stride(from: 1, through: 130, by: 3).map { Biome.forWave($0).name }.joined(separator: ","))
        out.append("biomeDaily=" + [DailyChallenge.Goal.survive(waves: 3), .kill(count: 100, seconds: 60), .elites(count: 5), .boss(BossType.rotation[0])]
            .map { Biome.forDaily($0).name }.joined(separator: ","))

        // Классы
        out.append("classes=" + PlayerClass.allCases.map(\.rawValue).joined(separator: ","))
        for p in PlayerClass.allCases {
            out.append("class \(p.rawValue): skin=\(p.skin) ring=\(c(p.ringColor)) name=\(p.title)")
        }

        // Навыки оружейной
        for k in SkillDef.all {
            out.append("skill \(k.id): cost=\(k.cost) max=\(k.maxCount) class=\(k.requiredClass ?? "-") cd=\(f(k.cooldown)) name=\(k.name) desc=\(k.description)")
        }
        return out
    }
}
