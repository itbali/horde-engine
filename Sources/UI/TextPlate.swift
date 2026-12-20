import SpriteKit

/// Подложка под надписи, которые висят прямо на поле боя (баннеры волны, подсказки обучения,
/// «INVENTORY FULL!», тосты оружейной): без неё белый и цветной текст терялся на пёстром фоне.
/// Картинка — тёмная плашка в металлической рамке из меню 2.0.1 (`main_menu/settings_scroll_bar`),
/// растянутая 9-slice'ом: рамка и углы не искажаются при любой длине текста.
enum TextPlate {
    /// Плашка по размеру надписи; ставится ребёнком надписи (позади неё) или рядом в общий узел
    static func make(fitting label: SKLabelNode, padding: CGSize = CGSize(width: 34, height: 18)) -> SKSpriteNode {
        let plate = SKSpriteNode(texture: AssetStore.texture(.mainMenu, "settings_scroll_bar"))
        // Рамка картинки 1000×250 — около 6% по краям и 22% сверху/снизу
        plate.centerRect = CGRect(x: 0.07, y: 0.25, width: 0.86, height: 0.5)
        // Углы 9-slice рисуются в масштабе базового размера: при родных 1000×250 рамка
        // была бы толщиной ~60 pt. База в 6 раз меньше — рамка ~10 pt
        plate.size = CGSize(width: 1000 / 6, height: 250 / 6)
        let text = label.frame.size
        plate.scale(to: CGSize(width: text.width + padding.width, height: max(30, text.height + padding.height)))
        plate.alpha = 0.92
        return plate
    }

    /// Плашка позади надписи с выравниванием по центру (текст и плашка двигаются вместе)
    static func attach(to label: SKLabelNode, padding: CGSize = CGSize(width: 34, height: 18)) {
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        let plate = make(fitting: label, padding: padding)
        plate.zPosition = -1
        label.addChild(plate)
    }

    /// Тёмная тень под мелкой частой надписью («+coin», урон): плашка на каждую — шум
    static func addShadow(to label: SKLabelNode) {
        let shadow = SKLabelNode(fontNamed: label.fontName)
        shadow.text = label.text
        shadow.fontSize = label.fontSize
        shadow.fontColor = Skin.ink(0, alpha: 0.85)
        shadow.verticalAlignmentMode = label.verticalAlignmentMode
        shadow.horizontalAlignmentMode = label.horizontalAlignmentMode
        shadow.position = CGPoint(x: 1.5, y: -1.5)
        shadow.zPosition = -1
        label.addChild(shadow)
    }
}
