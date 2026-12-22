import SpriteKit

/// Особые атаки боссов 2.0.1 (TS BossSystem.ts / Boss*.ts, spec §8.2; поля 2.0.1:
/// isCharging/chargeDirection, summonThresholds, isPhased/phaseTimer,
/// isChargingLaser/laserTimer, isJumping/jumpTarget). Расстояния ×1.32 (масштаб мира).
extension BossEntity {

    private var k: CGFloat { EnemyType.worldScale }

    /// Звук механики по событию (`sounds` в пакете; нет — тишина)
    private func playCue(_ cue: String, volume: Float) {
        guard let name = type.def.sounds[cue] else { return }
        SFXManager.shared.play(named: name, fallback: nil, volume: volume)
    }

    /// Призываемый вид по номеру из `summonPool` пакета (номер больше списка — последний)
    private func summon(_ index: Int) -> EnemyType {
        let pool = type.def.summonPool
        return pool[min(index, pool.count - 1)]
    }

    #if DEBUG
    /// DEV-панель «SKILL NOW»: таймеры навыка в ноль — замах и применение сразу, как позволит дистанция
    /// (громила бьёт рывком только вблизи). Повелитель орды призывает по порогам здоровья — ему призыв
    /// запускается напрямую (восемь, как на первом пороге)
    func debugSkillNow() {
        guard !isDead else { return }
        specialTimer = 0
        summonTimer = 0
        if mechanicState == 0 { stateTimer = 0 }
        if type.def.mechanic == .horde_call, pendingSummon == 0 {
            pendingSummon = 8
            stateTimer = 0.8
            playSkillPrepare(0.8)
            showTelegraph(radius: 150 * k, color: .purple, duration: 0.9)
        }
    }
    #endif

