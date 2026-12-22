import SpriteKit

/// Геймпад и клавиатура в бою (`GameInput`); окна поверх боя ведёт `FocusNavigator`
extension GameScene: InputTarget {
    var acceptsInput: Bool { state == .playing }

    /// Куда ведёт игрок: палец на джойстике, а нет его — стик или клавиши
    var moveInput: CGVector {
        joystick.trackedTouch == nil ? GameInput.shared.move : joystick.velocity
    }

    func perform(_ action: InputAction) {
        guard state == .playing else { return }
        if let index = action.skillIndex {
            if abilitySlots.indices.contains(index) { activate(abilitySlots[index]) }
            return
        }
        switch action {
        case .dash: dash()
        case .weapon: switchWeapon()
        default: presentInventory()
        }
    }

    func pauseFromInput() { presentPause() }

    /// Подписи кнопок в HUD — пока играют с геймпада или клавиатуры
    func refreshInputHints() {
        let input = GameInput.shared
        guard hintsVersion != input.hintsVersion else { return }
        hintsVersion = input.hintsVersion
        hud.dashButton.setHint(input.hint(.dash))
        for (index, button) in hud.abilityButtons.enumerated() { button.setHint(InputAction.skill(index).flatMap(input.hint)) }
    }
}
