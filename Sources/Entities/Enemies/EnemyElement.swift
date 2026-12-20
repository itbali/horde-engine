import Foundation

/// Элементальный вариант врага: скин + статус, который его атака
/// накладывает на игрока (DECISIONS.md: суффикс = источник статуса).
enum EnemyElement: String, CaseIterable {
    case fire, ice, frozen, poison

    /// Статус на игрока при попадании атаки
    var inflicts: (kind: StatusKind, duration: TimeInterval) {
        switch self {
        case .fire: return (.burn, 3.0)
        case .ice: return (.slow, 2.0)
        case .frozen: return (.frozen, 0.8)
        case .poison: return (.poison, 4.0)
        }
    }

    /// Доступные варианты вида — те, для которых нарисованы спрайты (`elements` в пакете;
    /// у беса нет _fire — он и так огненный)
    static func available(for type: EnemyType) -> [EnemyElement] { type.def.elements }
}
