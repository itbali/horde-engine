import XCTest
@testable import HordeEngine

// Крупный текст и знаки у цвета (вкладка COMFORT) не ломают раскладку: те же проверки окон, что и без них, —
// на всех языках и экранах — со включёнными настройками. Базовые классы для этого не `final`

private enum Comfort {
    static func set(_ on: Bool) { MetaStore.Comfort.allCases.forEach { MetaStore.set($0, on) } }
}

final class BigTextChoiceCardTests: ChoiceCardTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextSettingsTests: SettingsLayoutTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextBestiaryTests: BestiaryLayoutTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextInventoryTabsTests: InventoryTabsTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextInventoryTests: InventoryTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextPlatformTests: PlatformTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextGameOverTests: DeathAndSlowMotionTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextRunLayerTests: RunLayerTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextClassTests: ClassProgressTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextWeaponCardTests: WeaponCardTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}

final class BigTextDungeonPromiseTests: DungeonPromiseTests {
    override func setUp() { super.setUp(); Comfort.set(true) }
    override func tearDown() { Comfort.set(false); super.tearDown() }
}
