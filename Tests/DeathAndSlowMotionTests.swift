import SpriteKit
import XCTest
@testable import HordeEngine

/// «Что меня убило» (`DamageLog`) и замедление в ключевые моменты (`SlowMotion`)
class DeathAndSlowMotionTests: XCTestCase {
    private var language: Language?

    override func setUp() { super.setUp(); language = Localization.choice }
    override func tearDown() { Localization.choice = language; super.tearDown() }

    // MARK: Журнал урона

    func testReportNamesKillerAndWorstOffenders() throws {
        Localization.choice = .en
        let ids = EnemyType.allCases.prefix(3).map(\.rawValue)
        var log = DamageLog()
        XCTAssertNil(log.report)
        log.add(500, kind: .melee, origin: .enemy(ids[2]), at: 0)
        log.add(30, kind: .projectile, origin: .enemy(ids[0]), at: 12)
        log.add(25, kind: .projectile, origin: .enemy(ids[0]), at: 13)
        log.add(10, kind: .melee, origin: .enemy(ids[1]), at: 14)
        let report = try XCTUnwrap(log.report)
        XCTAssertEqual(report.killer, .enemy(ids[1]))
        XCTAssertEqual(report.amount, 10)
        XCTAssertEqual(report.top.map(\.origin), [.enemy(ids[0]), .enemy(ids[1])], "удар старше 10 секунд забыт")
        XCTAssertEqual(report.top.map(\.amount), [55, 10])
        XCTAssertEqual(report.kind, .projectile, "совет — против того, что ранило сильнее")
        XCTAssertNotNil(report.topLine)
        log.reset()
        XCTAssertNil(log.report)
    }

    /// Один удар одного врага: второй строки нет — она повторяла бы первую
    func testSingleHitHasNoSecondLine() throws {
        var log = DamageLog()
        log.add(40, kind: .overTime, origin: .status(.poison), at: 1)
        let report = try XCTUnwrap(log.report)
        XCTAssertNil(report.topLine)
        XCTAssertTrue(try XCTUnwrap(report.killerLine).contains(StatusKind.poison.title))
    }