    func updateMechanics(deltaTime dt: TimeInterval) {
        guard let target else { return }
        let dx = target.position.x - position.x, dy = target.position.y - position.y
        let distance = hypot(dx, dy)
        specialTimer -= dt
        stateTimer -= dt

        switch type.def.mechanic {
        case .charge:
            // Замах 1.5 с (стоит) → рывок 800 px/s на 0.4 с; КД 4 с
            switch mechanicState {
            case 0 where specialTimer <= 0 && distance < 250 * k:
                mechanicState = 1; stateTimer = 1.5; chase.speed = 0
                playSkillPrepare(1.5)
                // Стрелка рывка: длина — путь рывка (800 px/s × 0.4 с); направление берётся в конце замаха,
                // поэтому стрелка весь замах следит за целью
                showChargeArrow(length: 800 * k * 0.4, duration: 1.5)
                aimTelegraph(dx: dx, dy: dy)
            case 1 where stateTimer > 0:
                aimTelegraph(dx: dx, dy: dy)
            case 1:
                mechanicState = 2; stateTimer = 0.4
                playSkillCast(duration: 0.4)
                playCue("charge", volume: 0.8)
                hitThisCharge = false
                chargeDirection = CGVector(dx: dx / max(distance, 1), dy: dy / max(distance, 1))
            case 2:
                physicsBody?.velocity = CGVector(dx: chargeDirection.dx * 800 * k, dy: chargeDirection.dy * 800 * k)
                // Один удар за рывок (50 × скейл волны), а не урон каждый кадр
                if distance < type.stats.height * 0.5, !hitThisCharge {
                    hitThisCharge = true
                    target.takeDamage(scaled(50), by: .boss(type.rawValue))
                }
                if stateTimer <= 0 { mechanicState = 0; specialTimer = 4; chase.speed = type.stats.speed }
            default: break
            }

        case .horde_call:
            // Призыв при HP ≤ 75/50/25%: 8/10/12 миньонов (swarm/runner/tank)
            // Замах 0,8 с (кадры подготовки и круг призыва) — потом орда
            let fraction = CGFloat(hp) / CGFloat(maxHP)
            if pendingSummon == 0, let next = thresholdsLeft.first, fraction <= next {
                pendingSummon = [0.75: 8, 0.5: 10, 0.25: 12][next] ?? 8
                thresholdsLeft.removeFirst()
                stateTimer = 0.8
                playSkillPrepare(0.8)
                showTelegraph(radius: 150 * k, color: .purple, duration: 0.9)  // только вид: круг призыва
            } else if pendingSummon > 0, stateTimer <= 0 {
                let count = pendingSummon
                pendingSummon = 0
                playSkillCast()
                // Доли по `summonPool`: четверть первых (по одному), половина вторых, остальное — третьи
                for _ in 0..<count / 4 { onSummon?(summon(0), 1) }
                onSummon?(summon(1), count / 2)
                onSummon?(summon(2), count - count / 2 - count / 4)
            }

        case .shooter_slam:
            // Вблизи: заряд 1.2 с → SLAM r250 (40 + оцепенение 3 с), КД 7 с;
            // 400–700 px: выстрел 25 урона, 540 px/s, КД 1.5 с; ближе 350 — отходит
            // Дистанции ужаты под видимую область (~450 единиц от центра по вертикали)
            chase.retreatDistance = mechanicState == 0 ? 230 : 0
            chase.stopDistance = 320
            if mechanicState == 0, specialTimer <= 0, distance < 200 * k {
                mechanicState = 1; stateTimer = 1.2
                playSkillPrepare(1.2)
                showTelegraph(radius: 250 * k, color: .orange, duration: 1.2)
            } else if mechanicState == 1, stateTimer <= 0 {
                mechanicState = 0; specialTimer = 7
                playSkillCast(); onAreaAttack?(position, 250 * k, scaled(40), (.stun, 3), .orange)
            } else if mechanicState == 0, stateTimer <= 0, distance > 240, distance < 600 {
                stateTimer = 1.5
                playAttackAnimation(); onShoot?(position, scaled(25), 540 * k)
            }

        case .poison_wave:
            // NOVA раз в 3 с: r250 — 10 урона и яд 8 с; за 0,6 с до неё — замах (раздувается), ритм прежний
            if !skillLeadShown, specialTimer <= 0.6 {
                skillLeadShown = true
                playSkillPrepare(max(0.05, specialTimer))
            }
            if specialTimer <= 0 {
                specialTimer = 3
                skillLeadShown = false
                playSkillCast(); onAreaAttack?(position, 250 * k, scaled(10), (.poison, 8), SKColor(red: 0.5, green: 0.9, blue: 0.2, alpha: 1))
            }

        case .fire_nova:
            // Раз в 5 с: заряд 1.5 с → взрыв r192: 40 урона и горение 5 с
            if mechanicState == 0, specialTimer <= 0 {
                mechanicState = 1; stateTimer = 1.5; chase.speed = type.stats.speed * 0.3
                playSkillPrepare(1.5)
                showTelegraph(radius: 192 * k, color: .orange, duration: 1.5)
            } else if mechanicState == 1, stateTimer <= 0 {
                mechanicState = 0; specialTimer = 5; chase.speed = type.stats.speed
                playSkillCast(); onAreaAttack?(position, 192 * k, scaled(40), (.burn, 5), .orange)
            }

        case .gunner:
            // Выстрел раз в 2 с: 20 урона, 600 px/s; лазерный заряд при ≤400 px: 40 урона
            if specialTimer <= 0 {
                specialTimer = 2
                playAttackAnimation(); onShoot?(position, scaled(20), 600 * k)
            }
            if mechanicState == 0, stateTimer <= 0, distance < 400 * k {
                mechanicState = 1; stateTimer = 1
                playSkillPrepare(1)
                showTelegraph(radius: 90 * k, color: .cyan, duration: 1, at: target.position)
                chargeDirection = CGVector(dx: target.position.x, dy: target.position.y)
            } else if mechanicState == 1, stateTimer <= 0 {
                mechanicState = 0; stateTimer = 3.5
                playSkillCast(); onAreaAttack?(CGPoint(x: chargeDirection.dx, y: chargeDirection.dy), 90 * k, scaled(40), nil, .cyan)
            }

        case .phase:
            // Каждые 2 с уходит в фазу на 5 с: неуязвим, скорость ×1.5. За 0,4 с — замах (руки крест-накрест),
            // в фазе — кадры призрака по кругу
            if !isPhased, !skillLeadShown, specialTimer <= 0.4 {
                skillLeadShown = true
                playSkillPrepare(max(0.05, specialTimer))
            }
            if !isPhased, specialTimer <= 0 {
                skillLeadShown = false
                playSkillCast(loop: true)
                isPhased = true; stateTimer = 5
                chase.speed = type.stats.speed * 1.5
                sprite.run(.fadeAlpha(to: 0.25, duration: 0.3))
                phaseMist(on: true)
            } else if isPhased, stateTimer <= 0 {
                stopSkillAnimation()
                isPhased = false; specialTimer = 2
                chase.speed = type.stats.speed
                sprite.run(.fadeAlpha(to: 0.7, duration: 0.3))
                phaseMist(on: false)
            }

        case .brood:
            // Стоит на месте и каждые 2.5 с рожает 3 swarm
            // За 0,6 с до родов — замах (мешок вздувается), ритм прежний
            summonTimer -= dt
            if !skillLeadShown, summonTimer <= 0.6 {
                skillLeadShown = true
                playSkillPrepare(max(0.05, summonTimer))
            }
            if summonTimer <= 0 { summonTimer = 2.5; skillLeadShown = false; playSkillCast(); onSummon?(summon(0), type.stats.summons?.count ?? 3) }

        case .brood_kite:
            updateBroodKite(dt: dt, dx: dx, dy: dy, distance: distance)

        case .pulse:
            // Раз в 6 с: заряд 2 с → луч: если игрок ближе 600 px — 35 урона и замедление
            if mechanicState == 0, specialTimer <= 0 {
                mechanicState = 1; stateTimer = 2; chase.speed = 0
                playSkillPrepare(2)
                showTelegraph(radius: 600 * k, color: SKColor(red: 0.75, green: 0.5, blue: 1, alpha: 1), duration: 2)
            } else if mechanicState == 1, stateTimer <= 0 {
                mechanicState = 0; specialTimer = 6; chase.speed = type.stats.speed
                playSkillCast(); onAreaAttack?(position, 600 * k, scaled(35), (.slow, 3), SKColor(red: 0.75, green: 0.5, blue: 1, alpha: 1))
            }

        case .leap_summon:
            // Прыжки: пауза 0.7 → присед 0.3 → полёт 0.6 с на 550 px к игроку → приземление (удар)
            summonTimer -= dt
            if summonTimer <= 0 {
                summonTimer = 10
                playAttackAnimation(); onSummon?(type.def.summonPool.randomElement()!, 3)
            }
            switch mechanicState {
            case 0 where stateTimer <= 0:
                mechanicState = 1; stateTimer = 0.3; chase.speed = 0
                playSkillPrepare(0.3)
            case 1 where stateTimer <= 0:
                mechanicState = 2; stateTimer = 0.6
                playSkillCast(duration: 0.6)
                let jump = min(distance, 550 * k)
                let landing = CGPoint(x: position.x + dx / max(distance, 1) * jump, y: position.y + dy / max(distance, 1) * jump)
                chargeDirection = CGVector(dx: landing.x, dy: landing.y)
                showTelegraph(radius: 110 * k, color: .red, duration: 0.6, at: landing)
                run(.move(to: landing, duration: 0.6))
                sprite.run(.sequence([.scale(to: 1.15, duration: 0.3), .scale(to: 1, duration: 0.3)]))
            case 2 where stateTimer <= 0:
                mechanicState = 0; stateTimer = 0.9; chase.speed = type.stats.speed
                playAttackAnimation(); onAreaAttack?(position, 110 * k, scaled(40), nil, .red)
            default: break
            }

        case .cleaver:
            // Вблизи (ближе 110 px) — круговой взмах тесаком: метка 0,6 с → r125, 20 урона; откат 3 с (specialTimer).
            // На средней дистанции — рывок по стрелке, как у громилы, но короче: замах 1 с → 600 px/s × 0,35 с,
            // один удар 30; откат 5 с — свой таймер (summonTimer: мясник не призывает), stateTimer — длительность
            // замаха и рывка (общий таймер сбрасывался взмахом, и рывок после каждого взмаха был готов сразу)
            summonTimer -= dt
            switch mechanicState {
            case 0 where specialTimer <= 0 && distance < 110 * k:
                mechanicState = 3; stateTimer = 0.6; chase.speed = 0
                showTelegraph(radius: 125 * k, color: .red, duration: 0.6)
            case 0 where summonTimer <= 0 && distance > 140 * k && distance < 330 * k:
                mechanicState = 1; stateTimer = 1.0; chase.speed = 0
                playSkillPrepare(1.0)
                showChargeArrow(length: 600 * k * 0.35, duration: 1.0)
                aimTelegraph(dx: dx, dy: dy)
            case 1 where stateTimer > 0:
                aimTelegraph(dx: dx, dy: dy)
            case 1:
                mechanicState = 2; stateTimer = 0.35
                playCue("charge", volume: 0.6)
                hitThisCharge = false
                playSkillCast(duration: 0.35)
                chargeDirection = CGVector(dx: dx / max(distance, 1), dy: dy / max(distance, 1))
            case 2:
                physicsBody?.velocity = CGVector(dx: chargeDirection.dx * 600 * k, dy: chargeDirection.dy * 600 * k)
                if distance < type.stats.height * 0.5, !hitThisCharge {
                    hitThisCharge = true
                    target.takeDamage(scaled(30), by: .boss(type.rawValue))
                }
                if stateTimer <= 0 { mechanicState = 0; summonTimer = 5; chase.speed = type.stats.speed }
            case 3 where stateTimer <= 0:
                mechanicState = 0; specialTimer = 3; chase.speed = type.stats.speed
                playAttackAnimation(); onAreaAttack?(position, 125 * k, scaled(20), nil, .red)
            default: break
            }

        case .pack_release:
            // Раз в 5 с выпускает 2 крыс (сцена держит живых не больше 8); при 66% и 33% здоровья — стая из 6.
            // Крысы перехватывают автоприцел: при 3 раз в 4 с и 12 живых короля на 15-й волне убивали 86 с (замер)
            // Стая — после замаха 0,8 с (кадры подготовки и круг), пара крыс — с замахом за 0,5 с, ритм прежний
            summonTimer -= dt
            let fraction = CGFloat(hp) / CGFloat(maxHP)
            if pendingSummon == 0, let next = thresholdsLeft.first, fraction <= next {
                thresholdsLeft.removeFirst()
                pendingSummon = 6
                stateTimer = 0.8
                playSkillPrepare(0.8)
                showTelegraph(radius: 120 * k, color: SKColor(red: 0.6, green: 0.45, blue: 0.35, alpha: 1), duration: 0.8)
            } else if pendingSummon > 0 {
                if stateTimer <= 0 {
                    summonTimer = 5
                    skillLeadShown = false
                    playSkillCast(); onSummon?(summon(0), pendingSummon)
                    pendingSummon = 0
                }
            } else {
                if !skillLeadShown, summonTimer <= 0.5 {
                    skillLeadShown = true
                    playSkillPrepare(max(0.05, summonTimer))
                }
                if summonTimer <= 0 {
                    summonTimer = 5
                    skillLeadShown = false
                    playSkillCast(); onSummon?(summon(0), type.stats.summons?.count ?? 2)
                }
            }

        case .shield_shout:
            updateShieldShout(dt: dt, distance: distance)

        case .wisp_caster:
            updateWispCaster(dt: dt, distance: distance, target: target)
        }
    }

