import SpriteKit
import XCTest
@testable import HordeEngine

/// Особые атаки врагов: конус огня (`flame`), луч (`laser`), ядовитое облако после смерти (`toxicCloud`)
final class EnemyAttacksTests: XCTestCase {
    func testFlameConeHitsOnlyInFront() {
        let origin = CGPoint.zero
        // Смотрит вправо
        XCTAssertTrue(EnemyAttacks.inFlame(CGPoint(x: 100, y: 0), origin: origin, angle: 0))
        XCTAssertTrue(EnemyAttacks.inFlame(CGPoint(x: 100, y: 30), origin: origin, angle: 0))
        // Сбоку, сзади и дальше языка пламени — мимо
        XCTAssertFalse(EnemyAttacks.inFlame(CGPoint(x: 30, y: 100), origin: origin, angle: 0))
        XCTAssertFalse(EnemyAttacks.inFlame(CGPoint(x: -80, y: 0), origin: origin, angle: 0))
        XCTAssertFalse(EnemyAttacks.inFlame(CGPoint(x: EnemyAttacks.flameRange + 10, y: 0), origin: origin, angle: 0))
        // Угол через ±π: смотрит влево, цель слева чуть ниже оси
        XCTAssertTrue(EnemyAttacks.inFlame(CGPoint(x: -100, y: -5), origin: origin, angle: .pi))
    }

    func testLaserHitsAlongBeamOnly() {
        let length = EnemyAttacks.laserLength
        func d(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            EnemyAttacks.distance(CGPoint(x: x, y: y), toBeamFrom: .zero, angle: 0, length: length)
        }
        XCTAssertEqual(d(300, 0), 0, accuracy: 1e-6)
        XCTAssertEqual(d(300, 15), 15, accuracy: 1e-6)
        // За концом луча и позади кристального — расстояние до ближайшего конца
        XCTAssertEqual(d(length + 40, 0), 40, accuracy: 1e-6)
        XCTAssertEqual(d(-30, 0), 30, accuracy: 1e-6)
        XCTAssertGreaterThan(d(300, 60), EnemyAttacks.laserHalfWidth)
    }

    /// В облаке — отравлен и теряет HP раз в полсекунды; снаружи — ничего; через 5 с облако уходит
    func testToxicCloudHurtsOnlyInside() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        let cloud = ToxicCloudHazard(tickDamage: 5)
        cloud.position = .zero
        player.position = CGPoint(x: ToxicCloudHazard.radius + 20, y: 0)
        let full = player.hp
        _ = cloud.tick(deltaTime: 0.1, targets: [], player: player, fireProjectile: { _, _, _ in })
        XCTAssertEqual(player.hp, full)
        XCTAssertNil(player.statuses.active[.poison])

        player.position = CGPoint(x: ToxicCloudHazard.radius - 10, y: 0)
        _ = cloud.tick(deltaTime: 0.5, targets: [], player: player, fireProjectile: { _, _, _ in })
        XCTAssertEqual(player.hp, full - 5)
        XCTAssertNotNil(player.statuses.active[.poison])

        var alive = true
        for _ in 0..<12 where alive {
            alive = cloud.tick(deltaTime: 0.5, targets: [], player: player, fireProjectile: { _, _, _ in })
        }
        XCTAssertFalse(alive)
    }
}
