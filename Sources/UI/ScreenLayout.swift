import CoreGraphics

/// Раскладка под iPad. В 2.0.1 iPhone шёл горизонтально, iPad — вертикально
/// (Info.plist, фоны main_menu/*_ipad). Вёрстка всех экранов снята с iPhone 932×430 pt,
/// поэтому в портрете экраны рисуются в «виртуальном» холсте, растянутом по ширине
/// экрана: узел масштабируется, а внутри координаты остаются iPhone-овыми.
/// В горизонтали все масштабы равны 1 — вёрстка iPhone не меняется.
enum ScreenLayout {
    /// Высота экрана iPhone, с которого снята вёрстка
    static let designHeight: CGFloat = 430

    static func isPortrait(_ size: CGSize) -> Bool { size.height > size.width }

    /// Масштаб для вёрстки шириной `designWidth`, растянутой на ширину экрана в портрете.
    /// Строго пропорционален ширине (без ограничений): вложенные окна, построенные
    /// из уже виртуального размера, дают тот же итоговый масштаб, а не двойной
    static func scale(_ size: CGSize, designWidth: CGFloat) -> CGFloat {
        isPortrait(size) ? size.width / designWidth : 1
    }

    /// Окна по центру (пауза, диалоги, настройки): кнопки 276 pt → ~360 pt на iPad 11"
    static func dialogScale(_ size: CGSize) -> CGFloat { scale(size, designWidth: 640) }

    /// Размер холста для узла, увеличенного в `scale` раз
    static func virtualSize(_ size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: size.width / scale, height: size.height / scale)
    }

    /// Высота «кадра» окна, отсчитываемого от верха: в горизонтали — весь экран,
    /// в портрете — полоса высотой с экран iPhone по центру, чтобы окно не липло к верху
    static func frameHeight(_ virtualSize: CGSize) -> CGFloat {
        isPortrait(virtualSize) ? min(virtualSize.height, designHeight + 40) : virtualSize.height
    }

    /// Камера боя. В портрете видимая площадь мира — как на iPhone Pro Max (932×430),
    /// иначе при той же камере iPad видел бы мир втрое больше, а герой был бы точкой
    static func cameraZoom(_ size: CGSize, base: CGFloat) -> CGFloat {
        guard isPortrait(size), size.width > 0, size.height > 0 else { return base }
        return base * min(1, sqrt(932 * designHeight / (size.width * size.height)))
    }
}
