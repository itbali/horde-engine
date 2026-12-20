import SpriteKit

/// Иконки интерфейса вместо эмодзи (`assets/ui_icons`, scripts/sprites/ui_icons.py): меню, события,
/// характеристики, усиления забега. Нет файла — nil (вызывающий обходится без иконки)
enum UIIcon {
    static func texture(_ name: String) -> SKTexture? {
        AssetStore.optionalTexture(subdirectory: "ui_icons", name)
    }

    static func sprite(_ name: String, size: CGFloat) -> SKSpriteNode? {
        guard let texture = texture(name) else { return nil }
        return SKSpriteNode(texture: texture, size: CGSize(width: size, height: size))
    }
}
