import Foundation

/// Какие поля бывают в файле пакета. Незнакомое поле — ошибка: иначе опечатка (`fogAlfa`) молча ничего бы не делала.
/// Поля с подчёркивания (`_comment`) — для людей, их не проверяем
indirect enum PackShape {
    case any
    case object([String: PackShape])
    case list(PackShape)

    static func fields(_ names: String...) -> PackShape { .object(Dictionary(uniqueKeysWithValues: names.map { ($0, .any) })) }

    /// Путь первого незнакомого поля; nil — всё знакомо
    func unknown(in value: Any, at path: String = "") -> String? {
        switch self {
        case .any: return nil
        case .object(let fields):
            guard let object = value as? [String: Any] else { return nil }
            for (key, inner) in object.sorted(by: { $0.key < $1.key }) where !key.hasPrefix("_") {
                let here = path.isEmpty ? key : path + "." + key
                guard let shape = fields[key] else { return here }
                if let bad = shape.unknown(in: inner, at: here) { return bad }
            }
            return nil
        case .list(let shape):
            guard let list = value as? [Any] else { return nil }
            for (i, inner) in list.enumerated() {
                if let bad = shape.unknown(in: inner, at: "\(path)[\(i)]") { return bad }
            }
            return nil
        }
    }

    /// `field` — проверить только этот раздел файла
    func check(_ data: Data, file: String, field: String? = nil) throws {
        guard var root = try? JSONSerialization.jsonObject(with: data) else { return }
        if let field {
            guard let part = (root as? [String: Any])?[field] else { return }
            root = part
        }
        if let bad = unknown(in: root, at: field ?? "") { throw ContentError.badFile(file, "незнакомое поле «\(bad)»") }
    }
}
