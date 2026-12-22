import SpriteKit

/// Главное меню: фон и элементы — из раскладки скина (`MenuLayout`, `main_menu/layout.json`). У зомби-игры это
/// вид 2.0.1: индустриальная стена и пульт с четырьмя кнопками — QUICK PLAY, ARMORY, NEW GAME, SETTINGS, под ними
/// строка рекордов, сетка «рекорды / испытание дня / задания / коллекция».
final class MenuScene: SKScene {

    private var backgroundRect: CGRect = .zero
    private var classOverlay: SKNode?

    override func didMove(to view: SKView) {
        Telemetry.screen("menu")
        backgroundColor = .black
        MusicManager.shared.play(.menu)
        removeAllChildren()

        // Фон заполняет экран целиком (aspect fill), лишнее обрезается по краям
        let iPad = ScreenLayout.isPortrait(size)
        let layout = MenuLayout.current.screen(pad: iPad)
        // Фон и нарисованные кнопки — пиксельные, рисуются без сглаживания
        let texture = AssetStore.texture(.mainMenu, layout.background)
        texture.filteringMode = .nearest
        let scale = max(size.width / texture.size().width, size.height / texture.size().height)
        let bgSize = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        backgroundRect = CGRect(x: (size.width - bgSize.width) / 2, y: (size.height - bgSize.height) / 2,
                                width: bgSize.width, height: bgSize.height)
        let background = SKSpriteNode(texture: texture, size: bgSize)
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        background.zPosition = -10
        addChild(background)
        MenuPanelLife.add(to: self, backgroundRect: backgroundRect, iPad: iPad)
        MenuAmbience.add(to: self, size: size)

        for element in layout.elements where element.isShown && element.action.isAvailable {
            #if DEBUG
            // В кадрах для App Store (`-demoShots`) меню — как в выпуске: без полигона
            if element.action == .sandbox && GameScene.shotsMode { continue }
            #endif
            let position = element.position(background: backgroundRect, scene: size)
            switch element.kind {
            case .art: addArt(element, at: position)
            case .button: addPlate(element, at: position)
            case .label: addBest(element, at: position)
            }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoDaily") { showDaily() }
        if ProcessInfo.processInfo.arguments.contains("-demoWeekly") { showWeekly() }
        if ProcessInfo.processInfo.arguments.contains("-demoSandboxMenu") { showSandbox() }
        #endif
        if LegacyNotice.pending { showLegacyNotice() } else { runPlatform() }
    }

    // MARK: Службы платформы (`Sources/Platform`): облако, напоминание, достижения

    /// Прогресс восстановлен — сказать после того, как меню собралось заново
    private static var restored = false

    private func runPlatform() {
        GameCenter.shared?.sync()
        if Self.restored {
            Self.restored = false
            showMessage(L("PROGRESS RESTORED"), [L("Your progress from iCloud is on this device.")])
        }
        CloudSave.shared?.onExternalChange = { [weak self] in self?.whenOnScreen { $0.checkCloud() } }
        checkCloud()
        if classOverlay == nil, DailyReminder.shouldAsk { showReminder() }
        DailyReminder.refresh()
        // Незаконченный забег — один раз за запуск; дальше напомнит «Играть»
        if classOverlay == nil, !Self.resumeOffered, let save = RunSaveStore.current() {
            Self.resumeOffered = true
            showResume(save, newRun: nil)
        }
    }

    /// Окно незаконченного забега в этом запуске уже показано (или игрок сам отложил забег — он помнит)
    static var resumeOffered = false

    /// `newRun` — игрок шёл начать новый забег; nil — предложение при запуске
    private func showResume(_ save: RunSave, newRun: (() -> Void)?) {
        let window = ResumeOverlay(sceneSize: size, save: save, choosing: newRun != nil)
        window.position = CGPoint(x: size.width / 2, y: size.height / 2)
        window.zPosition = 100
        window.onClose = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        window.onNewRun = newRun
        window.onContinue = { [weak self] in
            guard let view = self?.view, let scene = GameScene.resuming(size: view.bounds.size) else { return }
            view.presentScene(scene, transition: .fade(withDuration: 0.5))
        }
        addChild(window)
        classOverlay = window
    }

    /// Меню появляется и уходит с переходом, и всё это время `view.scene` — другая сцена. Появится — сделаем после
    /// перехода; уходит — действия сцены стоят, и работа не выполнится: сохранение под начавшимся забегом не меняем
    private func whenOnScreen(_ work: @escaping (MenuScene) -> Void) {
        if view?.scene === self { return work(self) }
        run(.sequence([.wait(forDuration: 0.1), .run { [weak self] in self?.whenOnScreen(work) }]))
    }

    private func checkCloud() {
        // Окно открыто — сверка в следующий показ меню
        guard let cloud = CloudSave.shared, classOverlay == nil else { return }
        switch cloud.sync(canReplace: true) {
        case .adopted(let restored):
            if restored { Telemetry.cloudRestored(wave: ProgressionStore.data.maxWaveReached) }
            reload(restored: restored)
        case .conflict: showCloudConflict(cloud)
        case .nothing, .uploaded, .unsupported: break
        }
    }

    /// Меню заново: строка рекорда, монеты, плашки — от нового сохранения
    private func reload(restored: Bool) {
        Self.restored = restored
        DispatchQueue.main.async { [weak self] in
            self?.whenOnScreen { menu in
                let fresh = MenuScene(size: menu.size)
                fresh.scaleMode = menu.scaleMode
                menu.view?.presentScene(fresh)
            }
        }
    }

    private func showCloudConflict(_ cloud: CloudSave) {
        guard let other = cloud.conflict, let mine = cloud.currentSave else { return }
        let window = CloudConflictOverlay(sceneSize: size, device: mine, cloud: other)
        window.position = CGPoint(x: size.width / 2, y: size.height / 2)
        window.zPosition = 100
        window.onChoice = { [weak self, weak cloud] choice in
            guard let self, let cloud, self.classOverlay != nil else { return }
            self.classOverlay?.removeFromParent()
            self.classOverlay = nil
            if !cloud.resolve(choice) { self.checkCloud() } else if choice == .cloud { self.reload(restored: false) }
        }
        addChild(window)
        classOverlay = window
    }

    private func showReminder() {
        let window = ReminderOverlay(sceneSize: size)
        window.position = CGPoint(x: size.width / 2, y: size.height / 2)
        window.zPosition = 100
        window.onAnswer = { [weak self] yes in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
            DailyReminder.answer(yes)
        }
        addChild(window)
        classOverlay = window
    }

    /// Нарисованная кнопка (`<имя>_blank`, без букв) и подпись кодом на всех языках: в пиксельной копии
    /// нарисованные буквы не читаются
    private func addArt(_ element: MenuLayout.Element, at position: CGPoint) {
        let texture = AssetStore.texture(.mainMenu, element.image ?? element.id + "_blank")
        texture.filteringMode = .nearest
        let height = element.height * backgroundRect.height
        let button = GameButton(texture: texture, height: height)
        button.position = position
        button.role = element.action == .quickPlay ? .main : .normal
        button.onTap = { [weak self] in self?.handle(element.action) }
        addChild(button)
        guard let caption = element.caption else { return }
        let width = height * texture.size().width / texture.size().height
        let label = SKLabelNode(fontNamed: Skin.font(bold: caption.bold))
        label.text = L(caption.text)
        label.fontSize = caption.size * height
        label.fontColor = caption.color
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: (caption.center.x - 0.5) * width, y: (0.5 - caption.center.y) * height)
        label.zPosition = 1
        label.fit(width: caption.width * width, minScale: 0.5)
        button.addChild(label)
    }

