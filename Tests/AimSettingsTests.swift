import SpriteKit
import XCTest
@testable import HordeEngine

/// Вкладка AIM настроек (18.12.2026): кого автоприцел выбирает целью и читаемость вкладки
final class AimSettingsTests: XCTestCase {
    private final class Dummy: DamageableTarget {
        let targetPosition: CGPoint
        let hp: Int
        let weight: CGFloat
        init(_ x: CGFloat, hp: Int, weight: CGFloat = 1) { targetPosition = CGPoint(x: x, y: 0); self.hp = hp; self.weight = weight }
        var bodyRadius: CGFloat { 10 }
        var isDeadTarget: Bool { false }
        func receiveDamage(_ amount: Int, isCrit: Bool) {}
        func receiveStatus(_ kind: StatusKind, duration: TimeInterval) {}
        var aimWeight: CGFloat { weight }
        var aimHP: Int { hp }
    }

    private var saved: (MetaStore.AimPriority, Bool, Bool, Language?) = (.bosses, false, false, nil)

    override func setUp() {
        super.setUp()
        saved = (MetaStore.aimPriority, MetaStore.aimLock, MetaStore.aimMarker, Localization.choice)
    }

    override func tearDown() {
        MetaStore.aimPriority = saved.0
        MetaStore.aimLock = saved.1
        MetaStore.aimMarker = saved.2
        Localization.choice = saved.3
        super.tearDown()
    }

    /// «Сначала мини-боссы» (2.1): прежняя цель держится, пока новая не «ближе» с тем же весом, что и выбор, —
    /// раньше враг вплотную держал прицел, пока не умрёт, и ведьму поодаль прицел не перехватывал
    func testStickinessUsesAimWeight() {
        MetaStore.aimPriority = .bosses
        MetaStore.aimLock = false
        let enemy = Dummy(40, hp: 5)
        var targets: [DamageableTarget] = [enemy]
        let weapon = WeaponComponent(type: .starting)
        weapon.targetProvider = { targets }
        XCTAssertTrue(weapon.pickTarget(from: .zero, range: 1000) === enemy)
        let far = Dummy(120, hp: 100, weight: 0.25)
        targets.append(far)
        // 120 × 0,25 = 30 < 40 × 0,8 = 32 — перехватывает
        XCTAssertTrue(weapon.pickTarget(from: .zero, range: 1000) === far)
        let farther = Dummy(140, hp: 100, weight: 0.25)
        let weapon2 = WeaponComponent(type: .starting)
        var targets2: [DamageableTarget] = [enemy]
        weapon2.targetProvider = { targets2 }
        _ = weapon2.pickTarget(from: .zero, range: 1000)
        targets2.append(farther)
        // 140 × 0,25 = 35 > 32 — прежний враг держится (не дёргать прицел туда-сюда)
        XCTAssertTrue(weapon2.pickTarget(from: .zero, range: 1000) === enemy)
    }

    func testPriorityPicksTarget() {
        let near = Dummy(100, hp: 30)
        let boss = Dummy(180, hp: 500, weight: 0.5)
        let weak = Dummy(250, hp: 3)
        let weapon = WeaponComponent(type: .starting)
        weapon.targetProvider = { [near, boss, weak] }
        MetaStore.aimPriority = .bosses
        XCTAssertTrue(weapon.nearestTarget(from: .zero, range: 400) === boss, "мини-босс в 180 «ближе» врага в 100")
        MetaStore.aimPriority = .nearest
        XCTAssertTrue(weapon.nearestTarget(from: .zero, range: 400) === near)
        MetaStore.aimPriority = .weakest
        XCTAssertTrue(weapon.nearestTarget(from: .zero, range: 400) === weak)
        XCTAssertNil(weapon.nearestTarget(from: .zero, range: 50), "вне радиуса — никого")
    }

    /// По умолчанию — «сначала боссы», держать цель и метка выключены
    func testDefaults() {
        for key in ["settings_aimPriority", "settings_aimLock", "settings_aimMarker"] { UserDefaults.standard.removeObject(forKey: key) }
        MetaStore.aimLock = false  // сброс кэша
        UserDefaults.standard.removeObject(forKey: "settings_aimLock")
        XCTAssertEqual(MetaStore.aimPriority, .bosses)
        XCTAssertFalse(MetaStore.aimLock)
        XCTAssertFalse(MetaStore.aimMarker)
    }

    /// Вкладка AIM: 5 языков × 3 экрана × 3 режима — надписи не мельче 9 pt и в пределах панели
    func testAimTabFits() {
        for lang in Language.allCases {
            Localization.choice = lang
            for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
                for priority in MetaStore.AimPriority.allCases {
                    MetaStore.aimPriority = priority
                    let panel = SettingsPanel(sceneSize: size)
                    panel.show(page: 2)
                    XCTAssertGreaterThanOrEqual(panel.aimLabels.count, 4)
                    for label in panel.aimLabels {
                        let where_ = "\(lang) \(size) \(priority) «\(label.text ?? "")»"
                        XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale * panel.xScale, 9, where_)
                        XCTAssertLessThanOrEqual(abs(label.frame.minX), 245, where_)
                        XCTAssertLessThanOrEqual(abs(label.frame.maxX), 245, where_)
                    }
                }
            }
        }
    }
}
