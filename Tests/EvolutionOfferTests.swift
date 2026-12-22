import XCTest
@testable import HordeEngine

/// Подсказки и вес усилений для эволюции оружия
final class EvolutionOfferTests: XCTestCase {
    func testMissingEvolutionPerks() throws {
        let weapons = GameContent.current.weapons.compactMap { WeaponType(rawValue: $0.id) }
        guard let weapon = weapons.first(where: { !($0.def.evolveNeeds?.perks ?? []).isEmpty }),
              let needs = weapon.def.evolveNeeds?.perks else { throw XCTSkip("в пакете нет эволюций по усилениям") }
        XCTAssertEqual(WeaponEvolution.missing([weapon], taken: []), Set(needs))
        let perks = needs.compactMap { id in RunPerk.allCases.first { $0.rawValue == id } }
        XCTAssertTrue(WeaponEvolution.missing([weapon], taken: perks).isEmpty)
        XCTAssertNotNil(WeaponEvolution.hint(for: perks[0], taken: [], loadout: [weapon]))
        XCTAssertNil(WeaponEvolution.hint(for: perks[0], taken: perks, loadout: [weapon]))
    }
}
