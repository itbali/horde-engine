import CoreGraphics

/// Общие константы игры. Баланс держим в одном месте, не размазываем по сценам.
enum GameConfig {

    // MARK: Мир
    /// Размер плитки фона в поинтах (исходник 800×800 px)
    static let backgroundTileSize: CGFloat = 400
    /// Плитка пиксельного фона (клетка в пиксель, до 512 px): крупнее — узор повторяется реже
    static let pixelBackgroundTileSize: CGFloat = 800
    /// Запас плиток фона вокруг видимой области камеры
    static let backgroundMargin: CGFloat = 1.5

    // MARK: Игрок
    /// Рост игрока в мировых единицах. В 2.0.1 герой — 33 pt на экране при плитке
    /// фона 190 pt; у нас плитка 400 → рост 70 и камера отдалена в cameraZoom раз
    static let playerHeight: CGFloat = 70
    /// Отдаление камеры: 400 / 190 — плитка фона и герой на экране как в 2.0.1
    static let cameraZoom: CGFloat = 400.0 / 190.0
    /// Ширина тела к росту (кольцо, физика): пропорции прежнего спрайта player.webp 370×580
    static let playerBodyAspect: CGFloat = 370.0 / 580.0
    /// Скорость движения игрока, поинтов/сек
    /// Базовая скорость 2.0.1: 220 px/s × масштаб мира 1.32
    static let playerMoveSpeed: CGFloat = 290
    static let playerMaxHP: Int = 100

    // MARK: Джойстик
    static let joystickBaseRadius: CGFloat = 40
    static let joystickKnobRadius: CGFloat = 17
    /// Мёртвая зона джойстика (доля от радиуса базы)
    static let joystickDeadZone: CGFloat = 0.15

    // MARK: zPosition-слои
    enum Z {
        static let background: CGFloat = -100
        static let props: CGFloat = -50
        static let obstacles: CGFloat = -10
        static let enemies: CGFloat = 10
        static let player: CGFloat = 20
        static let projectiles: CGFloat = 30
        static let effects: CGFloat = 40
        /// Стены мини-карт: поверх бойцов и вспышек; тьма снаружи — слоем ниже
        static let walls: CGFloat = 61
        /// Дальняя (верхняя) стена — позади бойцов
        static let backWall: CGFloat = obstacles - 1
        static let hud: CGFloat = 1000
    }

    // MARK: Категории физики
    enum Physics {
        static let player: UInt32 = 1 << 0
        static let enemy: UInt32 = 1 << 1
        static let projectile: UInt32 = 1 << 2
        static let obstacle: UInt32 = 1 << 3
        static let pickup: UInt32 = 1 << 4
    }
}
