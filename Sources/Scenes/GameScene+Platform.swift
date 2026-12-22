import SpriteKit

/// Службы платформы в забеге (`Sources/Platform`): оценка, «Поделиться», Game Center. Полигон и задания из
/// DEV-панели ничего не отправляют (`tracksTelemetry`)
extension GameScene {
    /// Просьба об оценке — через полторы секунды после окна победы и только если оно ещё открыто
    func askForReview(on victory: BossVictoryOverlay) {
        guard tracksTelemetry, ReviewPrompt.isDue() else { return }
        victory.run(.sequence([.wait(forDuration: ReviewPrompt.delay), .run { [weak self] in
            guard let window = self?.view?.window?.windowScene, ReviewPrompt.isDue() else { return }
            ReviewPrompt.ask(in: window)
        }]))
    }

    func addShare(to overlay: DialogOverlay) {
        guard let share = PlatformConfig.current.share else { return }
        overlay.addShareButton { [weak self, weak overlay] button in
            guard let self, let view = self.view, let overlay else { return }
            let center = self.convertPoint(toView: self.convert(button.position, from: overlay))
            let box = CGSize(width: 130 * overlay.xScale, height: 36 * overlay.yScale)
            ShareCard.present(self.shareInfo, share: share, from: view,
                              anchor: CGRect(x: center.x - box.width / 2, y: center.y - box.height / 2, width: box.width, height: box.height))
        }
    }

    /// Забег целиком: убийства — со всеми «Продолжить» после боссов
    var shareInfo: ShareCard.Info {
        var perks: [(icon: String, count: Int)] = []
        for perk in run.perks {
            if let i = perks.firstIndex(where: { $0.icon == perk.icon }) { perks[i].count += 1 } else { perks.append((perk.icon, 1)) }
        }
        return ShareCard.Info(game: ShareCard.gameName, wave: waves.wave, kills: run.kills + kills, className: playerClass?.title,
                              weapons: weaponLoadout.map { ($0.title, $0.iconName) }, perks: perks)
    }

    /// Забег кончился: результат — в таблицы, достижения. Урезанное для новичка задание дня в общую таблицу не идёт
    func sendResults(daily: DailyChallenge?, won: Bool, progress: Int, seconds: Int) {
        guard weekly == nil else { recordWeekly(); return }
        guard let center = GameCenter.shared else { return }
        guard let daily else {
            center.runFinished(wave: waves.wave, kills: run.kills)
            checkAchievements()
            return
        }
        guard daily.isRanked else { return }
        center.dailyFinished(day: daily.day, points: DailyScore.points(won: won, progress: progress, target: daily.goal.target,
                                                                       kills: run.kills, seconds: seconds))
    }

    func checkAchievements() {
        guard tracksTelemetry, isOwnRun else { return }
        GameCenter.shared?.evaluate(GameCenter.currentProgress())
    }
}

#if DEBUG
extension GameScene {
    /// Карточка «Поделиться» и системное окно — даже если игра его не включила
    func devShare() {
        guard let view else { return }
        ShareCard.present(shareInfo, share: PlatformConfig.current.share ?? .init(), from: view,
                          anchor: CGRect(x: view.bounds.midX - 1, y: view.bounds.midY - 1, width: 2, height: 2))
    }
}
#endif
