import SpriteKit
import XCTest
@testable import HordeEngine

/// Карточки выбора класса и усиления: текст и иконка не вылезают за внутреннюю панель рамки
/// (`ChoiceCard.contentRect`) ни на одном языке и размере экрана
final class ChoiceCardTests: XCTestCase {
    /// iPhone 17 Pro Max и iPhone SE в ландшафте, iPad mini и iPad Pro 11 в портрете
    /// (в портрете iPad окно увеличено — карточки считаются от виртуального размера)
    private let screens = [CGSize(width: 956, height: 440), CGSize(width: 667, height: 375),
                           CGSize(width: 744, height: 1133), CGSize(width: 834, height: 1210)]

    private var savedChoice: Language?

    override func setUp() {
        super.setUp()
        savedChoice = Localization.choice
    }

    override func tearDown() {
        Localization.choice = savedChoice
        super.tearDown()
    }

    func testClassCardsStayInsideFrame() {
        for language in Language.allCases {
            Localization.choice = language
            for screen in screens {
                let overlay = ClassChoiceOverlay(sceneSize: screen)
                assertCardsInside(overlay, "\(language) \(screen)")
            }
        }
    }

    func testPerkCardsStayInsideFrame() {
        for language in Language.allCases {
            Localization.choice = language
            for screen in screens {
                // Все усиления по три, у каждого — строка «Взято: N»
                let perks = RunPerk.allCases
                for start in stride(from: 0, to: perks.count, by: 3) {
                    let row = Array(perks[start..<min(start + 3, perks.count)])
                    let overlay = PerkChoiceOverlay(sceneSize: screen, perks: row, taken: row + row)
                    assertCardsInside(overlay, "\(language) \(screen) \(row)")
                }
            }
        }
    }

    /// С кнопками «перемешать / убрать / отложить» карточки ниже: текст в рамке, а кнопки их не задевают
    func testPerkCardsWithToolsStayInsideFrame() {
        for language in Language.allCases {
            Localization.choice = language
            for screen in screens {
                let perks = RunPerk.allCases
                for start in stride(from: 0, to: perks.count, by: 3) {
                    let row = Array(perks[start..<min(start + 3, perks.count)])
                    let overlay = PerkChoiceOverlay(sceneSize: screen, perks: row, taken: row + row,
                                                    tools: PerkTool.allCases.map { .init(tool: $0, left: 2, cost: 1250, enabled: true) }, coins: 99_999)
                    assertCardsInside(overlay, "\(language) \(screen) \(row)")
                    let floor = overlay.children.filter { !($0 is GameButton) }.flatMap(\.children).compactMap { $0 as? SKSpriteNode }
                        .filter { $0.size.width > 150 }.map { $0.parent!.position.y - $0.size.height / 2 }.min() ?? 0
                    for (tool, button) in overlay.toolButtons {
                        XCTAssertLessThanOrEqual(button.position.y + 20, floor + 1, "\(language) \(screen): кнопка на карточке")
                        XCTAssertGreaterThanOrEqual((button.label?.fontSize ?? 0) * (button.label?.xScale ?? 1), 9, "\(language) \(screen) \(tool)")
                    }
                }
            }
        }
    }

    /// Длинное описание переносится по словам, а не ужимается в нечитаемый кегль
    func testLongDetailsWrapInsteadOfShrinking() {
        Localization.choice = .ru
        let size = ChoiceCard.size(CGSize(width: 956, height: 440))
        let chain = RunPerk.with("цепная молния") { $0.def.effect.extraChain > 0 }
        let content = ChoiceCard.Content(icon: nil, title: chain.title, lines: [chain.details])
        let area = ChoiceCard.contentRect(size)
        let text = ChoiceCard.fitText([content], base: 10, width: area.width, maxHeight: area.height / 2)
        XCTAssertGreaterThan(text.lines[0].count, 1)
        XCTAssertGreaterThanOrEqual(text.size, 9)
    }

    private func assertCardsInside(_ overlay: SKNode, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let cards = overlay.children.filter { !($0 is GameButton) && $0.children.contains { ($0 as? SKSpriteNode)?.size.width ?? 0 > 150 } }
        XCTAssertEqual(cards.count, 3, context, file: file, line: line)
        for card in cards {
            guard let frame = card.children.first as? SKSpriteNode else { continue }
            let area = ChoiceCard.contentRect(frame.size).insetBy(dx: -0.5, dy: -0.5)
            for child in card.children.dropFirst() {
                let box = child.calculateAccumulatedFrame()
                let name = (child as? SKLabelNode)?.text ?? "icon"
                XCTAssertTrue(area.contains(box), "\(context): «\(name)» \(box) вне панели \(area)", file: file, line: line)
            }
            // Ряды не налезают друг на друга
            let boxes = card.children.dropFirst().map { $0.calculateAccumulatedFrame() }.sorted { $0.minY < $1.minY }
            for (lower, upper) in zip(boxes, boxes.dropFirst()) {
                XCTAssertLessThanOrEqual(lower.maxY, upper.minY + 0.5, "\(context): ряды налезают", file: file, line: line)
            }
        }
    }
}
