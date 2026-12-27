import SpriteKit
import XCTest
@testable import HordeEngine

/// Цифры урона: обычные — с обводкой, крит — число в звезде; узлы ходят по кругу, вид задаёт `skin.json`
final class DamageNumberTests: XCTestCase {
    private var world: SKNode!
    private var scene: SKScene!
    private var renderer: SKRenderer!
    private var time: TimeInterval = 1000
    private var shown: [MetaStore.Display: Bool] = [:]

    override func setUpWithError() throws {
        for option in [MetaStore.Display.damageNumbers, .critNumbers] {
            shown[option] = MetaStore.isOn(option)
            MetaStore.set(option, true)
        }
        scene = SKScene(size: CGSize(width: 844, height: 390))
        world = SKNode()
        scene.addChild(world)
        renderer = SKRenderer(device: try XCTUnwrap(MTLCreateSystemDefaultDevice()))
        renderer.scene = scene
    }

    override func tearDown() {
        for (option, on) in shown { MetaStore.set(option, on) }
        renderer.scene = nil
        super.tearDown()
    }

    private func play(_ seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 60) {
            time += 1.0 / 60
            renderer.update(atTime: time)
        }
    }

    private var numbers: [DamageNumberNode] { world.children.compactMap { $0 as? DamageNumberNode } }

    /// Ширина числа по видимым цифрам
    private func width(_ node: DamageNumberNode) -> CGFloat {
        let frames = node.digits.filter { !$0.isHidden }.map(\.frame)
        return (frames.map(\.maxX).max() ?? 0) - (frames.map(\.minX).min() ?? 0)
    }

    func testReuseDropsTheCritLook() throws {
        let pool = DamageNumberPool(worldNode: world)
        pool.show(1234, isCrit: true, at: .zero)
        let node = try XCTUnwrap(numbers.first)
        XCTAssertFalse(node.star.isHidden)
        XCTAssertEqual(node.digits.filter { !$0.isHidden }.count, 4)
        let critLayer = node.zPosition
        play(0.05)
        XCTAssertNotEqual(node.xScale, 1, "звезда выпрыгивает")
        play(1.5)
        XCTAssertTrue(numbers.isEmpty)

        pool.show(7, isCrit: false, at: .zero)
        XCTAssertTrue(try XCTUnwrap(numbers.first) === node, "узел — из пула")
        XCTAssertTrue(node.star.isHidden, "без звезды")
        XCTAssertEqual(node.digits.filter { !$0.isHidden }.count, 1)
        XCTAssertEqual(node.xScale, 1)
        XCTAssertEqual(node.alpha, 1)
        XCTAssertLessThan(node.zPosition, critLayer, "криты — поверх обычных")
        let art = DamageNumberArt.shared(Skin.current.damageNumbers)
        XCTAssertTrue(node.digits[0].texture === art.plain.digits[7])
        XCTAssertEqual(node.digits[0].size, art.plain.cell)
        play(1)
        XCTAssertTrue(numbers.isEmpty)
    }

    func testDigitsReadLeftToRight() throws {
        let pool = DamageNumberPool(worldNode: world), art = DamageNumberArt.shared(Skin.current.damageNumbers)
        pool.show(9051, isCrit: false, at: .zero)
        let digits = try XCTUnwrap(numbers.first).digits.filter { !$0.isHidden }.sorted { $0.position.x < $1.position.x }
        XCTAssertEqual(digits.count, 4)
        for (node, value) in zip(digits, [9, 0, 5, 1]) { XCTAssertTrue(node.texture === art.plain.digits[value]) }
    }

    /// Число любой длины — внутри звезды и не мельче, чем обычный урон был раньше
    func testNumberStaysInsideTheStar() throws {
        for big in [false, true] {
            let wasBig = MetaStore.isOn(.bigText)
            MetaStore.set(.bigText, big)
            defer { MetaStore.set(.bigText, wasBig) }
            let pool = DamageNumberPool(worldNode: world), style = Skin.current.damageNumbers
            for amount in [3, 42, 999, 1234, 99_999, 1_234_567] {
                pool.show(amount, isCrit: true, at: .zero)
                let node = try XCTUnwrap(numbers.first), art = DamageNumberArt.shared(style)
                let count = String(amount).count, k = art.fit(count).number
                XCTAssertLessThanOrEqual(width(node), node.star.size.width * (DamageNumberArt.starRoom + 0.01), "\(amount)")
                XCTAssertLessThanOrEqual(node.star.size.width, art.starSize.upperBound + 0.01)
                if count <= 5 { XCTAssertGreaterThanOrEqual(style.critSize * MetaStore.textScale * k, 12, "\(amount)") }
                play(1.5)
            }
        }
    }

    func testLimitAndSettings() {
        let pool = DamageNumberPool(worldNode: world)
        for i in 0..<60 { pool.show(i, isCrit: i % 3 == 0, at: .zero) }
        XCTAssertEqual(numbers.count, DamageNumberPool.maxActive)
        XCTAssertEqual(Set(numbers.map(\.zPosition)).count, numbers.count, "у каждого числа свой слой")
        play(1.5)
        XCTAssertTrue(numbers.isEmpty, "место освободилось")
        MetaStore.set(.critNumbers, false)
        pool.show(5, isCrit: true, at: .zero)
        XCTAssertTrue(numbers.isEmpty)
        pool.show(5, isCrit: false, at: .zero)
        XCTAssertEqual(numbers.count, 1)
        MetaStore.set(.damageNumbers, false)
        pool.show(5, isCrit: false, at: .zero)
        XCTAssertEqual(numbers.count, 1)
    }

    /// Атлас рисуется один раз на забег, а не на каждое попадание; крупный текст — новый
    func testArtIsDrawnOnce() {
        let was = MetaStore.isOn(.bigText)
        defer { MetaStore.set(.bigText, was) }
        MetaStore.set(.bigText, false)
        let style = Skin.current.damageNumbers, art = DamageNumberArt.shared(style)
        XCTAssertTrue(DamageNumberArt.shared(style) === art)
        MetaStore.set(.bigText, true)
        let big = DamageNumberArt.shared(style)
        XCTAssertFalse(big === art)
        XCTAssertGreaterThan(big.plain.cell.height, art.plain.cell.height)
    }

    func testSkinSetsTheLook() throws {
        let json = ##"{"damageNumbers": {"color": "#00FF00", "critSize": 24, "critIcon": "crown"}}"##
        let config = try JSONDecoder().decode(SkinConfig.self, from: Data(json.utf8))
        let skin = config.apply(to: .base, id: "t", roots: ["assets"], bundle: .main), base = Skin.base.damageNumbers
        XCTAssertEqual(skin.damageNumbers.color, SKColor(hex: "#00FF00"))
        XCTAssertEqual(skin.damageNumbers.critSize, 24)
        XCTAssertEqual(skin.damageNumbers.critIcon, "crown")
        XCTAssertEqual(skin.damageNumbers.size, base.size, "чего нет в файле — как в движке")
        XCTAssertEqual(skin.damageNumbers.outline, base.outline)
        XCTAssertEqual(SkinConfig().apply(to: skin, id: "n", roots: ["assets"], bundle: .main).damageNumbers, skin.damageNumbers, "скин берёт вид базы")
    }
}