    // MARK: Матка, которая не подпускает

    /// Герой ближе — отскок (дальше, чем достаёт короткое оружие ближнего боя: успевает раньше удара)
    static let kiteDodgeRange: CGFloat = 190
    static let kiteDodgeCooldown: TimeInterval = 4.5

    /// Рой — раз в `summons.interval`, как у `brood`. Отходит сама (`keepDistance`, скорость ниже геройской — догнать
    /// можно). Герой подошёл вплотную — отскок вбок-назад на ~230, откат 4,5 с: пока он идёт, её можно бить.
    /// Очередь: замах 0,8 с со стрелкой, потом три выстрела подряд (раненая наполовину — пять), каждый — туда, где герой
    /// сейчас: уходят бегом вбок. Пока целится и стреляет, стоит и не отскакивает — второе окно для удара
    private func updateBroodKite(dt: TimeInterval, dx: CGFloat, dy: CGFloat, distance: CGFloat) {
        blinkCooldown -= dt
        summonTimer -= dt
        // Погоня не разворачивает того, кто отходит, — а смотреть надо на героя
        if abs(dx) > 1 { sprite.xScale = dx > 0 ? abs(sprite.xScale) : -abs(sprite.xScale) }

        switch mechanicState {
        case 0 where blinkCooldown <= 0 && distance < Self.kiteDodgeRange:
            mechanicState = 3; stateTimer = 0.3
            blinkCooldown = Self.kiteDodgeCooldown
            if skillLeadShown { skillLeadShown = false; summonTimer = max(summonTimer, 0.6); stopSkillAnimation() }
            let side: CGFloat = Bool.random() ? 1 : -1
            chargeDirection = kiteDirection(dx: dx, dy: dy, angles: [40, -40, 0, 75, -75, 115, -115].map { $0 * side }, steps: [110, 230])
            playCue("charge", volume: 0.5)
        case 0 where specialTimer <= 0 && distance < 480 && !skillLeadShown:
            mechanicState = 1; stateTimer = 0.8; chase.speed = 0
            playSkillPrepare(0.8)
            showChargeArrow(length: 260, duration: 0.8)
            aimTelegraph(dx: dx, dy: dy)
        case 0:
            // Отходит в обход препятствий (погоня пятится по прямой и упиралась бы в поленницу); курс — раз в 0,2 с
            if distance < chase.retreatDistance {
                if stateTimer <= 0 {
                    stateTimer = 0.2
                    chargeDirection = kiteDirection(dx: dx, dy: dy, angles: [0, 40, -40, 80, -80], steps: [40, 80])
                }
                physicsBody?.velocity = CGVector(dx: chargeDirection.dx * chase.speed, dy: chargeDirection.dy * chase.speed)
            }
            // Роды — на ходу: за 0,6 с брюшко вздувается
            if !skillLeadShown, summonTimer <= 0.6 {
                skillLeadShown = true
                playSkillPrepare(max(0.05, summonTimer))
            }
            if summonTimer <= 0 {
                summonTimer = type.stats.summons?.interval ?? 2.5
                skillLeadShown = false
                stopSkillAnimation()
                onSummon?(summon(0), type.stats.summons?.count ?? 3)
            }
        case 1 where stateTimer > 0:
            aimTelegraph(dx: dx, dy: dy)
        case 1:
            mechanicState = 2; stateTimer = 0
            pendingSummon = hp * 2 <= maxHP ? 5 : 3  // осталось выстрелов в очереди
        case 2 where stateTimer <= 0:
            if pendingSummon > 0 {
                pendingSummon -= 1
                stateTimer = 0.2
                playSkillCast(duration: 0.2)
                onShoot?(position, scaled(15), 440 * k)
            } else {
                mechanicState = 0; specialTimer = 3.5; chase.speed = type.stats.speed
                stopSkillAnimation()
            }
        case 3:
            physicsBody?.velocity = CGVector(dx: chargeDirection.dx * 580 * k, dy: chargeDirection.dy * 580 * k)
            if Int(stateTimer / 0.08) != Int((stateTimer + dt) / 0.08) { leaveAfterimage() }
            if stateTimer <= 0 { mechanicState = 0 }
        default: break
        }
    }