    /// Плашка с заголовком (в 2.0.1 таких не было): рекорды, испытание дня, задания недели, коллекция, полигон.
    /// Испытание и задания золотые, пока есть что забрать
    private func addPlate(_ element: MenuLayout.Element, at position: CGPoint) {
        let highlight: Bool
        switch element.action {
        case .daily:
            highlight = DailyChallenge.today.isUnclaimed(lastClaimed: ProgressionStore.data.dailyClaimed)
        case .tasks:
            let week = WeeklyTasks.weekKey(Date())
            let weekly = WeeklyTasks.normalized(ProgressionStore.data.weekly, week: week)
            highlight = WeeklyTasks.tasks(week: week).contains {
                (weekly.progress[$0.id] ?? 0) >= $0.goal && !weekly.claimed.contains($0.id)
            }
        // Забег недели — пока в нём не сыграл
        case .weekly:
            highlight = GameRules.current.weeklyRun.map {
                WeeklyRun.isUnlocked(ProgressionStore.data, rules: $0) && WeeklyRunState.current(ProgressionStore.data).best == nil
            } ?? false
        case .sandbox: highlight = true
        // Сундук за видео: готов — подсвечен, иначе приглушён и с обратным отсчётом (`refreshChest`)
        case .freeChest: highlight = Ads.chestReady()
        default: highlight = false
        }
        var title = element.title.map { L($0) } ?? ""
        if element.action == .freeChest, !highlight { title += " " + Self.chestCountdown() }
        let button = GameButton(title: title, size: element.size,
                                tint: highlight ? DialogOverlay.gold : nil, fontSize: element.fontSize, icon: element.icon)
        // Рамка button_bg светлая, под игровой HUD; на тёмном нарисованном пульте меню её притемняем
        button.setTint(highlight ? SKColor(red: 0.55, green: 0.45, blue: 0.2, alpha: 1)
                                 : SKColor(red: 0.2, green: 0.2, blue: 0.24, alpha: 1), strength: 0.75)
        button.position = position
        button.zPosition = 5
        button.onTap = { [weak self] in self?.handle(element.action) }
        addChild(button)
        if element.action == .freeChest {
            button.alpha = highlight ? 1 : 0.55
            chestPlate = (button, element, position)
            // Отсчёт идёт и на открытом меню: раз в 20 с перерисовываем кнопку
            if action(forKey: "chestCountdown") == nil {
                run(.repeatForever(.sequence([.wait(forDuration: 20), .run { [weak self] in self?.refreshChest() }])),
                    withKey: "chestCountdown")
            }
        }
    }

