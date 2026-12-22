import SpriteKit

/// Всплывающие цифры урона с пулом лейблов — при 20 выстрелах в секунду
/// создание SKLabelNode на каждое попадание непозволительно.
final class DamageNumberPool {
    private var pool: [SKLabelNode] = []
    private weak var worldNode: SKNode?
    /// Потолок одновременно висящих цифр (спам миниган + толпа)
    private var activeCount = 0
    private let maxActive = 40

    init(worldNode: SKNode) {
        self.worldNode = worldNode
    }

    func show(_ amount: Int, isCrit: Bool, at point: CGPoint) {
        // Вкладка SCREEN настроек: обычные цифры и криты выключаются по отдельности
        guard MetaStore.isOn(isCrit ? .critNumbers : .damageNumbers) else { return }
        guard let worldNode, activeCount < maxActive else { return }
        activeCount += 1

        let label = pool.popLast() ?? Self.makeLabel()
        label.text = "\(amount)"
        label.fontSize = (isCrit ? 17 : 12) * MetaStore.textScale
        label.fontColor = isCrit
            ? SKColor(red: 1, green: 0.85, blue: 0.2, alpha: 1)
            : Skin.ink(1, alpha: 0.95)
        label.alpha = 1
        label.position = CGPoint(x: point.x + .random(in: -12...12), y: point.y + .random(in: 8...22))
        worldNode.addChild(label)

        label.run(.sequence([
            .group([
                .moveBy(x: 0, y: 34, duration: 0.55),
                .sequence([.wait(forDuration: 0.25), .fadeOut(withDuration: 0.3)]),
            ]),
            .removeFromParent(),
            .run { [weak self] in
                self?.activeCount -= 1
                self?.pool.append(label)
            },
        ]))
    }

    private static func makeLabel() -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.boldFont)
        label.verticalAlignmentMode = .center
        label.zPosition = GameConfig.Z.effects + 1
        return label
    }
}