    /// Куда уходить: первый из углов (градусы от направления «прочь от героя»), где на расстояниях `steps` свободно
    private func kiteDirection(dx: CGFloat, dy: CGFloat, angles degrees: [CGFloat], steps: [CGFloat]) -> CGVector {
        let away = atan2(-dy, -dx)
        let angles = degrees.map { away + $0 * .pi / 180 }
        let free = angles.first { angle in
            guard let world = scene?.physicsWorld else { return true }
            return steps.allSatisfy { step in
                NavField.isFree(CGPoint(x: position.x + cos(angle) * step, y: position.y + sin(angle) * step),
                                radius: bodyRadius, world: world)
            }
        } ?? angles[0]
        return CGVector(dx: cos(free), dy: sin(free))
    }

    /// Тающий след отскока
    private func leaveAfterimage() {
        guard let parent, let texture = sprite.texture else { return }
        let ghost = SKSpriteNode(texture: texture, size: sprite.size)
        ghost.anchorPoint = sprite.anchorPoint
        ghost.xScale = sprite.xScale
        ghost.yScale = sprite.yScale
        ghost.position = CGPoint(x: position.x + sprite.position.x, y: position.y + sprite.position.y)
        ghost.zPosition = zPosition - 0.5
        ghost.alpha = 0.4
        parent.addChild(ghost)
        ghost.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
    }

