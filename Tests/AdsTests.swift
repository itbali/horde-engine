import XCTest
import SpriteKit
@testable import HordeEngine

/// Реклама: правила свода монетизации (`AdPolicy`) и выдача награды за видео (`Ads` с сервисом «понарошку»)
final class AdsTests: XCTestCase {
    private func config() -> AdConfig {
        var c = AdConfig()
        c.enabled = true
        c.units = AdConfig.Units(revive: "r", doubleCoins: "d", chest: "c", interstitial: "i")
        c.removeAdsProduct = "remove_ads"
        return c
    }

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testBaseGameHasNoAds() {
        XCTAssertFalse(Skin.base.ads.enabled)
        XCTAssertFalse(AdPolicy(config: AdConfig()).canOfferRevive(revivedThisRun: false, daily: false))
        XCTAssertFalse(AdPolicy(config: AdConfig()).chestReady(now: t0))
    }

    func testSkinJsonAds() throws {
        let json = #"{"ads": {"enabled": true, "units": {"revive": "ca-app-pub-1/2"}, "interstitial": {"everyRuns": 2}, "removeAdsProduct": "x"}}"#
        let skin = try JSONDecoder().decode(SkinConfig.self, from: Data(json.utf8))
        XCTAssertEqual(skin.ads?.enabled, true)
        XCTAssertEqual(skin.ads?.units.revive, "ca-app-pub-1/2")
        XCTAssertEqual(skin.ads?.interstitial.everyRuns, 2)
        XCTAssertEqual(skin.ads?.interstitial.minSeconds, 150, "незаданное — по своду")
        XCTAssertEqual(skin.ads?.removeAdsProduct, "x")
    }

    /// Межстраничная: не в первую сессию, раз в N забегов, не чаще N секунд, не сразу после видео, не после покупки
    func testInterstitialRules() {
        var p = AdPolicy(config: config())
        p.sessionStarted()
        for _ in 0..<5 { p.runFinished() }
        XCTAssertFalse(p.canShowInterstitial(now: t0), "первая сессия — без межстраничной")
        p.sessionStarted()
        XCTAssertTrue(p.canShowInterstitial(now: t0))
        p.interstitialShown(now: t0)
        p.runFinished(); p.runFinished()
        XCTAssertFalse(p.canShowInterstitial(now: t0.addingTimeInterval(1000)), "раз в 3 забега")
        p.runFinished()
        XCTAssertFalse(p.canShowInterstitial(now: t0.addingTimeInterval(100)), "не чаще 150 с")
        XCTAssertTrue(p.canShowInterstitial(now: t0.addingTimeInterval(200)))
        p.config.interstitial.afterRewardedSeconds = 300
        p.rewardedShown(.doubleCoins, now: t0.addingTimeInterval(190))
        XCTAssertFalse(p.canShowInterstitial(now: t0.addingTimeInterval(400)), "не сразу после видео за награду")
        XCTAssertTrue(p.canShowInterstitial(now: t0.addingTimeInterval(500)))
        p.adsRemoved = true
        XCTAssertFalse(p.canShowInterstitial(now: t0.addingTimeInterval(10_000)), "куплено «Без рекламы»")
        XCTAssertTrue(p.canOfferRevive(revivedThisRun: false, daily: false), "видео за награду остаются и после покупки")
    }

    func testRewardedRules() {
        var p = AdPolicy(config: config())
        XCTAssertTrue(p.canOfferRevive(revivedThisRun: false, daily: false))
        XCTAssertFalse(p.canOfferRevive(revivedThisRun: true, daily: false), "раз за забег")
        XCTAssertFalse(p.canOfferRevive(revivedThisRun: false, daily: true), "не в задании дня")
        var inDaily = config(); inDaily.reviveInDaily = true
        XCTAssertTrue(AdPolicy(config: inDaily).canOfferRevive(revivedThisRun: false, daily: true), "пакет разрешил и в задании дня")
        XCTAssertFalse(AdPolicy(config: inDaily).canOfferRevive(revivedThisRun: true, daily: true), "но всё равно раз за забег")
        XCTAssertTrue(p.canOfferDoubleCoins(runCoins: 10, doubled: false))
        XCTAssertFalse(p.canOfferDoubleCoins(runCoins: 0, doubled: false))
        XCTAssertFalse(p.canOfferDoubleCoins(runCoins: 10, doubled: true))
        XCTAssertTrue(p.chestReady(now: t0))
        p.rewardedShown(.chest, now: t0)
        XCTAssertFalse(p.chestReady(now: t0.addingTimeInterval(3 * 3600)))
        XCTAssertTrue(p.chestReady(now: t0.addingTimeInterval(4 * 3600)))
        XCTAssertEqual(p.chestCoins(bestWave: 30), 200 + 10 * 30)
    }

