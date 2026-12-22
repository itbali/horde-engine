import SpriteKit

/// Рекорды и история забегов (`RunHistory`): слева — лучшие показатели, мастерство класса, серия дней
/// и престиж; справа — последние забеги (дата, волны «с → до», убийства, монеты, итог иконкой).
final class RecordsScene: MenuPageScene {
    private static let gold = DialogOverlay.gold
    private static let grey = Skin.ink(0.75, alpha: 1)

    override var pageTitle: String { L("RECORDS") }
    override var pageIcon: String? { "trophy" }

    /// Таблицы Game Center (`skin.json` → `gameCenter`): внизу справа, рядом с BACK
    private func addLeaderboards() {
        guard PlatformConfig.current.gameCenter != nil else { return }
        let width: CGFloat = 150
        let button = GameButton(title: L("LEADERBOARDS"), size: CGSize(width: width, height: 42), fontSize: 12, icon: "trophy")
        button.position = CGPoint(x: 90 + 14 + width / 2, y: -top + 32)
        button.zPosition = 3
        button.name = "leaderboards"
        button.onTap = { [weak self] in self?.openLeaderboards() }
        content.addChild(button)
    }

    private func openLeaderboards() {
        Telemetry.leaderboardsOpened()
        guard !GameCenter.openLeaderboards(from: view?.window?.rootViewController) else { return }
        let message = MessageOverlay(sceneSize: size, title: "Game Center", lines: [
            L("You are not signed in to Game Center."), L("Sign in: iOS Settings, Game Center."),
        ])
        message.position = CGPoint(x: size.width / 2, y: size.height / 2)
        message.zPosition = 100
        message.onClose = { [weak message] in message?.removeFromParent() }
        addChild(message)
    }

