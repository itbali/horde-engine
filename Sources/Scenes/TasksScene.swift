import SpriteKit

/// Недельные задания (`WeeklyTasks`): 4 задания на неделю с полосой прогресса и кнопкой «Забрать»,
/// внизу — испытание дня и серия дней (`DailyStreak`).
final class TasksScene: MenuPageScene {
    override var pageTitle: String { L("WEEKLY TASKS") }
    override var pageIcon: String? { "tasks" }

    override func build() {
        let week = WeeklyTasks.weekKey(Date())
        let state = WeeklyTasks.normalized(ProgressionStore.data.weekly, week: week)
        let tasks = WeeklyTasks.tasks(week: week)
        let rowWidth: CGFloat = min(640, virtualSize.width - 60)
        var y = top - 95
        for task in tasks {
            let progress = min(task.goal, state.progress[task.id] ?? 0)
            let claimed = state.claimed.contains(task.id)
            let done = progress >= task.goal

            let row = SKNode()
            row.position = CGPoint(x: 0, y: y)
            content.addChild(row)
            let back = SKShapeNode(rectOf: CGSize(width: rowWidth, height: 54), cornerRadius: 6)
            back.fillColor = Skin.ink(0.08, alpha: 0.9)
            back.strokeColor = done ? DialogOverlay.gold.withAlphaComponent(0.7) : Skin.ink(0.3, alpha: 1)
            row.addChild(back)

            let title = label(task.title, size: 13, bold: true, color: claimed ? Skin.ink(0.55, alpha: 1) : Skin.ink(1))
            title.horizontalAlignmentMode = .left
            title.position = CGPoint(x: -rowWidth / 2 + 14, y: 10)
            title.fit(width: rowWidth - 220)
            row.addChild(title)

            // Полоса прогресса
            let barWidth = rowWidth - 250
            let bar = SKSpriteNode(color: Skin.ink(0.2, alpha: 1), size: CGSize(width: barWidth, height: 7))
            bar.anchorPoint = CGPoint(x: 0, y: 0.5)
            bar.position = CGPoint(x: -rowWidth / 2 + 14, y: -10)
            row.addChild(bar)
            let fill = SKSpriteNode(color: done ? DialogOverlay.green : SKColor(red: 0.4, green: 0.75, blue: 1, alpha: 1),
                                    size: CGSize(width: barWidth * CGFloat(progress) / CGFloat(max(1, task.goal)), height: 7))
            fill.anchorPoint = CGPoint(x: 0, y: 0.5)
            fill.position = bar.position
            row.addChild(fill)
            let count = label("\(progress)/\(task.goal)", size: 10, color: Skin.ink(0.75, alpha: 1))
            count.horizontalAlignmentMode = .left
            count.position = CGPoint(x: -rowWidth / 2 + 20 + barWidth, y: -10)
            row.addChild(count)

            if claimed {
                if let check = UIIcon.sprite("check", size: 26) {
                    check.position = CGPoint(x: rowWidth / 2 - 60, y: 0)
                    row.addChild(check)
                }
            } else {
                let button = GameButton(title: done ? L("CLAIM %d", task.reward) : "\(task.reward)",
                                        size: CGSize(width: 130, height: 36),
                                        tint: done ? DialogOverlay.gold : nil, fontSize: 12, icon: "coins")
                button.position = CGPoint(x: rowWidth / 2 - 76, y: 0)
                button.isEnabled = done
                button.onTap = { [weak self] in
                    var data = ProgressionStore.data
                    if WeeklyTasks.claim(task, data: &data, week: week) > 0 {
                        ProgressionStore.data = data
                        ProgressionStore.saveNow()
                        SFXManager.shared.play(.pickupCoin)
                        Haptics.success()
                    }
                    self?.rebuild()
                }
                row.addChild(button)
            }
            y -= 62
        }

        // Испытание дня и серия
        let data = ProgressionStore.data
        let daily = DailyChallenge.today
        let claimedToday = !daily.isUnclaimed(lastClaimed: data.dailyClaimed)
        let streakNow = claimedToday ? data.dailyStreak
            : DailyStreak.next(streak: data.dailyStreak, lastDay: data.dailyClaimed, today: daily.day)
        let bonus = Int((DailyStreak.bonus(streak: streakNow) * 100).rounded())
        let line = label(L("Daily streak: %d (+%d%% reward)", streakNow, bonus), size: 12, color: DialogOverlay.gold)
        line.position = CGPoint(x: 0, y: y - 6)
        content.addChild(line)
        if let flame = UIIcon.sprite("flame", size: 16) {
            flame.position = CGPoint(x: -line.frame.width / 2 - 14, y: y - 6)
            content.addChild(flame)
        }
    }
}