    /// Награда — ровно один раз и только при досмотре; закрыл видео без досмотра — награды нет
    func testRewardOnlyOnceAndOnlyWhenWatched() {
        let saved = (Ads.provider, Ads.policy, Ads.ready)
        defer { Ads.replace(provider: saved.0, policy: saved.1, ready: saved.2) }
        let fake = FakeAdProvider()
        Ads.replace(provider: fake, policy: AdPolicy(config: config()))
        let scene = SKScene(size: CGSize(width: 800, height: 400))
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        let window = UIWindow(frame: view.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        window.makeKeyAndVisible()
        view.presentScene(scene)

        var rewards = 0, closes = 0
        XCTAssertTrue(Ads.showRewarded(.revive, from: scene, reward: { rewards += 1 }, closed: { closes += 1 }))
        XCTAssertEqual(rewards, 1)
        XCTAssertEqual(closes, 1)
        fake.rewards = false
        XCTAssertTrue(Ads.showRewarded(.doubleCoins, from: scene, reward: { rewards += 1 }, closed: { closes += 1 }))
        XCTAssertEqual(rewards, 1, "закрыл, не досмотрев, — без награды")
        XCTAssertEqual(closes, 2)
        fake.loaded = false
        XCTAssertFalse(Ads.isLoaded(.revive), "ролик не загружен — кнопки нет")
        XCTAssertFalse(Ads.showRewarded(.revive, from: scene, reward: { rewards += 1 }))
        XCTAssertFalse(Ads.showRewarded(.interstitial, from: scene, reward: { rewards += 1 }), "межстраничная — не за награду")
        XCTAssertEqual(fake.shown, [.revive, .doubleCoins])
    }

    /// Межстраничная после забега: переход в следующую сцену — всегда, с рекламой или без
    func testRunFinishedAlwaysContinues() {
        let saved = (Ads.provider, Ads.policy, Ads.ready)
        defer { Ads.replace(provider: saved.0, policy: saved.1, ready: saved.2) }
        let fake = FakeAdProvider()
        var policy = AdPolicy(config: config())
        policy.sessionStarted(); policy.sessionStarted()
        policy.state.runsSinceInterstitial = 5
        Ads.replace(provider: fake, policy: policy)
        let scene = SKScene(size: CGSize(width: 800, height: 400))
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
        let window = UIWindow(frame: view.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        window.makeKeyAndVisible()
        view.presentScene(scene)
        var continued = 0
        Ads.runFinished(from: scene) { continued += 1 }
        XCTAssertEqual(fake.shown, [.interstitial])
        Ads.runFinished(from: scene) { continued += 1 }
        XCTAssertEqual(fake.shown, [.interstitial], "второй забег подряд — без межстраничной")
        XCTAssertEqual(continued, 2)
    }

    /// Экран гибели с кнопками видео помещается на iPhone и iPad, кнопки не наезжают друг на друга
    func testGameOverAdButtonsFit() {
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 820, height: 1180)] {
            let overlay = GameOverOverlay(sceneSize: size, wave: 12, coins: 340, kills: 210)
            overlay.setAdOffers(revive: true, doubleCoins: true)
            let scene = SKScene(size: size)
            scene.addChild(overlay)
            overlay.position = CGPoint(x: size.width / 2, y: size.height / 2)
            // Ряды кнопок — по общим краям
            let rows = Dictionary(grouping: overlay.children.compactMap { $0 as? GameButton }) { Int($0.position.y) }
            for (_, row) in rows where row.count > 1 {
                XCTAssertEqual(row.map { $0.calculateAccumulatedFrame().minX }.min()!, -286, accuracy: 1)
                XCTAssertEqual(row.map { $0.calculateAccumulatedFrame().maxX }.max()!, 286, accuracy: 1)
            }
            for button in overlay.children.compactMap({ $0 as? GameButton }) {
                let frame = button.calculateAccumulatedFrame()
                let origin = overlay.convert(frame.origin, to: scene)
                let scaled = CGRect(origin: origin, size: CGSize(width: frame.width * overlay.xScale, height: frame.height * overlay.yScale))
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(scaled), "\(size): кнопка \(scaled) за краем")
            }
        }
    }
}
