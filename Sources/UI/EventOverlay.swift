import SpriteKit

/// Событие между волнами (`content/events.json`): значок, заголовок, текст и варианты строками — у каждого своя цена.
/// Последним всегда бесплатный отказ (пакет может назвать его по-своему). После выбора — итог и «Продолжить»
final class EventOverlay: DialogOverlay {
    struct Line {
        let text: String
        var icon: SKTexture?
        var color: SKColor = Skin.ink(1)
    }

    var onChoose: ((Int) -> Void)?
    var onDecline: (() -> Void)?
    private(set) var rows: [GameButton] = []
    private(set) var declineButton: GameButton!
    private let page = SKNode()
    override var entrance: [SKNode]? { rows + [declineButton] }

    private static let rowHeight: CGFloat = 56
    private static let rowStep: CGFloat = 62
    private static let pad: CGFloat = 20
    private var rowWidth: CGFloat { min(560, sceneSize.width - 60) }

    init(sceneSize: CGSize, event: RunEventDef, maxHP: Int, canPay: (RunEventDef.Cost?) -> Bool) {
        super.init(sceneSize: sceneSize, dim: 0.82)
        let title = addLabel(L(event.title), y: top - 40, size: 26, bold: true, color: DialogOverlay.gold)
        if let icon = UIIcon.sprite(event.icon, size: 46) {
            title.fit(width: self.sceneSize.width - 180)
            icon.position = CGPoint(x: -title.frame.width / 2 - 34, y: title.position.y)
            icon.zPosition = 1
            addChild(icon)
        }
        page.zPosition = 1
        addChild(page)
        // Крупный текст — пока история и варианты помещаются по высоте
        let rowsHeight = CGFloat(event.choices.filter { !$0.isDecline }.count) * Self.rowStep + 40
        var size = 12 * MetaStore.textScale
        var story = ChoiceCard.wrap([L(event.details)], size: size, width: rowWidth)
        if CGFloat(story.count) * size * 4 / 3 + 72 + rowsHeight > 2 * top {
            size = 12
            story = ChoiceCard.wrap([L(event.details)], size: size, width: rowWidth)
        }
        let step = size * 4 / 3
        for (i, line) in story.enumerated() {
            page.addChild(text(line, size: size, color: Skin.ink(0.85, alpha: 1), at: CGPoint(x: 0, y: top - 72 - CGFloat(i) * step)))
        }

        var y = top - 72 - CGFloat(max(1, story.count) - 1) * step - 16 - Self.rowHeight / 2
        for (index, choice) in event.choices.enumerated() where !choice.isDecline {
            let row = makeRow(choice, maxHP: maxHP, affordable: canPay(choice.cost))
            row.onTap = { [weak self] in self?.onChoose?(index) }
            row.position = CGPoint(x: 0, y: y)
            page.addChild(row)
            rows.append(row)
            y -= Self.rowStep
        }
        let decline = event.choices.first(where: \.isDecline)
        declineButton = GameButton(title: decline.map { L($0.title) } ?? L("Walk away"), size: CGSize(width: 260, height: 42), fontSize: 13)
        if let label = declineButton.label { label.fit(width: 230) }
        declineButton.position = CGPoint(x: 0, y: y + 6)
        declineButton.onTap = { [weak self] in self?.onDecline?() }
        page.addChild(declineButton)
    }

    /// Что случилось: строки со значками и «Продолжить»
    func showResult(_ lines: [Line], then done: @escaping () -> Void) {
        page.removeAllChildren()
        rows = []
        var y = top - 100
        for line in lines {
            let left: CGFloat = line.icon == nil ? 0 : 34
            let wrapped = ChoiceCard.wrap([line.text], size: 13, width: rowWidth - left)
            let widest = wrapped.map { ChoiceCard.textWidth($0, font: Skin.font, size: 13) }.max() ?? 0
            let height = max(line.icon == nil ? 0 : 28, CGFloat(wrapped.count) * 18)
            if let texture = line.icon {
                let icon = SKSpriteNode(texture: texture)
                let aspect = texture.size().width / max(1, texture.size().height)
                icon.size = aspect > 1 ? CGSize(width: 26, height: 26 / aspect) : CGSize(width: 26 * aspect, height: 26)
                icon.position = CGPoint(x: -(widest + left) / 2 + 13, y: y - height / 2)
                page.addChild(icon)
            }
            for (i, row) in wrapped.enumerated() {
                let first = y - height / 2 + CGFloat(wrapped.count - 1) * 9
                page.addChild(text(row, size: 13, color: line.color, at: CGPoint(x: left / 2, y: first - CGFloat(i) * 18)))
            }
            y -= height + 10
        }
        let button = GameButton(title: L("CONTINUE"), size: CGSize(width: 240, height: 52), tint: DialogOverlay.green, fontSize: 14)
        button.position = CGPoint(x: 0, y: y - 34)
        button.zPosition = 1
        button.onTap = done
        button.role = .main
        page.addChild(button)
        declineButton = button
    }

    /// Строка варианта: название и пояснение слева, цена справа (не хватает — красная, строка закрыта)
    private func makeRow(_ choice: RunEventDef.Choice, maxHP: Int, affordable: Bool) -> GameButton {
        let row = GameButton(title: "", size: CGSize(width: rowWidth, height: Self.rowHeight), tint: DialogOverlay.blue)
        row.isEnabled = affordable
        let left = -rowWidth / 2 + Self.pad
        var right = rowWidth / 2 - Self.pad
        let color = affordable ? DialogOverlay.gold : DialogOverlay.red
        func price(_ value: String, icon: String) {
            let label = text(value, size: 14, bold: true, color: color, at: CGPoint(x: right, y: 0), align: .right)
            row.addChild(label)
            right -= label.frame.width + 5
            if let sprite = UIIcon.sprite(icon, size: 20) {
                sprite.position = CGPoint(x: right - 10, y: 0)
                sprite.zPosition = 2
                row.addChild(sprite)
                right -= 24
            }
            right -= 8
        }
        let hp = RunEvents.hpCost(choice.cost, maxHP: maxHP)
        if hp > 0 { price("-\(hp)", icon: "stat_hp") }
        if let coins = choice.cost?.coins, coins > 0 { price("\(coins)", icon: "coins") }
        let title = text(L(choice.title), size: 14 * MetaStore.textScale, bold: true, color: Skin.ink(1),
                         at: CGPoint(x: left, y: choice.details == nil ? 0 : 9), align: .left)
        title.fit(width: right - left)
        row.addChild(title)
        if let details = choice.details {
            let note = text(L(details), size: 11 * MetaStore.textScale, color: Skin.ink(0.8, alpha: 1), at: CGPoint(x: left, y: -10), align: .left)
            note.fit(width: right - left)
            row.addChild(note)
        }
        return row
    }

    private func text(_ string: String, size: CGFloat, bold: Bool = false, color: SKColor, at point: CGPoint,
                      align: SKLabelHorizontalAlignmentMode = .center) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Skin.font(bold: bold))
        label.text = string
        label.fontSize = size
        label.fontColor = color
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = align
        label.position = point
        label.zPosition = 2
        return label
    }
}
