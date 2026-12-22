import SpriteKit
import XCTest
@testable import HordeEngine

/// Обход препятствий крупным телом (босс)
final class WideNavTests: XCTestCase {
    /// Две стены со щелью `gap` на прямой к герою; справа от них — открытое место
    private func field(gap: CGFloat, length: CGFloat) -> (SKScene, NavField) {
        let scene = SKScene(size: CGSize(width: 800, height: 800))
        for sign in [CGFloat(1), -1] {
            let wall = SKNode()
            wall.position = CGPoint(x: 260, y: sign * (gap / 2 + length / 2))
            let body = SKPhysicsBody(rectangleOf: CGSize(width: 60, height: length))
            body.isDynamic = false
            body.categoryBitMask = GameConfig.Physics.obstacle
            wall.physicsBody = body
            scene.addChild(wall)
        }
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        view.presentScene(scene)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let nav = NavField()
        nav.update(hero: .zero, world: scene.physicsWorld, propsVersion: 1, dt: 1)
        nav.update(hero: .zero, world: scene.physicsWorld, propsVersion: 1, dt: 1)
        return (scene, nav)
    }

    /// Путь по подсказкам карты; возвращает самое большое отклонение от прямой и дошёл ли
    private func walk(_ nav: NavField, radius: CGFloat) -> (maxY: CGFloat, arrived: Bool) {
        var p = CGPoint(x: 600, y: 0), maxY: CGFloat = 0
        for _ in 0..<600 {
            let d = hypot(p.x, p.y)
            if d < 60 { return (maxY, true) }
            let v = nav.direction(from: p, to: .zero, radius: radius) ?? CGVector(dx: -p.x / d, dy: -p.y / d)
            p = CGPoint(x: p.x + v.dx * 6, y: p.y + v.dy * 6)
            maxY = max(maxY, abs(p.y))
        }
        return (maxY, false)
    }

    func testBigBodyGoesAroundNarrowGap() {
        let (scene, nav) = field(gap: 100, length: 220)
        let small = walk(nav, radius: 20)
        XCTAssertTrue(small.arrived)
        XCTAssertLessThan(small.maxY, 60, "обычный враг идёт в щель")
        let big = walk(nav, radius: 66)
        XCTAssertTrue(big.arrived)
        XCTAssertGreaterThan(big.maxY, 250, "босс обходит стену снаружи")
        _ = scene
    }

    /// Другого пути нет — карта всё равно ведёт в щель, а не теряется
    func testBigBodyTakesGapWhenNothingElse() {
        let (scene, nav) = field(gap: 100, length: 3000)
        let big = walk(nav, radius: 66)
        XCTAssertTrue(big.arrived)
        XCTAssertLessThan(big.maxY, 80)
        _ = scene
    }
}
