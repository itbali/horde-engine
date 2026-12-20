import SpriteKit

/// Настройки из главного меню (`SettingsScene`, returnTarget = menu): фон меню
/// под затемнением и та же панель, что в игре — слайдеры Music / SFX и Haptics.
final class SettingsScene: SKScene {
    override func didMove(to view: SKView) {
        Telemetry.screen("settings")
        backgroundColor = .black
        let texture = AssetStore.texture(.mainMenu, ScreenLayout.isPortrait(size) ? "background_ipad" : "background")
        let bg = SKSpriteNode(texture: texture)
        let scale = max(size.width / texture.size().width, size.height / texture.size().height)
        bg.size = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
        addChild(bg)

        let dim = SKSpriteNode(color: Skin.ink(0, alpha: 0.8), size: size)
        dim.position = bg.position
        dim.zPosition = 1
        addChild(dim)

        let panel = SettingsPanel(sceneSize: size, languagePicker: true)
        panel.position = bg.position
        panel.zPosition = 2
        panel.onBack = { [weak self] in
            guard let self, let view = self.view else { return }
            let menu = MenuScene(size: view.bounds.size)
            menu.scaleMode = .resizeFill
            view.presentScene(menu, transition: .fade(withDuration: 0.3))
        }
        // Новый язык: экран собирается заново, уже с переведёнными надписями
        panel.onLanguageChange = { [weak self] in
            guard let self, let view = self.view else { return }
            let scene = SettingsScene(size: view.bounds.size)
            scene.scaleMode = self.scaleMode
            view.presentScene(scene)
        }
        addChild(panel)
    }
}
