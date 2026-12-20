import Foundation

/// Файл `content/items.json`: комплекты и шаблоны вещей. Статы — по именам полей `ItemStats` (`{"armor": 5}`;
/// незнакомое имя — ошибка пакета), только ненулевые. Имена и описания — ключи перевода
struct ItemsFile: Decodable {
    /// Множитель бонусов комплекта чужого класса
    let offClassMultiplier: Double
    let sets: [SetFile]
    let items: [ItemFile]

    struct SetFile: Decodable {
        let id: String
        let name: String
        /// Короткое имя для строк под манекеном (нет — `name`)
        let shortName: String?
        /// id класса; нет (null) — комплект для всех
        let targetClass: String?
        let bonuses: [TierFile]
    }

    struct TierFile: Decodable {
        /// Сколько вещей комплекта надето
        let pieces: Int
        let description: String
        let stats: [String: Double]
    }

    struct ItemFile: Decodable {
        let id: String
        let name: String
        let description: String
        let type: ItemType
        let rarity: ItemRarity
        /// Цена продажи до модификатора качества
        let value: Int
        let stats: [String: Double]?
        /// id комплекта (`sets[].id`)
        let set: String?
    }
}
