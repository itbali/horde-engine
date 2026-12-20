import SpriteKit

/// Базовая сущность мира: SKNode + набор компонентов.
class Entity: SKNode {
    private(set) var components: [Component] = []

    func addComponent(_ component: Component) {
        component.entity = self
        components.append(component)
        component.didAttach()
    }

    func component<T: Component>(ofType type: T.Type) -> T? {
        components.first { $0 is T } as? T
    }

    func removeComponent<T: Component>(ofType type: T.Type) {
        if let index = components.firstIndex(where: { $0 is T }) {
            components[index].entity = nil
            components.remove(at: index)
        }
    }

    /// Покадровый апдейт всех компонентов; зовёт GameScene.
    func updateComponents(deltaTime dt: TimeInterval) {
        for component in components {
            component.update(deltaTime: dt)
        }
    }
}
