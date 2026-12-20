import SpriteKit

/// Загрузка 2.0.1 (`LoadingScene`: tips, dotsTimer, loadingLabel, minimumTimeElapsed):
/// обложка игры, «Loading» с бегущими точками и случайный совет. Пока она на экране,
/// в фоне прогреваются текстуры меню и HUD, затем — переход в меню.
/// Обложка, фон, время показа и советы — из скина (`Skin.current.loading`, `skins/<id>/skin.json`).
final class LoadingScene: SKScene {

    /// Советы — из скина (`skin.json`, `loading.tips`, ключи перевода; у базы — `assets/skin.json`); у зомби-игры — 15 советов 2.0.1
    static var tips: [String] { Skin.current.loading.tips }

    private let loadingLabel = SKLabelNode(fontNamed: Skin.boldFont)
    private var dotsTimer: TimeInterval = 0
    private var dotCount = 0
    private var elapsed: TimeInterval = 0
    private var lastTime: TimeInterval = 0
    private var readyToTransition = false
    private var didTransition = false

    override func didMove(to view: SKView) {
        let style = Skin.current.loading
        backgroundColor = style.background
        let texture = AssetStore.texture(.root, style.cover)
        let cover = SKSpriteNode(texture: texture)
        let scale = max(size.width / texture.size().width, size.height / texture.size().height)
        cover.size = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        // Прижата к верху: на широком экране обрезается низ, а не заголовок обложки
        cover.position = CGPoint(x: size.width / 2, y: size.height - cover.size.height / 2)
        addChild(cover)

        let shade = SKSpriteNode(color: Skin.ink(0, alpha: 0.6), size: CGSize(width: size.width, height: 74))
        shade.position = CGPoint(x: size.width / 2, y: 37)
        shade.zPosition = 1
        addChild(shade)

        loadingLabel.fontSize = 16
        loadingLabel.fontColor = Skin.ink(1)
        loadingLabel.horizontalAlignmentMode = .left
        loadingLabel.text = L("Loading")
        loadingLabel.position = CGPoint(x: size.width / 2 - 42, y: 44)
        loadingLabel.zPosition = 2
        addChild(loadingLabel)

        let tip = SKLabelNode(fontNamed: Skin.font)
        tip.text = L("TIP: %@", L(Self.tips.randomElement() ?? ""))
        tip.fontSize = 12
        tip.fontColor = Skin.accent
        tip.position = CGPoint(x: size.width / 2, y: 18)
        tip.fit(width: size.width - 24)
        tip.zPosition = 2
        if style.showTips, !Self.tips.isEmpty { addChild(tip) }

        // Прогрев тяжёлых текстур, пока игрок читает совет
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = SFXManager.shared
            DispatchQueue.main.async {
                for name in ["background", "armory_bg", "weapon_card"] { _ = AssetStore.texture(.mainMenu, name) }
                for name in ["health_bar", "weapon_bar", "coins_bar", "wave_counter", "skill_bg", "button_bg"] {
                    _ = AssetStore.texture(.hud, name)
                }
                self?.readyToTransition = true
            }
        }
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 0 : currentTime - lastTime
        lastTime = currentTime
        elapsed += dt
        dotsTimer += dt
        if dotsTimer >= 0.4 {
            dotsTimer = 0
            dotCount = (dotCount + 1) % 4
            loadingLabel.text = L("Loading") + String(repeating: ".", count: dotCount)
        }
        // Минимальное время показа — чтобы совет успели прочитать
        guard readyToTransition, elapsed >= Skin.current.loading.minDuration, !didTransition, let view else { return }
        didTransition = true
        let menu = MenuScene(size: view.bounds.size)
        menu.scaleMode = .resizeFill
        view.presentScene(menu, transition: .fade(withDuration: 0.5))
    }
}
