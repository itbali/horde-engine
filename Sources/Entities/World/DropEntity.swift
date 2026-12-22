import SpriteKit

/// Пикап на земле 2.0.1 (`DroppedItem`: lootType medkit / ammo / coin, gameItem,
/// rarityGlow). Лут с врагов живёт 5 с (с 4-й гаснет) и притягивается в радиусе
/// подбора; экипировка живёт 10 с, не притягивается, подбирается вплотную.
final class DropEntity: SKNode {

    enum Kind {
        /// support/credit_crate: монеты × Greed
        case coin(Int)
        /// support/medkit: +25 HP
        case medkit
        /// support/ammo_box: полный магазин
        case ammoBox
        /// Предмет экипировки (свечение по редкости)
        case item(GameItem)
        /// props/buff_chest из разбитого ящика: случайный бафф на 20 с
        case buffChest
    }

    let kind: Kind
    /// Множитель серии убийств на момент убийства (монеты подбирают позже — серия к тому времени гаснет)
    var comboMultiplier = 1.0
    var isItem: Bool {
        if case .item = kind { return true }
        return false
    }

    private var age: TimeInterval = 0
    private let lifetime: TimeInterval
    private var magnetized = false
    private var magnetSpeed: CGFloat = 300 * EnemyType.worldScale

    init(kind: Kind, position: CGPoint) {
        self.kind = kind
        switch kind {
        case .item, .coin, .buffChest: lifetime = 10
        default: lifetime = 5
        }
        super.init()
        self.position = position
        zPosition = GameConfig.Z.obstacles + 5

        switch kind {
        case .coin:
            addIcon(.support, "credit_crate", size: 34)
        case .medkit:
            addIcon(.support, "medkit", size: 34)
        case .ammoBox:
            addIcon(.support, "ammo_box", size: 34)
        case .buffChest:
            addIcon(.props, "buff_chest", size: 40)
            PropsManager.pulse(children.last as! SKSpriteNode, SKColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), 0.35, 1.4, phase: 0)
        case .item(let item):
            let c = item.rarity.color
            // Светящееся кольцо цвета редкости (`effects/loot_glow`, белое — перекрашивается)
            if let ring = VFX.groundRing("loot_glow", radius: 26, squash: 1,
                                         tint: SKColor(red: c.r, green: c.g, blue: c.b, alpha: 1), spin: 8) {
                addChild(ring)
            } else {
            let glow = SKShapeNode(circleOfRadius: 26)
            glow.fillColor = SKColor(red: c.r, green: c.g, blue: c.b, alpha: 0.28)
            glow.strokeColor = SKColor(red: c.r, green: c.g, blue: c.b, alpha: 0.85)
            glow.lineWidth = 2
            glow.run(.repeatForever(.sequence([.scale(to: 1.15, duration: 0.5), .scale(to: 1, duration: 0.5)])))
            addChild(glow)
            }
            if let texture = AssetStore.optionalTexture(subdirectory: "items", item.iconName) {
                let sprite = SKSpriteNode(texture: texture)
                sprite.size = CGSize(width: 38, height: 38)
                sprite.zPosition = 1
                addChild(sprite)
            }
            ColorMark.add(ColorMark(item.rarity), to: self, at: CGPoint(x: 19, y: 19), size: 20)
        }
        // Выпадение: выскакивает из точки с отскоком
        setScale(0.2)
        run(.sequence([.scale(to: 1.25, duration: 0.12), .scale(to: 1, duration: 0.1)]))
        // Лут «подпрыгивает», как в 2.0.1/TS
        if !isItem {
            run(.repeatForever(.sequence([.moveBy(x: 0, y: 5, duration: 0.35), .moveBy(x: 0, y: -5, duration: 0.35)])))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func addIcon(_ category: AssetCategory, _ name: String, size: CGFloat) {
        let sprite = SKSpriteNode(texture: AssetStore.texture(category, name))
        let aspect = sprite.texture!.size().width / sprite.texture!.size().height
        sprite.size = CGSize(width: size * aspect, height: size)
        addChild(sprite)
    }

    enum TickResult { case keep, collected, expired }

    /// Магнит, подбор и исчезновение по таймеру
    func tick(deltaTime dt: TimeInterval, playerPosition: CGPoint, magnetRadius: CGFloat) -> TickResult {
        age += dt
        if age >= lifetime { return .expired }
        if age > lifetime - 1 { alpha = CGFloat(lifetime - age) }

        let dx = playerPosition.x - position.x
        let dy = playerPosition.y - position.y
        let distSq = dx * dx + dy * dy
        let collectRadius: CGFloat = isItem ? 50 * EnemyType.worldScale : 30
        if distSq <= collectRadius * collectRadius { return .collected }

        if !isItem {
            if !magnetized, distSq <= magnetRadius * magnetRadius { magnetized = true }
            if magnetized {
                let dist = sqrt(distSq)
                magnetSpeed += 600 * CGFloat(dt)
                let step = min(dist, magnetSpeed * CGFloat(dt))
                position.x += dx / dist * step
                position.y += dy / dist * step
            }
        }
        return .keep
    }
}