    // MARK: Капитан ОМОНа (2.1)

    /// Щит спереди медленно поворачивается к герою (`FrontShield`, 0,7 рад/с). Мегафон: раз в 7 с — замах 1 с
    /// (кадры навыка, круг), потом 0,6 с крика и 2 щитоносца рядом; на 66% и 33% здоровья — 4. Пока кричит,
    /// щит опущен — окно для стрельбы в лоб. Живых щитоносцев капитана не больше 4 (сцена). Вблизи (ближе
    /// 105 px) — удар щитом: метка 0,5 с, r115, 18 урона и оглушение 0,4 с; откат 3,5 с
    private func updateShieldShout(dt: TimeInterval, distance: CGFloat) {
        guard let target else { return }
        if var shield {
            shield.turn(from: position, toward: target.position, dt: dt)
            self.shield = shield
            shieldArc?.zRotation = shield.angle
        }
        summonTimer -= dt
        let fraction = CGFloat(hp) / CGFloat(maxHP)
        switch mechanicState {
        case 0:
            if let next = thresholdsLeft.first, fraction <= next {
                thresholdsLeft.removeFirst()
                startShout(count: 4)
            } else if summonTimer <= 0 {
                startShout(count: 2)
            } else if specialTimer <= 0, distance < 105 * k {
                mechanicState = 3; stateTimer = 0.5; chase.speed = 0
                showTelegraph(radius: 115 * k, color: .orange, duration: 0.5)
            }
        case 1 where stateTimer <= 0:
            mechanicState = 4; stateTimer = 0.6
            playSkillCast(duration: 0.6)
            playCue("shout", volume: 0.6)
            onSummon?(summon(0), pendingSummon)
            pendingSummon = 0
        case 4 where stateTimer <= 0:
            mechanicState = 0; summonTimer = 7; chase.speed = type.stats.speed
            setShieldLowered(false)
        case 3 where stateTimer <= 0:
            mechanicState = 0; specialTimer = 3.5; chase.speed = type.stats.speed
            playAttackAnimation(); onAreaAttack?(position, 115 * k, scaled(18), (.stun, 0.4), .orange)
        default: break
        }
    }