    /// Кнопка сундука за видео: элемент и место — чтобы перерисовать после награды и по таймеру
    private var chestPlate: (button: GameButton, element: MenuLayout.Element, position: CGPoint)?

    private func refreshChest() {
        guard let plate = chestPlate else { return }
        plate.button.removeFromParent()
        addPlate(plate.element, at: plate.position)
    }

    /// «3:59» — часы и минуты до следующего сундука
    static func chestCountdown(now: Date = Date()) -> String {
        let left = max(0, Int((Ads.chestReadyAt ?? now).timeIntervalSince(now)))
        let minutes = (left + 59) / 60
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// Строка «Best: …»: кегль — доля высоты фона
    private func addBest(_ element: MenuLayout.Element, at position: CGPoint) {
        let best = SKLabelNode(fontNamed: Skin.font)
        best.fontSize = element.height * backgroundRect.height
        best.fontColor = element.color ?? Skin.color("menu.best", Skin.ink(0.62, alpha: 1))
        best.verticalAlignmentMode = .center
        let progress = ProgressionStore.data
        best.text = L("Best: Wave %d | %d coins | %d kills", progress.maxWaveReached, progress.coins, progress.totalKills)
        best.position = position
        // Тень — у пакета со своим цветом строки (светлый фон, доски): там она иначе тонет; меню первой игры как было
        if Skin.current.palette.named["menu.best"] != nil { TextPlate.addShadow(to: best) }
        addChild(best)
    }

    /// Старому игроку (`LegacyNotice`): баланс изменился — сбросить прогресс или продолжить
    private func showLegacyNotice() {
        guard classOverlay == nil else { return }
        let notice = LegacyNoticeOverlay(sceneSize: size)
        notice.position = CGPoint(x: size.width / 2, y: size.height / 2)
        notice.zPosition = 100
        notice.onChoice = { [weak self] reset in
            LegacyNotice.resolve(reset: reset)
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
            // После сброса меню собирается заново: строка рекорда и монеты — уже от чистого сохранения
            if reset, let self, let view = self.view {
                let fresh = MenuScene(size: self.size)
                fresh.scaleMode = self.scaleMode
                view.presentScene(fresh)
            }
        }
        addChild(notice)
        classOverlay = notice
    }

    #if DEBUG
    /// Настройка полигона: карта, волна, враги, что после волны — и START
    private func showSandbox() {
        guard classOverlay == nil else { return }
        let panel = DevPanelOverlay(sceneSize: size, tab: .sandbox, tabs: [.sandbox]) { [weak self] _ in
            GameScene.sandboxSections(scene: nil) { [weak self] in self?.startSandbox() }
        }
        panel.position = CGPoint(x: size.width / 2, y: size.height / 2)
        panel.zPosition = 100
        panel.onClose = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        addChild(panel)
        classOverlay = panel
    }

    private func startSandbox() {
        guard let view else { return }
        Sandbox.enter()
        let scene = GameScene(size: view.bounds.size, startWave: Sandbox.wave)
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.5))
    }
    #endif

    private func showDaily() {
        guard classOverlay == nil else { return }
        let challenge = DailyChallenge.today
        let data = ProgressionStore.data
        let claimed = !challenge.isUnclaimed(lastClaimed: data.dailyClaimed)
        // Серия, с которой будет получена награда сегодня
        let streak = claimed ? data.dailyStreak : DailyStreak.next(streak: data.dailyStreak, lastDay: data.dailyClaimed, today: challenge.day)
        let overlay = DailyOverlay(sceneSize: size, challenge: challenge, claimed: claimed, streak: streak)
        overlay.position = CGPoint(x: size.width / 2, y: size.height / 2)
        overlay.zPosition = 100
        overlay.onClose = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        overlay.onStart = { [weak self] in
            guard let self, let view = self.view else { return }
            let scene = GameScene(size: view.bounds.size, startWave: challenge.startWave, daily: challenge)
            scene.scaleMode = .resizeFill
            view.presentScene(scene, transition: .fade(withDuration: 0.5))
        }
        addChild(overlay)
        classOverlay = overlay
    }

    private func showWeekly() {
        guard classOverlay == nil, let weekly = WeeklyRun.current else { return }
        let data = ProgressionStore.data
        let overlay = WeeklyOverlay(sceneSize: size, weekly: weekly, state: .current(data, week: weekly.week),
                                    unlocked: WeeklyRun.isUnlocked(data, rules: weekly.rules), daysLeft: WeeklyRun.daysLeft(),
                                    hasBoard: PlatformConfig.current.gameCenter?.leaderboards.weekly != nil)
        overlay.position = CGPoint(x: size.width / 2, y: size.height / 2)
        overlay.zPosition = 100
        let close: () -> Void = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        overlay.onClose = close
        overlay.onStart = { [weak self] in
            guard let self, let view = self.view else { return }
            // Окно могли открыть в воскресенье, а нажать уже в новой неделе
            let scene = GameScene(size: view.bounds.size, weekly: WeeklyRun.current ?? weekly)
            scene.scaleMode = .resizeFill
            view.presentScene(scene, transition: .fade(withDuration: 0.5))
        }
        overlay.onLeaderboards = { [weak self] in
            guard let self else { return }
            Telemetry.leaderboardsOpened()
            guard !GameCenter.openLeaderboards(from: self.view?.window?.rootViewController) else { return }
            close()
            self.showMessage("Game Center", GameCenter.signInHint)
        }
        addChild(overlay)
        classOverlay = overlay
    }

    private func handle(_ action: MenuLayout.Action) {
        guard classOverlay == nil else { return }
        switch action {
        case .quickPlay:
            // QUICK PLAY — сразу с самой дальней достигнутой волны
            let start: () -> Void = { [weak self] in self?.startRun(wave: ProgressionStore.data.maxWaveReached) }
            if let save = RunSaveStore.current() { showResume(save, newRun: start) } else { start() }
        case .newGame:
            confirmNewGame()
        case .armory:
            present(ArmoryScene(size: size))
        case .settings:
            present(SettingsScene(size: size))
        case .records:
            present(RecordsScene(size: size))
        case .daily:
            showDaily()
        case .weekly:
            showWeekly()
        case .tasks:
            present(TasksScene(size: size))
        case .collection:
            present(CollectionScene(size: size))
        case .sandbox:
            #if DEBUG
            showSandbox()
            #endif
        case .best:
            break
        case .freeChest:
            openChest()
        case .shop:
            showShop()
        }
    }

    // MARK: Реклама: сундук за видео и «Без рекламы»

    private func showMessage(_ title: String, _ lines: [String]) {
        let message = MessageOverlay(sceneSize: size, title: title, lines: lines)
        message.position = CGPoint(x: size.width / 2, y: size.height / 2)
        message.zPosition = 100
        message.onClose = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        addChild(message)
        classOverlay = message
    }

    /// Сундук: видео → монеты и вещь в рюкзак (если есть место); следующий — через `ads.chest.cooldownHours`
    private func openChest() {
        let now = Date()
        guard Ads.chestReady(now: now) else {
            showMessage(L("FREE CHEST"), [L("Next chest in %@", Self.chestCountdown(now: now))])
            return
        }
        guard Ads.isLoaded(.chest) else {
            showMessage(L("FREE CHEST"), [L("The video is still loading."), L("Try again in a minute.")])
            return
        }
        Ads.offered(.chest)
        Ads.showRewarded(.chest, from: self, reward: { [weak self] in
            let coins = Ads.chestCoins(bestWave: ProgressionStore.data.maxWaveReached)
            ProgressionStore.data.coins += coins
            var lines = [L("+%d coins", coins)]
            if Ads.policy.config.chest.item, InventoryStore.data.backpack.count < InventoryStore.maxBackpackSize {
                let item = ItemGenerator.random()
                _ = InventoryStore.add(item)
                lines.append(L(item.name))
            }
            ProgressionStore.saveNow()
            DispatchQueue.main.async {
                self?.refreshChest()
                self?.showMessage(L("FREE CHEST"), lines)
            }
        })
    }

    private func showShop() {
        let shop = AdsShopOverlay(sceneSize: size, price: Store.shared.displayPrice, owned: Ads.policy.adsRemoved,
                                  privacy: Ads.privacyOptionsRequired)
        shop.position = CGPoint(x: size.width / 2, y: size.height / 2)
        shop.zPosition = 100
        let close: () -> Void = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        shop.onClose = close
        shop.onBuy = { [weak self] in
            Task { @MainActor in
                let outcome = await Store.shared.purchase()
                close()
                switch outcome {
                case .purchased: self?.showMessage(L("NO ADS"), [L("Ads between runs are off. Thank you!")])
                case .pending: self?.showMessage(L("NO ADS"), [L("The purchase is waiting for approval.")])
                case .failed, .unavailable: self?.showMessage(L("NO ADS"), [L("The purchase did not go through.")])
                case .cancelled: break
                }
            }
        }
        shop.onRestore = { [weak self] in
            Task { @MainActor in
                let owned = await Store.shared.restore()
                close()
                self?.showMessage(L("RESTORE PURCHASES"), [owned ? L("Ads between runs are off. Thank you!") : L("No purchases to restore.")])
            }
        }
        shop.onPrivacy = { [weak self] in
            guard let self else { return }
            Ads.presentPrivacyOptions(from: self)
        }
        addChild(shop)
        classOverlay = shop
    }

    /// NEW GAME: «All progress will be reset» → чистое сохранение, волна 1
    private func confirmNewGame() {
        let confirm = ConfirmOverlay(sceneSize: size, title: L("NEW GAME"),
                                     message: L("All progress will be reset"), confirmTitle: L("RESET"))
        confirm.position = CGPoint(x: size.width / 2, y: size.height / 2)
        confirm.zPosition = 100
        confirm.onCancel = { [weak self] in
            self?.classOverlay?.removeFromParent()
            self?.classOverlay = nil
        }
        confirm.onConfirm = { [weak self] in
            CloudSave.shared?.willStartOver()
            ProgressionStore.resetAll()
            InventoryStore.reset()
            RunHistory.reset()
            self?.startRun(wave: 1)
        }
        addChild(confirm)
        classOverlay = confirm
    }

    private func present(_ scene: SKScene) {
        guard let view else { return }
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.3))
    }

    private func startRun(wave: Int) {
        guard let view else { return }
        let scene = GameScene(size: view.bounds.size, startWave: wave)
        scene.scaleMode = .resizeFill
        view.presentScene(scene, transition: .fade(withDuration: 0.5))
    }
}
