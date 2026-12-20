import XCTest
@testable import HordeEngine

/// Уворот по виду урона: вплотную — полный шанс, от снарядов — вдвое реже, от взрывов — никогда
final class DodgeTests: XCTestCase {
    func testDodgeDependsOnDamageSource() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.stats.dodgeChance = 0.4
        XCTAssertEqual(player.dodgeChance(against: .melee), 0.4, accuracy: 1e-9)
        XCTAssertEqual(player.dodgeChance(against: .projectile), 0.2, accuracy: 1e-9)
        XCTAssertEqual(player.dodgeChance(against: .explosion), 0)
    }

    /// Оглушённый (крикун) уворачивается вчетверо реже
    func testStunCutsDodge() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.stats.dodgeChance = 0.4
        player.statuses.apply(.stun, duration: 0.5)
        XCTAssertEqual(player.dodgeChance(against: .melee), 0.1, accuracy: 1e-9)
        XCTAssertEqual(player.dodgeChance(against: .projectile), 0.05, accuracy: 1e-9)
    }

    /// Даже 90% уворота не спасает от взрыва
    func testExplosionAlwaysHits() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.stats.dodgeChance = 0.9
        player.stats.armor = 0
        var hurt = 0
        player.onHurt = { hurt += $0 }
        for _ in 0..<20 { player.takeDamage(1, source: .explosion) }
        XCTAssertEqual(hurt, 20)
    }
}

/// Потолок подбора: до ×2 к базе — как есть, выше — на четверть, не больше ×3
final class PickupCapTests: XCTestCase {
    func testPickupSoftCap() {
        let base = PlayerStatsBuilder.basePickupRadius
        XCTAssertEqual(PlayerStatsBuilder.softCapPickup(base * 1.5), base * 1.5, accuracy: 1e-6)
        XCTAssertEqual(PlayerStatsBuilder.softCapPickup(base * 2), base * 2, accuracy: 1e-6)
        XCTAssertEqual(PlayerStatsBuilder.softCapPickup(base * 4), base * 2.5, accuracy: 1e-6)
        // Инженер, Magnetism 5, три вещи с подбором и сет мародёра (×6,2) и с мастерством (×9,4) — потолок
        XCTAssertEqual(PlayerStatsBuilder.softCapPickup(base * 6.2), base * 3, accuracy: 1e-6)
        XCTAssertEqual(PlayerStatsBuilder.softCapPickup(base * 9.4), base * 3, accuracy: 1e-6)
    }
}