    private func startShout(count: Int) {
        mechanicState = 1; stateTimer = 1.0; chase.speed = 0
        pendingSummon = count
        setShieldLowered(true)
        playSkillPrepare(1.0)
        showTelegraph(radius: 130 * k, color: .purple, duration: 1.0, style: type.def.telegraphShout)
    }

    /// Опущенный щит — сектор на земле гаснет
    private func setShieldLowered(_ lowered: Bool) {
        shield?.isLowered = lowered
        shieldArc?.run(.fadeAlpha(to: lowered ? 0.15 : 1, duration: 0.2))
    }

    // MARK: Болотная ведьма (2.1)

    /// Цвет метки ядовитой лужи механики wisp_caster
    static let puddleGreen = SKColor(red: 0.45, green: 0.85, blue: 0.25, alpha: 1)

    /// Держится поодаль (`chase.retreatDistance`). Огоньки: раз в 3,2 с, если герой ближе 700, — два огонька-
    /// самонаводки (сцена: летят медленнее героя и поворачивают не круче 1,6 рад/с, живут 4 с — уходят бегом
    /// вбок или рывком). Лужа: раз в 7 с — замах 0,9 с (кадры навыка, метка под героем), потом ядовитая лужа
    /// на отмеченном месте. Телепорт раз в 5 с и когда герой ближе 100: исчезает в тумане, оставляя лужу, и выходит
    /// в 130–190 от героя на открытом месте (точку выбирает сцена); в переносе неуязвима
    private func updateWispCaster(dt: TimeInterval, distance: CGFloat, target: PlayerEntity) {
        guard !isBlinking else {
            physicsBody?.velocity = .zero
            return
        }
        blinkCooldown -= dt
        summonTimer -= dt
        // Переносится раз в 5 с (не посреди замаха лужи) и сразу, если герой подошёл вплотную: сцена выбирает
        // место, откуда линия до героя свободна от врагов, — иначе её заслоняла орда (замер: 0 урона за 89 с)
        if blinkCooldown <= 0, distance < 100 || mechanicState == 0 {
            if let point = onTeleport?(self) {
                blink(to: point)
                return
            }
            blinkCooldown = 1
        }
        if mechanicState == 0, summonTimer <= 0, distance < 700 {
            summonTimer = 3.2
            playAttackAnimation()
            onWisps?(position, 2, scaled(10))
        }
        switch mechanicState {
        case 0 where specialTimer <= 0 && distance < 650:
            mechanicState = 1; stateTimer = 0.9; chase.speed = 0
            playSkillPrepare(0.9)
            chargeDirection = CGVector(dx: target.position.x, dy: target.position.y)
            showTelegraph(radius: Self.puddleRadius, color: Self.puddleGreen, duration: 0.9, at: target.position,
                          tint: Self.puddleGreen)
        case 1 where stateTimer <= 0:
            mechanicState = 0; specialTimer = 7; chase.speed = type.stats.speed
            playSkillCast()
            onPuddle?(CGPoint(x: chargeDirection.dx, y: chargeDirection.dy), scaled(4))
        default: break
        }
    }