    func testPlayerRemembersAttacker() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.stats.dodgeChance = 0
        player.stats.armor = 0
        player.takeDamage(7, source: .explosion, by: .enemy("x"))
        player.takeDoTDamage(2, by: .status(.burn))
        XCTAssertEqual(player.damageLog.hits.map(\.amount), [7, 2])
        XCTAssertEqual(player.damageLog.hits.map(\.kind), [.explosion, .overTime])
        XCTAssertEqual(player.damageLog.hits.map(\.origin), [.enemy("x"), .status(.burn)])
        player.takeDamage(1_000_000, by: .boss("b"))
        XCTAssertLessThanOrEqual(player.damageLog.hits.last?.amount ?? .max, player.maxHP, "в журнале — сколько здоровья отнято, а не сила удара")
        player.revive(health: 0.5, shield: 1)
        XCTAssertTrue(player.damageLog.hits.isEmpty)
    }

    /// Яд от облака приписан яду, шипы врага — врагу: живая атака доходит до журнала с именем
    func testContactAttackIsAttributed() {
        let player = PlayerEntity(playerClass: nil, weapon: .starting)
        player.stats.dodgeChance = 0
        let enemy = EnemyEntity(type: EnemyType.allCases[0], wave: 1, target: player)
        enemy.position = player.position
        let melee = enemy.component(ofType: MeleeAttackComponent.self)
        for _ in 0..<200 { melee?.update(deltaTime: 0.05) }
        XCTAssertEqual(player.damageLog.hits.first?.origin, .enemy(enemy.type.rawValue))
    }

    /// Причина наверху, совет — под кнопками у нижнего края, над домашней полоской: ничего не задевают и читаются на всех языках
    func testGameOverFitsCause() throws {
        let enemies = EnemyType.allCases.sorted { $0.def.name.count > $1.def.name.count }.prefix(3).map { DamageOrigin.enemy($0.rawValue) }
        for language in Language.allCases {
            Localization.choice = language
            for (size, inset) in [(CGSize(width: 667, height: 375), 0), (CGSize(width: 844, height: 390), 21), (CGSize(width: 956, height: 440), 21),
                                  (CGSize(width: 744, height: 1133), 20), (CGSize(width: 834, height: 1210), 20)] as [(CGSize, CGFloat)] {
                for (kind, ads) in [(DamageLog.Kind.melee, true), (.projectile, false), (.explosion, true), (.overTime, true)] {
                    let report = DeathReport(killer: enemies[0], amount: 1234, top: enemies.map { ($0, 4321) }, kind: kind)
                    let dead = GameOverOverlay(sceneSize: size, wave: 120, coins: 99_999, kills: 9_999, death: report, bottomInset: inset)
                    dead.setAdOffers(revive: ads, doubleCoins: ads)
                    dead.addShareButton { _ in }
                    let nodes = dead.children.dropFirst().filter { !$0.isHidden }
                    XCTAssertEqual(nodes.filter { $0.name == "deathCause" }.count, 2)
                    let tip = nodes.filter { $0.name == "deathTip" }.map { $0.calculateAccumulatedFrame() }
                    XCTAssertTrue((1...2).contains(tip.count), "\(language) \(size): строк \(tip.count)")
                    let lowest = nodes.compactMap { $0 as? GameButton }.map { $0.calculateAccumulatedFrame().minY }.min() ?? 0
                    XCTAssertLessThan(tip.map(\.maxY).max() ?? .infinity, lowest, "\(language) \(size): совет под кнопками")
                    XCTAssertGreaterThan(tip.map(\.minY).min() ?? -.infinity, -dead.sceneSize.height / 2 + inset / dead.yScale, "\(language) \(size): за краем")
                    for (i, a) in nodes.enumerated() {
                        for b in nodes.dropFirst(i + 1) {
                            let x = a.calculateAccumulatedFrame().insetBy(dx: 0.5, dy: 0.5), y = b.calculateAccumulatedFrame().insetBy(dx: 0.5, dy: 0.5)
                            XCTAssertFalse(x.intersects(y), "\(language) \(size): \(a) и \(b)")
                        }
                        if let label = a as? SKLabelNode {
                            XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 9, "\(language) \(size) «\(label.text ?? "")»")
                        }
                    }
                }
            }
        }
    }

    // MARK: Второй шанс

    /// Ролик, который идёт, пока тест его не закончит: награду сервис даёт раньше, чем игрок закрыл рекламу
    private final class LongAd: AdProvider {
        var reward: () -> Void = {}, close: () -> Void = {}
        func start(units: [AdPlacement: String], from viewController: UIViewController?, ready: @escaping (Bool) -> Void) { ready(true) }
        func isLoaded(_ placement: AdPlacement) -> Bool { true }
        func show(_ placement: AdPlacement, from viewController: UIViewController,
                  onReward: @escaping () -> Void, onClose: @escaping () -> Void) -> Bool {
            (reward, close) = (onReward, onClose)
            return true
        }
        var privacyOptionsRequired: Bool { false }
        func presentPrivacyOptions(from viewController: UIViewController) {}
    }

    /// Телефон отложили на время ролика: бой не начинается ни под рекламой, ни после неё — только с нажатия игрока,
    /// и неуязвимость отсчитывается с него же. Награда может прийти и до закрытия ролика, и после
    func testSecondChanceWaitsForThePlayer() throws {
        let saved = (Ads.provider, Ads.policy, Ads.ready), progress = ProgressionStore.data
        defer { Ads.replace(provider: saved.0, policy: saved.1, ready: saved.2); ProgressionStore.data = progress }
        ProgressionStore.data.tutorialComplete = true
        var config = AdConfig()
        config.enabled = true
        config.units = AdConfig.Units(revive: "r", doubleCoins: "d", chest: "c", interstitial: "i")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 844, height: 390)), view = SKView(frame: window.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        window.makeKeyAndVisible()
        for rewardFirst in [true, false] {
            let ad = LongAd()
            Ads.replace(provider: ad, policy: AdPolicy(config: config))
            let scene = GameScene(size: view.bounds.size, startWave: 1)
            view.presentScene(scene)
            if scene.player == nil { scene.didMove(to: view) }
            view.isPaused = true
            scene.waves.debugHold = true
            scene.godMode = false
            scene.player.stats.dodgeChance = 0
            // Время сцены — вручную
            var clock: TimeInterval = 100
            func play(_ seconds: TimeInterval) {
                for _ in 0..<Int(seconds * 30) { clock += 1.0 / 30; scene.update(clock) }
            }
            play(0.1)
            scene.gameOver()
            let dead = try XCTUnwrap(scene.overlay as? GameOverOverlay)
            XCTAssertNotNil(dead.reviveButton)
            // Здоровье — почти ноль: столько, сколько вернёт второй шанс, видно сразу
            scene.player.payHealth(scene.player.hp - 1)
            dead.onRevive?()
            play(20)
            XCTAssertTrue(scene.overlay is GameOverOverlay, "ролик ещё идёт")
            if rewardFirst { ad.reward(); play(20); ad.close() } else { ad.close(); ad.reward() }
            let elapsed = scene.elapsed, ready = try XCTUnwrap(scene.overlay as? SecondChanceOverlay)
            play(20)
            XCTAssertEqual(scene.state, .overlay, "телефон ещё лежит")
            XCTAssertTrue(scene.hud.isUnderTitle, "строки и значки под плашкой волны не спорят с заголовком")
            XCTAssertTrue(scene.worldNode.isPaused)
            XCTAssertEqual(scene.elapsed, elapsed)
            XCTAssertTrue(scene.run.revived)
            XCTAssertEqual(scene.player.hp, max(1, Int((Double(scene.player.maxHP) * config.reviveHealth).rounded())))
            XCTAssertEqual(scene.player.invulnerableRemaining, config.reviveShield, "неуязвимость ещё не тратится")

            try XCTUnwrap(ready.children.compactMap { $0 as? GameButton }.first).onTap?()
            XCTAssertNil(scene.overlay)
            XCTAssertEqual(scene.state, .playing)
            XCTAssertFalse(scene.worldNode.isPaused)
            play(1)
            XCTAssertEqual(scene.player.invulnerableRemaining, config.reviveShield - 1, accuracy: 0.1)
            // Второе нажатие той же кнопки ничего не ломает
            ready.onContinue?()
            XCTAssertEqual(scene.state, .playing)
        }
        view.presentScene(nil)
    }

    func testSecondChanceFits() {
        for language in Language.allCases {
            Localization.choice = language
            for size in [CGSize(width: 667, height: 375), CGSize(width: 844, height: 390), CGSize(width: 390, height: 844), CGSize(width: 956, height: 440),
                         CGSize(width: 744, height: 1133), CGSize(width: 1210, height: 834)] {
                let ready = SecondChanceOverlay(sceneSize: size, shield: 3), place = "\(language) \(size)"
                let nodes = ready.children.dropFirst()
                XCTAssertEqual(nodes.count, 4, place)
                let half = CGSize(width: ready.sceneSize.width / 2, height: ready.sceneSize.height / 2)
                for (i, a) in nodes.enumerated() {
                    let frame = a.calculateAccumulatedFrame()
                    XCTAssertTrue(CGRect(x: -half.width, y: -half.height, width: half.width * 2, height: half.height * 2).contains(frame), place)
                    XCTAssertFalse(frame.intersects(CGRect(x: -40, y: -45, width: 80, height: 90)), "\(place): герой под \(a)")
                    for b in nodes.dropFirst(i + 1) { XCTAssertFalse(frame.intersects(b.calculateAccumulatedFrame()), "\(place): \(a) и \(b)") }
                    if let label = a as? SKLabelNode {
                        XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale * ScreenLayout.dialogScale(size), 9, "\(place) «\(label.text ?? "")»")
                    }
                }
            }
        }
        XCTAssertEqual(SecondChanceOverlay(sceneSize: CGSize(width: 844, height: 390), shield: 0).children.count, 4, "без неуязвимости — и не обещаем")
    }

    // MARK: Замедление

    func testSlowMotionHoldsThenReleases() {
        var slow = SlowMotion()
        XCTAssertEqual(slow.advance(0.1), 1)
        slow.start(scale: 0.3, seconds: 0.4)
        XCTAssertEqual(slow.advance(0.2), 0.3)
        XCTAssertEqual(slow.advance(0.2), 0.3)
        let release = [slow.advance(0.1), slow.advance(0.1), slow.advance(0.1)]
        XCTAssertEqual(release, release.sorted(), "возвращается плавно")
        XCTAssertEqual(slow.advance(0.1), 1)
        XCTAssertFalse(slow.isActive)
    }

    func testStrongerSlowdownWins() {
        var slow = SlowMotion()
        slow.start(scale: 0.25, seconds: 1)
        slow.start(scale: 0.5, seconds: 5)
        XCTAssertEqual(slow.advance(0.1), 0.25)
        slow.start(scale: 0.2, seconds: 0.1)
        XCTAssertEqual(slow.advance(0.1), 0.2)
    }

    /// В сцене: здоровье у края — один раз, повтор — только после восстановления и паузы; настройка выключает
    func testNearDeathInScene() throws {
        guard let rule = GameRules.current.slowMotion?.nearDeath else { throw XCTSkip("пакет без slowMotion") }
        let saved = MetaStore.slowMotion
        defer { MetaStore.slowMotion = saved }
        ProgressionStore.data.tutorialComplete = true
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let scene = GameScene(size: view.bounds.size, startWave: 1)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        scene.waves.debugHold = true
        MetaStore.slowMotion = false
        scene.player.payHealth(scene.player.maxHP - 1)
        scene.slowNearDeath()
        XCTAssertFalse(scene.slowMotion.isActive, "выключено в настройках")
        MetaStore.slowMotion = true
        scene.lastNearDeath = -.greatestFiniteMagnitude
        scene.slowNearDeath()
        XCTAssertFalse(scene.slowMotion.isActive, "здоровье не поднималось — второй раз не замедляем")
        scene.player.heal(scene.player.maxHP)
        scene.slowNearDeath()
        scene.player.payHealth(scene.player.maxHP - 1)
        scene.slowNearDeath()
        XCTAssertEqual(scene.slowMotion.isActive, !UIAccessibility.isReduceMotionEnabled)
        XCTAssertLessThan(rule.scale, 1)
        view.presentScene(nil)
    }
}
