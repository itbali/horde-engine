import SpriteKit

/// Всплывающие цифры урона с пулом узлов: при 20 выстрелах в секунду создавать их на каждое попадание
/// непозволительно. Вид — `Skin.DamageNumbers`, готовые картинки — `DamageNumberArt`
final class DamageNumberPool {
    private var pool: [DamageNumberNode] = []
    private weak var worldNode: SKNode?
    private let style: Skin.DamageNumbers
    /// Потолок одновременно висящих цифр (спам миниган + толпа)
    private var activeCount = 0
    static let maxActive = 40
    /// Каждому числу свой слой: у сцены `ignoresSiblingOrder`, иначе цифры соседей перемешались бы
    private var turn = 0

    /// Над темнотой, туманом и виньеткой (`WorldAmbience`), под HUD: урон читается и в подземелье
    static let layer = GameConfig.Z.hud - 17

    init(worldNode: SKNode, style: Skin.DamageNumbers = Skin.current.damageNumbers) {
        self.worldNode = worldNode
        self.style = style
        // Атлас — при входе в забег, а не на первом попадании
        _ = DamageNumberArt.shared(style)
    }

    func show(_ amount: Int, isCrit: Bool, at point: CGPoint) {
        // Вкладка SCREEN настроек: обычные цифры и криты выключаются по отдельности
        guard MetaStore.isOn(isCrit ? .critNumbers : .damageNumbers) else { return }
        guard let worldNode, activeCount < Self.maxActive else { return }
        activeCount += 1
        turn = (turn + 1) % 100

        let node = pool.popLast() ?? DamageNumberNode()
        node.configure(amount, isCrit: isCrit, art: .shared(style))
        node.position = CGPoint(x: point.x + .random(in: -12...12), y: point.y + .random(in: 8...22))
        // Криты — поверх обычных
        node.zPosition = Self.layer + (isCrit ? 1 : 0) + CGFloat(turn) * 0.01
        worldNode.addChild(node)
        node.run(isCrit ? Self.critFlight : Self.flight) { [weak self, weak node] in
            guard let node else { return }
            node.removeFromParent()
            self?.activeCount -= 1
            self?.pool.append(node)
        }
    }

    private static let flight = SKAction.group([
        .moveBy(x: 0, y: 34, duration: 0.55),
        .sequence([.wait(forDuration: 0.25), .fadeOut(withDuration: 0.3)]),
    ])

    /// Звезда выпрыгивает, замирает, чтобы число успели прочесть, и уходит вверх
    private static let critFlight = SKAction.sequence([
        .scale(to: 0.4, duration: 0),
        .scale(to: 1.3, duration: 0.09),
        .scale(to: 1, duration: 0.08),
        .wait(forDuration: 0.18),
        .group([.moveBy(x: 0, y: 36, duration: 0.4), .sequence([.wait(forDuration: 0.1), .fadeOut(withDuration: 0.3)])]),
    ])
}

/// Число из кусков атласа; у крита под цифрами звезда
final class DamageNumberNode: SKNode {
    static let tilt: CGFloat = 0.2

    let star = SKSpriteNode()
    private(set) var digits: [SKSpriteNode] = []

    override init() {
        super.init()
        star.isHidden = true
        addChild(star)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Узел приходит из пула с чужим видом: здесь сбрасывается всё
    func configure(_ amount: Int, isCrit: Bool, art: DamageNumberArt) {
        removeAllActions()
        setScale(1)
        alpha = 1
        var values: [Int] = [], rest = max(0, amount)
        repeat {
            values.append(rest % 10)
            rest /= 10
        } while rest > 0
        values.reverse()

        let face = isCrit ? art.crit : art.plain
        var k: CGFloat = 1
        star.isHidden = !isCrit
        if isCrit {
            let fit = art.fit(values.count)
            k = fit.number
            star.texture = art.star
            star.size = CGSize(width: fit.star, height: fit.star)
            // Звезда чуть повёрнута, каждый раз по-своему; число — прямо
            star.zRotation = .random(in: -Self.tilt...Self.tilt)
        }
        while digits.count < values.count {
            let digit = SKSpriteNode()
            digit.zPosition = 0.005
            addChild(digit)
            digits.append(digit)
        }
        for (i, digit) in digits.enumerated() {
            digit.isHidden = i >= values.count
            guard i < values.count else { continue }
            digit.texture = face.digits[values[i]]
            digit.size = CGSize(width: face.cell.width * k, height: face.cell.height * k)
            digit.position = CGPoint(x: (CGFloat(i) - CGFloat(values.count - 1) / 2) * face.step * k, y: 0)
        }
    }
}
