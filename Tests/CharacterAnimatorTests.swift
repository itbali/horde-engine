import SpriteKit
import XCTest
@testable import HordeEngine

/// Раненый герой: бег и стойка из `<скин>_damage`, замах — из `<замах>_damage`; нет наборов — красный оттенок, как раньше
final class CharacterAnimatorTests: XCTestCase {
    private let sprite = SKSpriteNode()

    /// Набор с отличимыми текстурами: `height` кадра свой, чтобы видеть смену геометрии
    private func set(_ animation: String, _ count: Int, canvas: CGFloat, weapons: Set<String> = []) -> CharacterFrameSet {
        let frames = (0..<count).map { _ in SKTexture(data: Data(count: 64), size: CGSize(width: 4, height: 4)) }
        return CharacterFrameSet(animations: [animation: frames], anchor: CGPoint(x: 0.5, y: 0), canvas: CGSize(width: canvas, height: 100),
                                 characterHeight: 100, referenceFill: nil, baseMatch: nil, weapons: weapons)
    }

    private func hero(blood: Bool = true, woundedSwing: Bool = true)
        -> (animator: CharacterAnimatorComponent, run: CharacterFrameSet, runBlood: CharacterFrameSet, swing: CharacterFrameSet, swingBlood: CharacterFrameSet) {
        let run = set("idle", 4, canvas: 50), runBlood = set("idle", 4, canvas: 51)
        let swing = set("attack", 6, canvas: 80, weapons: ["axe"]), swingBlood = set("attack", 6, canvas: 90)
        let animator = CharacterAnimatorComponent(
            sprite: sprite, normal: run, damaged: blood ? runBlood : nil,
            attacks: [CharacterAttack(normal: swing, damaged: woundedSwing ? swingBlood : nil)], characterHeight: 100)
        return (animator, run, runBlood, swing, swingBlood)
    }

    private func index(in set: CharacterFrameSet, _ animation: String = "attack") -> Int? {
        set.animations[animation]?.firstIndex { $0 === sprite.texture }
    }

    func testHealthySwingIsClean() {
        let h = hero()
        XCTAssertTrue(h.animator.playAttack(weapon: "axe", duration: 0.6))
        h.animator.update(deltaTime: 0.25)
        XCTAssertEqual(index(in: h.swing), 2)
        XCTAssertEqual(sprite.size.width, 80)
        XCTAssertEqual(sprite.colorBlendFactor, 0)
    }

    /// Мало здоровья — весь замах в крови, удар вспыхивает слабо, как в беге
    func testLowHealthSwingIsBloody() {
        let h = hero()
        h.animator.lowHealth = true
        XCTAssertTrue(h.animator.playAttack(weapon: "axe", duration: 0.6))
        XCTAssertEqual(sprite.size.width, 90, "размер — сразу от окровавленного набора")
        h.animator.update(deltaTime: 0.25)
        XCTAssertEqual(index(in: h.swingBlood), 2)
        XCTAssertEqual(sprite.colorBlendFactor, 0)
        h.animator.flashDamage(duration: 0.2)
        h.animator.update(deltaTime: 0.05)
        XCTAssertEqual(sprite.colorBlendFactor, 0.4, accuracy: 0.001)
        h.animator.update(deltaTime: 0.4)
        XCTAssertEqual(index(in: h.runBlood, "idle"), 2, "после замаха — окровавленная стойка")
        XCTAssertEqual(sprite.size.width, 51)
        XCTAssertEqual(sprite.colorBlendFactor, 0)
    }

    /// Удар посреди замаха: кадры меняются на окровавленные и обратно, номер кадра идёт дальше без скачка
    func testHitMidSwingKeepsThePhase() {
        let h = hero()
        XCTAssertTrue(h.animator.playAttack(weapon: "axe", duration: 0.6))
        h.animator.update(deltaTime: 0.15)
        XCTAssertEqual(index(in: h.swing), 1)
        h.animator.flashDamage(duration: 0.12)
        h.animator.update(deltaTime: 0.1)
        XCTAssertEqual(index(in: h.swingBlood), 2)
        XCTAssertEqual(sprite.size.width, 90)
        XCTAssertEqual(sprite.colorBlendFactor, 0, "кровь вместо красного")
        h.animator.update(deltaTime: 0.1)
        XCTAssertEqual(index(in: h.swing), 3)
        XCTAssertEqual(sprite.size.width, 80)
    }

    /// Нет окровавленного замаха — всё как раньше: целые кадры и сильный красный
    func testWithoutWoundedFramesSwingTurnsRed() {
        let h = hero(woundedSwing: false)
        h.animator.lowHealth = true
        XCTAssertTrue(h.animator.playAttack(weapon: "axe", duration: 0.6))
        h.animator.update(deltaTime: 0.05)
        XCTAssertEqual(index(in: h.swing), 0)
        XCTAssertEqual(sprite.colorBlendFactor, 0)
        h.animator.flashDamage(duration: 0.2)
        h.animator.update(deltaTime: 0.05)
        XCTAssertEqual(sprite.colorBlendFactor, 0.55, accuracy: 0.001)
        // Оттенок не застревает и меняет силу, когда замах кончился под вспышкой
        h.animator.flashDamage(duration: 1)
        h.animator.update(deltaTime: 0.6)
        XCTAssertEqual(sprite.colorBlendFactor, 0.4, accuracy: 0.001)
        h.animator.update(deltaTime: 1)
        XCTAssertEqual(sprite.colorBlendFactor, 0)
    }

    /// Пустой или чужой набор крови не ломает замах; папка `_damage` в список замахов не попадает
    func testOddWoundedSets() {
        let run = set("idle", 4, canvas: 50), swing = set("attack", 6, canvas: 80, weapons: ["axe"])
        let odd = CharacterAttack(normal: swing, damaged: self.set("run", 2, canvas: 90))
        XCTAssertNil(odd.damaged)
        let animator = CharacterAnimatorComponent(sprite: sprite, normal: run, damaged: nil, attacks: [odd], characterHeight: 100)
        animator.lowHealth = true
        XCTAssertTrue(animator.playAttack(weapon: "axe", duration: 0.6))
        animator.update(deltaTime: 0.05)
        XCTAssertEqual(index(in: swing), 0)
        XCTAssertFalse(CharacterAttack.folders(skin: "hero").contains { $0.hasSuffix(CharacterAttack.damagedSuffix) })
    }
}
