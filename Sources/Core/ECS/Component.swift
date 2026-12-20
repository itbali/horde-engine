import Foundation

/// Компонент сущности: изолированный кусок логики с покадровым апдейтом.
/// Логика игры живёт в компонентах, а не в GameScene.
protocol Component: AnyObject {
    /// Владелец; выставляется при добавлении в Entity
    var entity: Entity? { get set }
    /// Вызывается после добавления к сущности (entity уже установлен)
    func didAttach()
    func update(deltaTime dt: TimeInterval)
}

extension Component {
    func didAttach() {}
    func update(deltaTime dt: TimeInterval) {}
}
