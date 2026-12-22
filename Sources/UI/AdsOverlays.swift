import SpriteKit

/// Сообщение с одной кнопкой (сундук за видео, «ролик ещё грузится», итог покупки)
final class MessageOverlay: DialogOverlay {
    var onClose: (() -> Void)?

    init(sceneSize: CGSize, title: String, lines: [String]) {
        super.init(sceneSize: sceneSize, dim: 0.75)
        addLabel(title, y: 80, size: 28, bold: true, color: DialogOverlay.gold)
        for (i, line) in lines.enumerated() {
            addLabel(line, y: 30 - CGFloat(i) * 26, size: 15, color: Skin.ink(0.9, alpha: 1))
        }
        addButton(L("OK"), at: CGPoint(x: 0, y: -90), role: .back) { [weak self] in self?.onClose?() }
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// «Без рекламы»: покупка навсегда, восстановление покупок (Apple требует кнопку), настройки согласия (ЕС)
final class AdsShopOverlay: DialogOverlay {
    var onClose: (() -> Void)?
    var onBuy: (() -> Void)?
    var onRestore: (() -> Void)?
    var onPrivacy: (() -> Void)?

    init(sceneSize: CGSize, price: String?, owned: Bool, privacy: Bool) {
        super.init(sceneSize: sceneSize, dim: 0.8)
        addLabel(L("NO ADS"), y: 120, size: 30, bold: true, color: DialogOverlay.gold)
        if owned {
            addLabel(L("Ads between runs are off. Thank you!"), y: 75, size: 15)
        } else {
            addLabel(L("Remove ads between runs forever."), y: 80, size: 15)
            addLabel(L("Rewarded videos stay optional."), y: 56, size: 13, color: Skin.ink(0.75, alpha: 1))
            let title = price.map { L("BUY · %@", $0) } ?? L("LOADING…")
            let buy = addButton(title, at: CGPoint(x: 0, y: 5), size: CGSize(width: 300, height: 52), tint: DialogOverlay.green) { [weak self] in
                self?.onBuy?()
            }
            if price == nil { buy.alpha = 0.5 }
        }
        addButton(L("RESTORE PURCHASES"), at: CGPoint(x: 0, y: -55), size: CGSize(width: 300, height: 44)) { [weak self] in
            self?.onRestore?()
        }
        var y: CGFloat = -110
        if privacy {
            addButton(L("PRIVACY CHOICES"), at: CGPoint(x: 0, y: y), size: CGSize(width: 300, height: 44)) { [weak self] in
                self?.onPrivacy?()
            }
            y -= 55
        }
        addButton(L("BACK"), at: CGPoint(x: 0, y: y), size: CGSize(width: 180, height: 44), role: .back) { [weak self] in self?.onClose?() }
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
