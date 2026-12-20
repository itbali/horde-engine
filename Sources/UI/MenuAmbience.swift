import SpriteKit

/// Живой фон меню и арсенала: снизу поднимаются угольки, по экрану плывёт пыль.
/// Частицы из кода, текстура — мягкая точка, нарисованная один раз.
enum MenuAmbience {

    /// Мягкая точка для частиц (и в забеге — WorldAmbience)
    static let dotTexture: SKTexture = {
        let size = CGSize(width: 16, height: 16)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 8, y: 8), startRadius: 0,
                                                 endCenter: CGPoint(x: 8, y: 8), endRadius: 8, options: [])
        }
        return SKTexture(image: image)
    }()

    /// Добавить частицы поверх фона (`z` — между фоном и кнопками)
    static func add(to parent: SKNode, size: CGSize, z: CGFloat = -5) {
        guard !MetaStore.reduceEffects else { return }

        let embers = SKEmitterNode()
        embers.particleTexture = dotTexture
        embers.particleBirthRate = 7
        embers.particleLifetime = 7
        embers.particleLifetimeRange = 3
        embers.particlePositionRange = CGVector(dx: size.width, dy: 0)
        embers.position = CGPoint(x: size.width / 2, y: -10)
        embers.emissionAngle = .pi / 2
        embers.emissionAngleRange = 0.5
        embers.particleSpeed = size.height / 7
        embers.particleSpeedRange = size.height / 14
        embers.xAcceleration = 4
        embers.particleScale = 0.35
        embers.particleScaleRange = 0.25
        embers.particleColor = SKColor(red: 1, green: 0.55, blue: 0.15, alpha: 1)
        embers.particleColorBlendFactor = 1
        embers.particleAlpha = 0.9
        embers.particleAlphaSpeed = -0.12
        embers.particleBlendMode = .add
        embers.zPosition = z
        embers.advanceSimulationTime(6)
        parent.addChild(embers)

        let dust = SKEmitterNode()
        dust.particleTexture = dotTexture
        dust.particleBirthRate = 3
        dust.particleLifetime = 14
        dust.particlePositionRange = CGVector(dx: size.width * 1.2, dy: size.height)
        dust.position = CGPoint(x: size.width / 2, y: size.height / 2)
        dust.emissionAngle = 0
        dust.emissionAngleRange = .pi * 2
        dust.particleSpeed = 6
        dust.particleSpeedRange = 4
        dust.particleScale = 1.2
        dust.particleScaleRange = 0.8
        dust.particleColor = Skin.ink(0.85, alpha: 1)
        dust.particleColorBlendFactor = 1
        dust.particleAlpha = 0
        dust.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 0.12, 0.12, 0], times: [0, 0.3, 0.7, 1])
        dust.zPosition = z
        dust.advanceSimulationTime(10)
        parent.addChild(dust)
    }
}
