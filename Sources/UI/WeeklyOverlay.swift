import SpriteKit

/// Окно забега недели (`WeeklyRun`): герой и стволы, что здесь у всех одинаково, лучший результат, награды, сколько
/// дней осталось; START / LEADERBOARDS / CLOSE. Пока не открыт — до какой волны дойти
final class WeeklyOverlay: DialogOverlay {
    var onStart: (() -> Void)?
    var onClose: (() -> Void)?
    /// Кнопка таблиц — только если у игры есть таблица недели
    var onLeaderboards: (() -> Void)?

    init(sceneSize: CGSize, weekly: WeeklyRun, state: WeeklyRunState, unlocked: Bool, daysLeft: Int, hasBoard: Bool) {
        super.init(sceneSize: sceneSize, dim: 0.85)
        let grey = Skin.ink(0.75, alpha: 1)
        addLabel(L("WEEKLY RUN"), y: top - 42, size: 28, bold: true, color: DialogOverlay.gold)
        addLabel(L("Changes in %d days", daysLeft), y: top - 68, size: 11, color: grey)
        addKit(weekly, y: top - 102)
        let kit = ([weekly.playerClass?.title].compactMap { $0 } + weekly.weapons.map(\.title)).joined(separator: "  ·  ")
        addLabel(kit, y: top - 137, size: 13, bold: true)
        addLabel(L("Everyone gets the same hero, enemies and boosts."), y: top - 160, size: 12, color: grey)
        addLabel(L("Your gear, upgrades and coins stay outside."), y: top - 176, size: 12, color: grey)
        if unlocked {
            let best = state.best.map { L("Your best this week: %d points", $0) } ?? L("Not played this week yet")
            addLabel(best, y: top - 203, size: 15, bold: true, color: DialogOverlay.green)
            addRewards(weekly.rules.rewards ?? [], claimed: state.claimed, y: top - 230)
        } else {
            addLabel(L("Reach wave %d in a normal run to unlock", weekly.rules.unlockWave ?? 1), y: top - 214, size: 14, bold: true,
                     color: DialogOverlay.red)
        }
        var buttons: [(title: String, tint: SKColor?, role: GameButton.Role, action: () -> Void)] = []
        if unlocked { buttons.append((L("START"), DialogOverlay.green, .main, { [weak self] in self?.onStart?() })) }
        if hasBoard { buttons.append((L("LEADERBOARDS"), DialogOverlay.blue, .normal, { [weak self] in self?.onLeaderboards?() })) }
        buttons.append((L("CLOSE"), nil, .back, { [weak self] in self?.onClose?() }))
        let step: CGFloat = 197
        for (i, button) in buttons.enumerated() {
            addButton(button.title, at: CGPoint(x: (CGFloat(i) - CGFloat(buttons.count - 1) / 2) * step, y: top - 290),
                      size: CGSize(width: 177, height: 50), tint: button.tint, role: button.role, action: button.action)
        }
    }

    /// Портрет класса и картинки стволов в ряд
    private func addKit(_ weekly: WeeklyRun, y: CGFloat) {
        var textures = weekly.weapons.map { AssetStore.texture(.weapons, $0.iconName) }
        if let playerClass = weekly.playerClass { textures.insert(AssetStore.texture(.classes, "\(playerClass.rawValue)_icon"), at: 0) }
        let step: CGFloat = 60, side: CGFloat = 46
        for (i, texture) in textures.enumerated() {
            let aspect = texture.size().width / max(1, texture.size().height)
            let sprite = SKSpriteNode(texture: texture, size: CGSize(width: min(side, side * aspect), height: min(side, side / aspect)))
            sprite.position = CGPoint(x: (CGFloat(i) - CGFloat(textures.count - 1) / 2) * step, y: y)
            sprite.zPosition = 1
            addChild(sprite)
        }
    }

    /// «Волна 5: +300»: полученные — серые с галочкой
    private func addRewards(_ rewards: [GameRules.WeeklyRun.Reward], claimed: [Int], y: CGFloat) {
        guard !rewards.isEmpty else { return }
        let row = SKNode()
        row.name = "rewards"
        row.zPosition = 1
        var x: CGFloat = 0
        for reward in rewards {
            let done = claimed.contains(reward.wave)
            if done, let check = UIIcon.sprite("check", size: 13) {
                check.position = CGPoint(x: x + 6.5, y: 0)
                row.addChild(check)
                x += 17
            }
            let label = SKLabelNode(fontNamed: Skin.font(bold: !done))
            label.text = L("Wave %d", reward.wave) + ": +\(reward.coins)"
            label.fontSize = 13 * MetaStore.textScale
            label.fontColor = done ? Skin.ink(0.65, alpha: 1) : DialogOverlay.gold
            label.horizontalAlignmentMode = .left
            label.verticalAlignmentMode = .center
            label.position = CGPoint(x: x, y: 0)
            row.addChild(label)
            x += label.frame.width + 22
        }
        x -= 22
        let scale = min(1, (sceneSize.width - 60) / max(1, x))
        row.setScale(scale)
        row.position = CGPoint(x: -x * scale / 2, y: y)
        addChild(row)
    }
}
