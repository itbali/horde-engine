import SpriteKit

/// Окно для старых игроков (`LegacyNotice`, 2.1): что изменилось и две кнопки — «Сбросить прогресс»
/// и «Продолжить». Текст переносится по строкам, а не сжимается (правило владельца: не мельче 9–10 pt)
final class LegacyNoticeOverlay: DialogOverlay {
    var onChoice: ((_ reset: Bool) -> Void)?
    static let messageWidth: CGFloat = 520
    static let messageSize: CGFloat = 15

    private(set) var message: SKLabelNode!

    init(sceneSize: CGSize) {
        super.init(sceneSize: sceneSize, dim: 0.85)
        addLabel(L("GAME UPDATED"), y: 105, size: 28, bold: true, color: DialogOverlay.gold)
        let text = SKLabelNode(fontNamed: Skin.font)
        text.text = L("Version 2.1 reworks the game balance: new enemies, mini-bosses and class progression. We recommend starting over.")
        text.fontSize = Self.messageSize
        text.fontColor = Skin.ink(0.9, alpha: 1)
        text.numberOfLines = 0
        text.lineBreakMode = .byWordWrapping
        text.preferredMaxLayoutWidth = min(Self.messageWidth, self.sceneSize.width - 60)
        text.horizontalAlignmentMode = .center
        text.verticalAlignmentMode = .center
        text.position = CGPoint(x: 0, y: 28)
        text.zPosition = 1
        addChild(text)
        message = text
        addButton(L("RESET PROGRESS"), at: CGPoint(x: -140, y: -80), size: CGSize(width: 260, height: 52),
                  tint: DialogOverlay.red) { [weak self] in self?.onChoice?(true) }
        addButton(L("KEEP PLAYING"), at: CGPoint(x: 140, y: -80), size: CGSize(width: 260, height: 52),
                  tint: DialogOverlay.green, role: .main) { [weak self] in self?.onChoice?(false) }
    }
}
