import SpriteKit

/// Знак рядом с цветом (настройка COLOR MARKS): у каждой редкости своя фигура, у аптечки и сундука — своя.
/// Включено — смысл читается и без цвета
enum ColorMark: String {
    case common = "●", magic = "◆", rare = "▲", legendary = "★", set = "■"
    case heal = "+", chest = "?", danger = "!"

    static var isOn: Bool { MetaStore.isOn(.colorMarks) }

    init(_ rarity: ItemRarity) {
        switch rarity {
        case .common: self = .common
        case .magic: self = .magic
        case .rare: self = .rare
        case .legendary: self = .legendary
        case .set: self = .set
        }
    }

    /// Белая фигура с тёмной подводкой: видна на любом фоне. Цвет — у того, что она помечает
    func node(size: CGFloat, color: SKColor = .white) -> SKNode {
        let node = SKNode()
        for (offset, ink) in [(CGPoint(x: 1.2, y: -1.2), true), (CGPoint(x: -1.2, y: 1.2), true), (.zero, false)] {
            let label = SKLabelNode(fontNamed: Skin.boldFont)
            label.text = rawValue
            label.fontSize = size
            label.fontColor = ink ? SKColor(white: 0, alpha: 0.85) : color
            label.verticalAlignmentMode = .center
            label.horizontalAlignmentMode = .center
            label.position = offset
            label.zPosition = ink ? 0 : 1
            node.addChild(label)
        }
        node.name = "colorMark"
        return node
    }

    /// Поставить знак, если они включены
    static func add(_ mark: @autoclosure () -> ColorMark, to parent: SKNode, at point: CGPoint, size: CGFloat, z: CGFloat = 5) {
        guard isOn else { return }
        let node = mark().node(size: size)
        node.position = point
        node.zPosition = z
        parent.addChild(node)
    }

    /// Цена, на которую не хватает монет: не только красная, но и с крестиком
    static func price(_ text: String, affordable: Bool) -> String { isOn && !affordable ? "✕ " + text : text }
}