    override func build() {
        addLeaderboards()
        let r = RunHistory.records
        let data = ProgressionStore.data
        func time(_ s: Int) -> String { s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                                                  : String(format: "%d:%02d", s / 60, s % 60) }
        var rows: [(String, String)] = [
            (L("Best wave"), "\(max(r.bestWave, data.maxWaveReached))"),
            (L("Most kills in a run"), "\(r.mostKills)"),
            (L("Most coins in a run"), "\(r.mostCoins)"),
            (L("Longest run"), time(r.longestSeconds)),
            (L("Runs"), "\(r.runs)"),
            (L("Bosses defeated"), "\(r.bosses)"),
            (L("Total kills"), "\(data.totalKills)"),
            (L("Time in battle"), time(r.totalSeconds)),
            (L("Daily challenges won"), "\(r.dailyWins)"),
            (L("Daily streak"), "\(data.dailyStreak)"),
        ]
        if let playerClass = ProgressionStore.playerClass {
            let kills = data.classKills[playerClass.rawValue] ?? 0
            rows.append((L("%@ level", playerClass.title), "\(ClassMastery.level(kills: kills))/\(ClassMastery.maxLevel)"))
        }
        if data.prestige > 0 { rows.append((L("Prestige"), "\(data.prestige)")) }

        // Лёжа колонки — от края до края, но не под вырезом камеры; на узких экранах (SE) они уже
        let insets = view?.safeAreaInsets ?? .zero
        let edge = virtualSize.width / 2 - max(12, max(insets.left, insets.right) / content.xScale)
        let leftX: CGFloat = portrait ? -200 : max(-420, -edge)
        let rightEdge: CGFloat = portrait ? 200 : min(400, edge)
        let valueX: CGFloat = portrait ? 140 : -80
        var y = top - 92
        let head = label(L("BEST"), size: 14, bold: true, color: Self.gold)
        head.horizontalAlignmentMode = .left
        head.position = CGPoint(x: leftX, y: y)
        content.addChild(head)
        y -= 24
        // Низкий экран (SE): строки чуть плотнее, чтобы последняя не зашла под кнопки
        let step = portrait ? 19 : min(19, (2 * top - 92 - 24 - 62) / CGFloat(max(1, rows.count - 1)))
        for (name, value) in rows {
            let n = label(name, size: 12, color: Self.grey)
            n.horizontalAlignmentMode = .left
            n.position = CGPoint(x: leftX, y: y)
            n.fit(width: valueX - leftX - 60)
            content.addChild(n)
            let v = label(value, size: 13, bold: true)
            v.horizontalAlignmentMode = .right
            v.position = CGPoint(x: valueX, y: y)
            content.addChild(v)
            y -= step
        }

        // Стоя — класс и престиж под показателями; лёжа там кнопка «Назад» и край экрана, поэтому справа
        if portrait { y = addClassAndPrestige(x: leftX, y: y, width: 340) }

        let listX: CGFloat = portrait ? -200 : -40
        var ly = portrait ? y - 60 : top - 92
        let listHead = label(L("LAST RUNS"), size: 14, bold: true, color: Self.gold)
        listHead.horizontalAlignmentMode = .left
        listHead.position = CGPoint(x: listX, y: ly)
        content.addChild(listHead)
        ly -= 24
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Localization.current.rawValue)
        formatter.setLocalizedDateFormatFromTemplate("dMMM HH:mm")
        // Лёжа под забегами стоят класс и престиж — забегов меньше
        let tight = !portrait && 2 * top < 385
        let runs = RunHistory.runs.prefix((portrait || ProgressionStore.playerClass == nil ? 8 : 5) - (tight ? 1 : 0))
        if runs.isEmpty {
            let empty = label(L("No runs yet"), size: 12, color: Self.grey)
            empty.horizontalAlignmentMode = .left
            empty.position = CGPoint(x: listX, y: ly)
            content.addChild(empty)
            ly -= 19
        }
        for run in runs {
            // Итог иконкой: испытание дня — календарь, погиб — череп, ушёл сам — галочка
            if let icon = UIIcon.sprite(run.daily ? "calendar" : (run.died ? "skull" : "check"), size: 13) {
                icon.position = CGPoint(x: listX + 6, y: ly)
                content.addChild(icon)
            }
            let text = "\(formatter.string(from: run.date))  " +
                L("W%d→%d", run.startWave, run.endWave) + "  " + L("%d kills", run.kills) + "  +\(run.coins)"
            let line = label(text, size: 11, color: run.daily ? Self.gold : (run.died ? Self.grey : Skin.ink(1)))
            line.horizontalAlignmentMode = .left
            line.position = CGPoint(x: listX + 18, y: ly)
            line.fit(width: portrait ? 382 : rightEdge - listX - 18)
            content.addChild(line)
            ly -= 19
        }
        if !portrait { addClassAndPrestige(x: listX, y: ly - 2, width: rightEdge - listX) }
    }

    /// Мастерство и навыки класса, кнопка престижа и пояснение к нему. Возвращает `y` под блоком
    @discardableResult
    private func addClassAndPrestige(x: CGFloat, y start: CGFloat, width: CGFloat) -> CGFloat {
        let data = ProgressionStore.data
        var y = start
        // Навыки класса: открытые — белые, закрытые — серые с замком и уровнем
        if let playerClass = ProgressionStore.playerClass {
            let kills = data.classKills[playerClass.rawValue] ?? 0
            let level = ClassMastery.level(kills: kills)
            // Что даёт уровень класса и сколько до следующего
            let bonus = label(ClassMastery.summary(kills: kills), size: 10, color: Self.gold)
            bonus.horizontalAlignmentMode = .left
            bonus.position = CGPoint(x: x, y: y + 3)
            bonus.fit(width: width)
            content.addChild(bonus)
            y -= portrait ? 22 : 14
            for perk in ClassMastery.perks(playerClass) {
                let open = level >= perk.level
                if let icon = UIIcon.sprite(open ? "medal" : "lock", size: 13) {
                    icon.position = CGPoint(x: x + 6, y: y)
                    content.addChild(icon)
                }
                let text = label("\(perk.title): \(perk.details)" + (open ? "" : "  " + L("(level %d)", perk.level)),
                                 size: 10, color: open ? Skin.ink(1) : Skin.ink(0.5, alpha: 1))
                text.horizontalAlignmentMode = .left
                text.position = CGPoint(x: x + 18, y: y)
                text.fit(width: width - 18)
                content.addChild(text)
                y -= 16
            }
        }

        // Престиж: с волны 100 — волны заново за постоянный бонус (с подтверждением)
        var noteX = x
        var buttonBottom = y
        if Prestige.canPrestige(maxWave: data.maxWaveReached, level: data.prestige) {
            let buttonWidth: CGFloat = portrait ? 180 : 140
            let button = GameButton(title: L("PRESTIGE"), size: CGSize(width: buttonWidth, height: 38),
                                    tint: DialogOverlay.gold, fontSize: 12, icon: "crown")
            button.position = CGPoint(x: x + buttonWidth / 2 - (portrait ? 5 : 0), y: y - 18)
            button.name = "prestige"
            button.onTap = { [weak self] in self?.confirmPrestige() }
            content.addChild(button)
            buttonBottom = y - 38
            // Лёжа места по высоте нет — пояснение справа от кнопки
            if portrait { y = buttonBottom } else { noteX = x + buttonWidth + 10 }
        }
        // Что такое престиж: видно всем, а не только в окне подтверждения
        if Prestige.maxLevel > 0 {
            let note = label(Prestige.about, size: 10, color: Self.grey)
            note.name = "prestigeNote"
            note.horizontalAlignmentMode = .left
            note.verticalAlignmentMode = .top
            note.numberOfLines = 0
            note.lineBreakMode = .byWordWrapping
            note.preferredMaxLayoutWidth = width - (noteX - x)
            note.position = CGPoint(x: noteX, y: y + 2)
            content.addChild(note)
            y -= note.frame.height
        }
        return min(y, buttonBottom)
    }

    private func confirmPrestige() {
        let next = ProgressionStore.data.prestige + 1
        let confirm = ConfirmOverlay(
            sceneSize: size, title: L("PRESTIGE %d?", next),
            message: L("Waves start from 1. Forever: +%d%% damage, +%d%% coins", 5 * next, 10 * next),
            confirmTitle: L("PRESTIGE"))
        confirm.position = CGPoint(x: size.width / 2, y: size.height / 2)
        confirm.zPosition = 100
        confirm.onCancel = { [weak confirm] in confirm?.removeFromParent() }
        confirm.onConfirm = { [weak self] in
            var data = ProgressionStore.data
            if Prestige.apply(&data) {
                ProgressionStore.data = data
                ProgressionStore.saveNow()
                Haptics.success()
            }
            self?.rebuild()
        }
        addChild(confirm)
    }
}