    static var puddleRadius: CGFloat { 62 * EnemyType.worldScale }

    private func blink(to point: CGPoint) {
        isBlinking = true
        blinkCooldown = 5
        if mechanicState == 1 {
            // Замах лужи прерван
            mechanicState = 0
            specialTimer = 2
            chase.speed = type.stats.speed
            telegraph?.removeFromParent()
            stopSkillAnimation()
        }
        onPuddle?(position, scaled(4))
        playCue("vanish", volume: 0.5)
        mistBurst(at: position)
        physicsBody?.velocity = .zero
        sprite.run(.fadeOut(withDuration: 0.2))
        run(.sequence([
            .wait(forDuration: 0.25),
            .run { [weak self] in
                guard let self else { return }
                self.position = point
                self.mistBurst(at: point)
                self.sprite.run(.fadeIn(withDuration: 0.25))
            },
            .wait(forDuration: 0.25),
            .run { [weak self] in self?.isBlinking = false },
        ]), withKey: "blink")
    }

    private func mistBurst(at point: CGPoint) {
        guard let parent, let def = type.def.mist else { return }
        if let mist = VFX.play(def.effect, anim: "burst", at: point, extent: type.stats.height * 1.2, in: parent),
           let tint = def.tint?.color {
            mist.color = tint
            mist.colorBlendFactor = 0.6
        }
    }

    /// Фаза механики phase: вход и выход — вспышка тумана (`mist` в пакете, ряд burst),
    /// пока в фазе — вокруг кружат струйки (ряд loop)
    private func phaseMist(on: Bool) {
        playCue("vanish", volume: 0.6)
        let height = type.stats.height
        let def = type.def.mist
        if let parent, let def, let burst = VFX.play(def.effect, anim: "burst", at: position, extent: height * 1.3, in: parent),
           let tint = def.tint?.color {
            burst.color = tint
            burst.colorBlendFactor = 0.6
        }
        childNode(withName: "phaseMist")?.removeFromParent()
        guard on, let def, let mist = VFX.looping(def.effect, anim: "loop", extent: height * 1.1) else { return }
        if let tint = def.tint?.color {
            mist.color = tint
            mist.colorBlendFactor = 0.6
        }
        mist.name = "phaseMist"
        mist.zPosition = sprite.zPosition + 1
        mist.alpha = 0
        mist.run(.fadeAlpha(to: 0.8, duration: 0.3))
        addChild(mist)
    }

    private func showChargeArrow(length: CGFloat, duration: TimeInterval) {
        guard let parent else { return }
        telegraph?.removeFromParent()
        let mark = Telegraph.arrow(style: type.telegraphStyle(arrow: true), length: length, duration: duration, color: .red)
        Haptics.tick()
        mark.zPosition = GameConfig.Z.props + 1
        parent.addChild(mark)
        telegraph = mark
    }

    /// Стрелка у ног босса, остриём к цели
    private func aimTelegraph(dx: CGFloat, dy: CGFloat) {
        guard let telegraph, telegraph.parent != nil else { return }
        telegraph.position = CGPoint(x: position.x, y: position.y - type.stats.height * 0.3)
        telegraph.zRotation = atan2(dy, dx) - .pi / 2
    }

    private func scaled(_ damage: CGFloat) -> Int { Int((damage * waveMod).rounded()) }

    /// Метка-предупреждение на земле (`Telegraph`): рисованная метка босса во весь радиус удара,
    /// светящаяся копия растёт до края к моменту удара
    private func showTelegraph(radius: CGFloat, color: SKColor, duration: TimeInterval, at point: CGPoint? = nil,
                               style: String? = nil, tint: SKColor? = nil) {
        guard let parent else { return }
        telegraph?.removeFromParent()
        let mark = Telegraph.make(style: style ?? type.telegraphStyle(arrow: false), radius: radius, duration: duration,
                                  color: color, tint: tint)
        Haptics.tick()
        mark.position = point ?? position
        mark.zPosition = GameConfig.Z.props + 1
        parent.addChild(mark)
        telegraph = mark
    }
}
