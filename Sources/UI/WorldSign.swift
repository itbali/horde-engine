import SpriteKit

/// Подпись над предметом в мире: что там и зачем туда идти. Поверх темноты подземелья и тумана, с тёмной подложкой и тенью.
/// Длинное переносится по словам; растёт вверх. Обычно над предметом, а у верхнего края экрана сползает на него
/// (`EncounterNode.placeSign`)
final class WorldSign: SKNode {
    struct Line: Equatable {
        let text: String
        var color = Skin.ink(1)
        /// Крупно: «ГЛУБЖЕ»
        var isTitle = false
    }

    /// Выше темноты (`WorldAmbience`), ниже цифр урона
    static let layer = DamageNumberPool.layer - 1
    /// 19 при отдалённой камере — 9 pt на экране, мельче не читается
    private static let titleSize: CGFloat = 24, textSize: CGFloat = 21, smallest: CGFloat = 19

    private(set) var lines: [Line] = []
    /// Сколько места занимает вверх от своего нуля
    private(set) var height: CGFloat = 0
    /// Половина ширины вместе с подложкой
    private(set) var reach: CGFloat = 0
    private var width: CGFloat = 0

    /// `width` — единиц мира, шире строки не станут. То же самое второй раз ничего не стоит
    func show(_ lines: [Line], width: CGFloat) {
        guard lines != self.lines || width != self.width else { return }
        (self.lines, self.width) = (lines, width)
        removeAllChildren()
        var rows: [SKLabelNode] = []
        for line in lines {
            var size = (line.isTitle ? Self.titleSize : Self.textSize) * MetaStore.textScale
            // Чуть не влезло — лучше немного мельче, чем лишняя строка
            let least = max(Self.smallest, size * 0.8), full = ChoiceCard.textWidth(line.text, font: Skin.boldFont, size: size)
            if full > width, full * least / size <= width { size = (size * width / full * 2).rounded(.down) / 2 }
            for text in ChoiceCard.wrap([line.text], font: Skin.boldFont, size: size, width: width) {
                let label = SKLabelNode(fontNamed: Skin.boldFont)
                label.text = text
                label.fontSize = size
                label.fontColor = line.color
                label.verticalAlignmentMode = .center
                // Слово шире подписи — ужать его, а не вылезти на соседа
                label.fit(width: width)
                TextPlate.addShadow(to: label)
                rows.append(label)
            }
        }
        var y: CGFloat = 0
        for label in rows.reversed() {
            let height = label.fontSize * 1.25
            label.position = CGPoint(x: 0, y: y + height / 2)
            label.zPosition = 0.5
            y += height
            addChild(label)
        }
        height = y + 4
        guard let widest = rows.map(\.frame.width).max() else { return }
        reach = widest / 2 + 10
        let plate = SKShapeNode(rect: CGRect(x: -widest / 2 - 10, y: -4, width: widest + 20, height: y + 8), cornerRadius: 8)
        plate.fillColor = Skin.ink(0.05, alpha: 0.5)
        plate.strokeColor = .clear
        addChild(plate)
    }
}
