import SpriteKit

/// Основа страниц из главного меню (рекорды, задания, коллекция): фон меню под затемнением, окно в
/// координатах iPhone-полосы (на iPad — увеличено, как диалоги), заголовок с иконкой и кнопка BACK.
/// Наследник рисует содержимое в `build()` в `content`, верх полосы — `top`
class MenuPageScene: SKScene {
    let content = SKNode()
    private(set) var top: CGFloat = 0
    private(set) var virtualSize: CGSize = .zero
    var portrait: Bool { ScreenLayout.isPortrait(size) }

    var pageTitle: String { "" }
    var pageIcon: String? { nil }

    /// Показ экрана уже ушёл в аналитику (`rebuild()` зовёт didMove снова — это не новый показ)
    private var screenLogged = false

    override func didMove(to view: SKView) {
        if !screenLogged {
            screenLogged = true
            // Имя экрана — по классу: CollectionScene → collection
            Telemetry.screen(String(describing: type(of: self)).replacingOccurrences(of: "Scene", with: "").lowercased())
        }
        backgroundColor = .black
        removeAllChildren()
        content.removeAllChildren()
        let texture = AssetStore.texture(.mainMenu, portrait ? "background_ipad" : "background")
        let bg = SKSpriteNode(texture: texture)
        let scale = max(size.width / texture.size().width, size.height / texture.size().height)
        bg.size = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        bg.position = CGPoint(x: size.width / 2, y: size.height / 2)
        addChild(bg)
        let dim = SKSpriteNode(color: Skin.ink(0, alpha: 0.86), size: size)
        dim.position = bg.position
        dim.zPosition = 1
        addChild(dim)

        let dialogScale = ScreenLayout.dialogScale(size)
        content.setScale(dialogScale)
        content.position = bg.position
        content.zPosition = 2
        addChild(content)
        virtualSize = ScreenLayout.virtualSize(size, scale: dialogScale)
        // Портрет (iPad): страница на всю высоту, а не в полосе iPhone — иначе сетка коллекции и список
        // забегов наезжали на BACK
        top = portrait ? virtualSize.height / 2 - 40 : ScreenLayout.frameHeight(virtualSize) / 2

        let title = label(pageTitle, size: 30, bold: true)
        title.position = CGPoint(x: 0, y: top - 42)
        content.addChild(title)
        if let pageIcon, let icon = UIIcon.sprite(pageIcon, size: 30) {
            icon.position = CGPoint(x: -title.frame.width / 2 - 24, y: top - 42)
            content.addChild(icon)
        }

        let back = GameButton(title: L("BACK"), size: CGSize(width: 180, height: 42), fontSize: 14)
        back.position = CGPoint(x: 0, y: -top + 32)
        back.zPosition = 3
        back.role = .back
        back.onTap = { [weak self] in self?.goBack() }
        content.addChild(back)
        build()
    }

    func build() {}

    /// Перерисовать страницу (после «Забрать», престижа)
    func rebuild() {
        guard let view else { return }
        didMove(to: view)
    }

    func goBack() {
        guard let view else { return }
        let menu = MenuScene(size: view.bounds.size)
        menu.scaleMode = .resizeFill
        view.presentScene(menu, transition: .fade(withDuration: 0.3))
    }

    func label(_ text: String, size: CGFloat, bold: Bool = false, color: SKColor = Skin.ink(1)) -> SKLabelNode {
        let l = SKLabelNode(fontNamed: Skin.font(bold: bold))
        l.text = text
        l.fontSize = size
        l.fontColor = color
        l.verticalAlignmentMode = .center
        return l
    }
}
