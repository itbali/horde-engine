import SpriteKit

/// Кнопка из картинки 2.0.1: нажатие — лёгкое «вдавливание», действие — при
/// отпускании пальца над кнопкой. Сама ловит касания (isUserInteractionEnabled),
/// поэтому сцене не нужно вести хит-зоны.
///
/// Два вида:
/// - цельная картинка (кнопки главного меню) — `init(texture:height:)`;
/// - рамка `hud/button_bg`, растянутая по 9 частям, с надписью (пауза,
///   диалоги) — `init(title:size:tint:)`.
final class GameButton: SKNode {
    /// Для управления без пальца: на `.main` рамка встаёт сразу, `.back` нажимает «назад» (`FocusNavigator`)
    enum Role { case normal, main, back }
    var role = Role.normal

    var onTap: (() -> Void)?
    /// Выключенная кнопка полупрозрачна и не нажимается
    var isEnabled = true {
        didSet { alpha = isEnabled ? 1 : 0.45 }
    }

    private let background: SKSpriteNode
    private(set) var label: SKLabelNode?
    private let hitSize: CGSize

    /// Цельная картинка, высота в очках, ширина — по пропорциям текстуры
    init(texture: SKTexture, height: CGFloat) {
        let aspect = texture.size().width / texture.size().height
        background = SKSpriteNode(texture: texture, size: CGSize(width: height * aspect, height: height))
        hitSize = background.size
        super.init()
        addChild(background)
        isUserInteractionEnabled = true
    }

    /// Рамка button_bg с надписью. Углы рамки сохраняют пропорции высоты,
    /// по ширине тянется середина (9 частей)
    init(title: String, size: CGSize, tint: SKColor? = nil, fontSize: CGFloat = 14, icon: String? = nil) {
        let texture = AssetStore.texture(.hud, "button_bg")
        let aspect = texture.size().width / texture.size().height
        let baseSize = CGSize(width: size.height * aspect, height: size.height)
        background = SKSpriteNode(texture: texture, size: baseSize)
        background.centerRect = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        background.xScale = size.width / baseSize.width
        if let tint {
            background.color = tint
            background.colorBlendFactor = 0.35
        }
        hitSize = size
        super.init()
        addChild(background)

        let text = SKLabelNode(fontNamed: Skin.boldFont)
        text.text = title
        text.fontSize = fontSize
        text.fontColor = Skin.ink(1)
        text.verticalAlignmentMode = .center
        text.zPosition = 1
        addChild(text)
        // Иконка слева от надписи (`UIIcon`): пара «иконка + текст» по центру кнопки
        if let icon, let sprite = UIIcon.sprite(icon, size: size.height * 0.55) {
            sprite.zPosition = 1
            addChild(sprite)
            let gap: CGFloat = 6
            text.fit(width: size.width - 14 - sprite.size.width - gap)
            let total = sprite.size.width + gap + text.frame.width
            sprite.position = CGPoint(x: -total / 2 + sprite.size.width / 2, y: 0)
            text.position = CGPoint(x: -total / 2 + sprite.size.width + gap + text.frame.width / 2, y: 0)
        } else {
            text.fit(width: size.width - 14)
        }
        label = text
        isUserInteractionEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Сменить надпись: новый текст ужимается по ширине кнопки
    func setTitle(_ title: String, fontSize: CGFloat? = nil) {
        guard let label else { return }
        if let fontSize { label.fontSize = fontSize }
        label.text = title
        label.fit(width: hitSize.width - 14)
    }

    /// Подкраска рамки (выбранная вкладка Armory и т.п.); nil — без подкраски
    func setTint(_ tint: SKColor?, strength: CGFloat = 0.35) {
        background.color = tint ?? .white
        background.colorBlendFactor = tint == nil ? 0 : strength
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled else { return }
        run(.scale(to: 0.94, duration: 0.05), withKey: "press")
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        run(.scale(to: 1, duration: 0.08), withKey: "press")
        guard isEnabled, let touch = touches.first else { return }
        if hitRect.contains(touch.location(in: self)) {
            Haptics.light()
            onTap?()
        }
    }

    var hitRect: CGRect { CGRect(x: -hitSize.width / 2, y: -hitSize.height / 2, width: hitSize.width, height: hitSize.height) }

    /// Нажатие с геймпада или клавиатуры
    func press() {
        guard isEnabled else { return }
        run(.sequence([.scale(to: 0.94, duration: 0.05), .scale(to: 1, duration: 0.08)]), withKey: "press")
        Haptics.light()
        onTap?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        run(.scale(to: 1, duration: 0.08), withKey: "press")
    }
}
