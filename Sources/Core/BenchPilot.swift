#if DEBUG
import SpriteKit

/// Бот, который водит героя: держится на дистанции выстрела, уходит от толпы и снарядов, обходит стены, рывком вырывается
/// из окружения, подбирает добычу рядом. Не играет «как человек», но у всех оружий и усилений одинаково — для сравнения
final class BenchPilot {
    private var direction = CGVector.zero
    private var nextThink: TimeInterval = 0
    private static let thinkEvery: TimeInterval = 0.12

    func steer(_ scene: GameScene) -> CGVector {
        if scene.elapsed < nextThink, scene.elapsed > nextThink - 1 { return direction }
        nextThink = scene.elapsed + Self.thinkEvery
        changeWeapon(scene)
        direction = choose(scene)
        return direction
    }

    /// Раненый рубака берёт ствол, если он есть (иначе убегал бы до конца забега), а подлечившись — снова клинок
    private func changeWeapon(_ scene: GameScene) {
        let health = CGFloat(scene.player.hp) / CGFloat(max(1, scene.player.maxHP))
        let isMelee = scene.weaponLoadout.map { $0.def.melee != nil }
        guard isMelee.first == true, let gun = isMelee.firstIndex(of: false) else { return }
        if health < 0.4 { scene.switchWeapon(to: gun) } else if health > 0.7 { scene.switchWeapon(to: 0) }
    }

    private func choose(_ scene: GameScene) -> CGVector {
        let me = scene.player.position
        let k = EnemyType.worldScale
        let threats: [(at: CGPoint, reach: CGFloat)] = scene.enemies.lazy.filter { !$0.isDead && !$0.isBonus }.map { ($0.position, 0) }
            + scene.bosses.map { ($0.position, $0.bodyRadius) }
        let near = threats.filter { hypot($0.at.x - me.x, $0.at.y - me.y) < 420 * k }
        let melee = scene.player.weapon.type.def.melee != nil
        // Стрелок держит середину дальности, рубака — край взмаха
        let want = scene.player.weapon.type.stats.range * scene.player.stats.rangeMult * (melee ? 0.7 : 0.6)
        // Рубака лезет в драку, пока здоровья больше трети; стрелок не подпускает к себе никого
        let brave = melee && CGFloat(scene.player.hp) > CGFloat(scene.player.maxHP) * 0.35
        let fear: CGFloat = brave ? 6_000 : 90_000
        let nearest = threats.min { hypot($0.at.x - me.x, $0.at.y - me.y) < hypot($1.at.x - me.x, $1.at.y - me.y) }
        let shots = scene.enemyShots.map { CGPoint(x: $0.node.position.x + $0.velocity.dx * 0.25, y: $0.node.position.y + $0.velocity.dy * 0.25) }
        let loot = scene.drops.map(\.position).filter { hypot($0.x - me.x, $0.y - me.y) < 260 * k }

        // Задача волны: к точке, повозке, сундуку и преграде — вплотную, к гнезду — на выстрел
        let goal: (at: CGPoint, reach: CGFloat)? = scene.encounter.flatMap { e in
            // Мини-карта: этаж зачищен — глубже, на последнем из описанных — наверх (бесконечная не кончилась бы)
            if let d = scene.dungeon {
                let exit = d.exits.first { $0.deeper == (d.floor < d.def.floors.count) } ?? d.exits.first
                return (exit?.node.position).map { ($0, 20) }
            }
            if let node = e.node { return e.stage == .running && e.def.kind == .trial ? nil : (node.position, 60) }
            if let cover = e.cover { return (cover.position, 60) }
            return e.nests.map(\.position).min { hypot($0.x - me.x, $0.y - me.y) < hypot($1.x - me.x, $1.y - me.y) }.map { ($0, want * 0.8) }
        }

        func score(_ p: CGPoint) -> CGFloat {
            var s: CGFloat = 0
            if let goal { s -= max(0, hypot(goal.at.x - p.x, goal.at.y - p.y) - goal.reach) / 12 }
            for t in near {
                let d = max(8, hypot(t.at.x - p.x, t.at.y - p.y) - t.reach)
                s -= fear / (d * d)
            }
            for shot in shots {
                let d = hypot(shot.x - p.x, shot.y - p.y)
                if d < 70 { s -= (70 - d) / 8 }
            }
            if let nearest { s -= abs(hypot(nearest.at.x - p.x, nearest.at.y - p.y) - nearest.reach - want) / 45 }
            for l in loot { s += 1.2 * (1 - min(1, hypot(l.x - p.x, l.y - p.y) / (260 * k))) }
            return s
        }

        var best = (direction: CGVector.zero, score: score(me) - 0.4)
        let radius = GameConfig.playerHeight * GameConfig.playerBodyAspect * 0.5
        for i in 0..<16 {
            let a = CGFloat(i) * .pi / 8
            let v = CGVector(dx: cos(a), dy: sin(a))
            // Шаг вперёд свободен и дальше не упирается
            guard [CGFloat(24), 60].allSatisfy({ NavField.isFree(CGPoint(x: me.x + v.dx * $0, y: me.y + v.dy * $0), radius: radius, world: scene.physicsWorld) })
            else { continue }
            var s = score(CGPoint(x: me.x + v.dx * 80, y: me.y + v.dy * 80))
            // Не дёргаться: прежнее направление чуть выгоднее
            s += (v.dx * direction.dx + v.dy * direction.dy) * 0.5
            if s > best.score { best = (v, s) }
        }
        if !brave, near.filter({ hypot($0.at.x - me.x, $0.at.y - me.y) - $0.reach < 55 * k }).count >= 3, best.direction != .zero {
            scene.dash(towards: best.direction)
        }
        return best.direction
    }
}
#endif
