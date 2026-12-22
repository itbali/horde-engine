import SpriteKit

extension DialogOverlay {
    /// «Поделиться» — в правом верхнем углу окна: нижние ряды экрана гибели заняты (на iPhone SE места нет)
    @discardableResult
    func addShareButton(_ action: @escaping (GameButton) -> Void) -> GameButton {
        let size = CGSize(width: 130, height: 36)
        weak var made: GameButton?
        let x = min(330, sceneSize.width / 2 - size.width / 2 - 16)
        let button = addButton(L("SHARE"), at: CGPoint(x: x, y: top - 34), size: size, tint: DialogOverlay.blue) {
            if let made { action(made) }
        }
        button.name = "share"
        made = button
        // Длинный заголовок (немецкий на iPad стоя) — чуть мельче, чтобы не заходил под кнопку
        let frame = button.calculateAccumulatedFrame().insetBy(dx: -8, dy: 0)
        for label in children.compactMap({ $0 as? SKLabelNode }) where label.frame.intersects(frame) {
            label.fit(width: 2 * (frame.minX - label.position.x))
        }
        return button
    }
}

/// Два разных сохранения (`CloudSave`): что на устройстве и что в iCloud — волна, монеты, престиж, когда играли.
/// Решает игрок; отвергнутое остаётся запасной копией
final class CloudConflictOverlay: DialogOverlay {
    var onChoice: ((CloudSave.Choice) -> Void)?

    init(sceneSize: CGSize, device: CloudSave.Save, cloud: CloudSave.Snapshot) {
        super.init(sceneSize: sceneSize, dim: 0.9)
        addLabel(L("TWO SAVES FOUND"), y: top - 42, size: 28, bold: true, color: DialogOverlay.gold)
        addParagraph(L("Choose the progress to keep. The other one stays on this device as a backup."), y: top - 72, size: 12, step: 16,
                     width: min(560, self.sceneSize.width - 60), maxLines: 2, color: Skin.ink(0.8, alpha: 1))
        let width = min(290, (self.sceneSize.width - 50) / 2)
        let x = width / 2 + 8
        addCard(L("THIS DEVICE"), subtitle: nil, wave: device.wave, coins: device.coins, prestige: device.prestige,
                playedAt: device.playedAt, x: -x, width: width, tint: DialogOverlay.green, choice: .device)
        addCard("iCloud", subtitle: cloud.device, wave: cloud.wave, coins: cloud.coins, prestige: cloud.prestige,
                playedAt: cloud.playedAt ?? cloud.savedAt, x: x, width: width, tint: DialogOverlay.blue, choice: .cloud)
        addButton(L("DECIDE LATER"), at: CGPoint(x: 0, y: top - 335), size: CGSize(width: 220, height: 40), role: .back) { [weak self] in
            self?.onChoice?(.later)
        }
    }

    private func addCard(_ title: String, subtitle: String?, wave: Int, coins: Int, prestige: Int, playedAt: Date?, x: CGFloat,
                         width: CGFloat, tint: SKColor, choice: CloudSave.Choice) {
        let card = SKShapeNode(rectOf: CGSize(width: width, height: 200), cornerRadius: 8)
        card.fillColor = Skin.ink(0.12, alpha: 1)
        card.strokeColor = tint
        card.lineWidth = 2
        card.position = CGPoint(x: x, y: top - 205)
        card.zPosition = 1
        addChild(card)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Localization.current.rawValue)
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let rows: [(String, CGFloat, Bool, SKColor)] = [
            ([title, subtitle].compactMap { $0 }.joined(separator: " · "), 14, true, tint),
            (L("Wave %d", wave) + (prestige > 0 ? " · " + L("Prestige") + " \(prestige)" : ""), 20, true, Skin.ink(1)),
            (L("%d coins", coins), 14, false, DialogOverlay.gold),
            (playedAt.map(formatter.string(from:)) ?? L("No runs yet"), 11, false, Skin.ink(0.75, alpha: 1)),
        ]
        for (i, row) in rows.enumerated() {
            let label = addLabel(row.0, y: card.position.y + [80, 50, 22, -2][i], size: row.1, bold: row.2, color: row.3)
            label.position.x = x
            label.zPosition = 2
            label.fit(width: width - 24)
        }
        addButton(L("KEEP THIS"), at: CGPoint(x: x, y: card.position.y - 58), size: CGSize(width: width - 40, height: 48), tint: tint) { [weak self] in
            self?.onChoice?(choice)
        }
    }
}

/// Своё окно перед системным разрешением на уведомления (`DailyReminder`)
final class ReminderOverlay: DialogOverlay {
    var onAnswer: ((Bool) -> Void)?

    init(sceneSize: CGSize) {
        super.init(sceneSize: sceneSize, dim: 0.85)
        addLabel(L("DAILY REMINDER"), y: 90, size: 28, bold: true, color: DialogOverlay.gold)
        addLabel(L("Remind you about the daily challenge?"), y: 45, size: 15, bold: true)
        addParagraph(L("One notification a day, only if it is not done yet. You can turn it off in the settings."), y: 15, size: 13, step: 18,
                     width: min(520, self.sceneSize.width - 60), maxLines: 3, color: Skin.ink(0.8, alpha: 1))
        addButton(L("NOT NOW"), at: CGPoint(x: -140, y: -80), role: .back) { [weak self] in self?.onAnswer?(false) }
        addButton(L("REMIND ME"), at: CGPoint(x: 140, y: -80), tint: DialogOverlay.green) { [weak self] in self?.onAnswer?(true) }
    }
}
