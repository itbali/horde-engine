# Переименования 20.12.2026: движок без «zombie»

Движок вырос из зомби-игры (первая игра на движке) и до 20.12.2026 называл врагов, механики боссов, папки
картинок и модуль по ней. Здесь — карта старых имён на новые, чтобы игра на движке могла переехать: код
(Swift), данные пакета (`content/*.json`), папки и файлы оформления, имя модуля. Поведение не менялось:
слепки чисел (`Tests/Fixtures`) поменялись только по этой же карте.

Как переехать игре: обновить подмодуль `engine/`, затем применить разделы ниже к своему пакету
(`skins/<id>/` или `assets/`), своим тестам и `project.yml` — и прогнать тесты пакета (`PackTests`).

## A. Типы, файлы и имена в Swift

| было | стало |
|---|---|
| `ZombieEntity` | `EnemyEntity` |
| `ZombieType` | `EnemyType` |
| `ZombieAnimatorComponent` (`ZombieAnimator.swift`) | `EnemyAnimatorComponent` (`EnemyAnimator.swift`) |
| `ZombieEmerge` | `EnemyEmerge` |
| `ZombieElement` | `EnemyElement` |
| `ZombieAttacks` | `EnemyAttacks` |
| папка `Sources/Entities/Zombies` | `Sources/Entities/Enemies` |
| `Bestiary.Entry.zombie(_:)` | `Bestiary.Entry.enemy(_:)` |
| `GameConfig.Z.zombies`, `GameConfig.Physics.zombie` | `GameConfig.Z.enemies`, `GameConfig.Physics.enemy` |
| `ItemGenerator.zombieDrop`, `zombieDropChance` | `enemyDrop`, `enemyDropChance` |
| `ProgressionData.zombieKills` | `enemyKills` (ключ JSON в сохранении прежний — `"zombieKills"`) |
| `WeeklyTasks.Kind.killZombies` | `.killEnemies` (raw-значение прежнее — `"killZombies"`, оно же `kind` в `rules.json`) |
| `Sandbox.zombies`, вкладка DEV-панели `.zombies` («ZOMBIES») | `Sandbox.enemies`, `.enemies` («ENEMIES») |
| `GameScene`: `zombies`, `zombieAttacks`, `spawnGoldenZombie`, `goldenZombieKilled`, `devSpawnZombie(s)`, `devClearZombies` | `enemies`, `enemyAttacks`, `spawnGoldenEnemy`, `goldenEnemyKilled`, `devSpawnEnemy(ies)`, `devClearEnemies` |
| `WaveSystem`: `update(…aliveZombies:…)`, `extraZombie`, `spawnZombie` | `aliveEnemies:`, `extraEnemy`, `spawnEnemy` |
| `GameScene`: `witchPuddles`, `witchPuddle`, `witchWisps`, `witchBlinkPoint(for witch:)` | `poisonPuddles`, `poisonPuddle`, `homingWisps`, `blinkPoint(for caster:)` |
| `BossEntity`: `updateWitch`, `updateCaptain`, `witchPuddleRadius`, `captainShieldTurnRate` | `updateWispCaster`, `updateShieldShout`, `puddleRadius`, `shieldTurnRate` |

Тесты движка: `ZombieAttacksTests` → `EnemyAttacksTests`, `NewZombiesTests` → `NewEnemiesTests`,
`ZombiePackIDs.swift` → `BasePackIDs.swift` (игре, которая берёт тесты движка по путям, — поправить
`project.yml`); слепки базового пакета `Tests/Fixtures/zombie_*` → `base_*` (`GoldenFixtures.prefix = "base"`).
В слепке правил подпись поля `zombieKills=` стала `enemyKills=` (печать полей сохранения по именам Swift).

## B. Механики боссов (`bosses.json` → `mechanic`)

Названия по поведению вместо имён боссов первой игры. Старые имена пакет больше не читает: заменить в
`bosses.json` значение поля `mechanic` (ids боссов, `sprite`, стили меток и прочее не меняются).

| было | стало | что делает |
|---|---|---|
| `brute` | `charge` | замах и рывок по стрелке |
| `abomination` | `leap_summon` | прыжок на метку и подкрепление |
| `construct` | `gunner` | огонь очередями и лазер по метке |
| `crystal_golem` | `pulse` | кристальный импульс по площади с замедлением |
| `hive_mother` | `brood` | стоит на месте и рожает `summons` |
| `horde_master` | `horde_call` | зовёт орду на порогах здоровья |
| `inferno` | `fire_nova` | заряжается и взрывается кольцом огня |
| `plaguebringer` | `poison_wave` | ядовитая волна каждые три секунды |
| `spectral` | `phase` | исчезает: неуязвим и быстрее в фазе |
| `omega` | `shooter_slam` | стреляет издали, вблизи бьёт оземь |
| `butcher` | `cleaver` | мини: рывок и взмах вокруг себя |
| `rat_king` | `pack_release` | мини: выпускает стаю, на порогах — целую |
| `captain` | `shield_shout` | мини: за щитом, зовёт подмогу в мегафон |
| `witch` | `wisp_caster` | мини: огоньки-самонаводки, ядовитая лужа, телепорт |

Остались прежними (это данные пакета, а не имена движка): стили меток `telegraph` (`effects/telegraph_<стиль>`,
по умолчанию — id босса), стили выхода и смерти (`emerge`, `death`), виды `special`/`onDeath` врагов.
Эффект `effects/spectral_mist` (его зовут по имени стили выхода `spirit` и `swamp`) тоже не переименован: «spectral» —
общее слово «призрачный», а переименование — перенос папки во всех пакетах ради одного имени. Решение можно
пересмотреть: стили меток пришлось бы назвать явно в каждом боссе (сейчас по умолчанию — id босса).

## C. Папки и файлы оформления

Внутри корня пакета (`assets/` или `skins/<id>/`); содержимое файлов не меняется — только путь.

| было | стало |
|---|---|
| `zombies/<sprite>.webp`, `zombies/<sprite>_<стихия>.webp` | `enemies/<sprite>.webp`, `enemies/<sprite>_<стихия>.webp` |
| `zombies/boss_<sprite>.webp` | `enemies/boss_<sprite>.webp` |
| `characters/zombie_boss_<sprite>[_death\|_skill]/` | `characters/boss_<sprite>[_death\|_skill]/` |
| `characters/zombie_<sprite>[_death\|_fire\|_ice\|_poison]/` | `characters/enemy_<sprite>[…]/` |
| `sfx/zombie_roar_<N>.*` | `sfx/enemy_roar_<N>.*` (и в `enemies.json` → `roars`) |
| `sfx/boss_zombie_roar_<N>.*` | `sfx/boss_roar_<N>.*` (и в `bosses.json` → `roars`) |
| `ui_icons/golden_zombie.webp` | `ui_icons/golden_enemy.webp` (кодом не используется) |

Порядок замены важен: сначала `characters/zombie_boss_`, потом `characters/zombie_`. В Swift: `AssetCategory.zombies` →
`.enemies`; `ZombieAnimatorComponent.frameSet(named:)` → `EnemyAnimatorComponent.frameSet(enemy:)` (папка
`enemy_<имя>`) и `frameSet(boss:)` (папка `boss_<имя>`, без префикса `boss_` в аргументе).

Перенос пакета одной командой (bash, из корня пакета; `git mv` сохраняет историю):

```sh
[ -d zombies ] && git mv zombies enemies
for d in characters/zombie_boss_*; do [ -e "$d" ] && git mv "$d" "characters/boss_${d#characters/zombie_boss_}"; done
for d in characters/zombie_*; do [ -e "$d" ] && git mv "$d" "characters/enemy_${d#characters/zombie_}"; done
for f in sfx/boss_zombie_roar_*; do [ -e "$f" ] && git mv "$f" "sfx/boss_roar_${f#sfx/boss_zombie_roar_}"; done
for f in sfx/zombie_roar_*; do [ -e "$f" ] && git mv "$f" "sfx/enemy_roar_${f#sfx/zombie_roar_}"; done
[ -e ui_icons/golden_zombie.webp ] && git mv ui_icons/golden_zombie.webp ui_icons/golden_enemy.webp
```

### Звуки

`SFXManager.Sound` — только общие звуки движка (`shot*`, `explosion`, `pickup_*`, `hurt`, `levelup`, `boss_death`,
`boss_roar`, `reload`, `ability`, `shot`). Убраны случаи, которые были содержимым первой игры: рыки
`zombie_roar_1…5` и `boss_zombie_roar_1…2`, смерти `boss_death_<босс>` десяти её боссов, атаки
`boss_attack_<босс>_<атака>` (12 имён). Пакет называет такие звуки по имени файла (`sfx/<имя>`), а движок читает
их заранее по `GameContent.soundNames` (все имена из данных и `boss_death_<sprite>` каждого босса), как раньше
случаи списка, — не посреди боя.

Следствие: имя звука без файла пакет больше не примет (раньше имя из списка проходило проверку, даже если
файла не было, и играл запасной звук). Так было со всеми `boss_attack_*` — файлов не было ни в одной игре.
Их убрали из данных так, чтобы звучало то же самое: `area.sound` → `"explosion"` (тот же общий взрыв той же
громкости; без поля взрыв тише), в `special.sound`, `onDeath.split.sound`, `shot.sound`, `summonStyle.sound`,
`sounds.<событие>` — поле убрано (там и было «тишина» или тот же запасной). Когда появятся настоящие файлы
атак — положить в `sfx/` и назвать в этих полях.

## D. Имя модуля

`PRODUCT_MODULE_NAME: ZombieMobile` → `HordeEngine` (движок, игры — в настройках своей цели; имя цели,
bundle id и имя приложения игры не меняются). В тестах `@testable import ZombieMobile` → `@testable import
HordeEngine`, `ZombieMobile.Collection` → `HordeEngine.Collection`. Сохранения от имени модуля не зависят
(JSON и ключи UserDefaults, без архивов классов).

## E. Что осталось со словом «zombie» и почему

Проверка: `grep -rni zombie Sources scripts project.yml` в движке находит только это.

| где | что | почему |
|---|---|---|
| `Sources/Core/ProgressionStore.swift` | `case enemyKills = "zombieKills"` | ключ JSON в сохранении игроков (`zs_ios_progression`) |
| `Sources/Core/Meta.swift` | `case killEnemies = "killZombies"` | raw-значение — ключ прогресса недельного задания в сохранении и `kind` в `rules.json` пакетов |
| `scripts/i18n/neutral_keys_20261220.py` | старые английские строки | разовая миграция ключей перевода (уже применена): старые строки — её вход |

Тест `EngineNamesTests.testNoFirstGameNamesInSources` падает, если в `Sources` появится «zombie» вне этих двух
строк кода (сверка точная: строка без отступа и файл), и если исключение больше не встречается.

Не «zombie» по букве, но тоже наследие первой игры и не меняется: ключи UserDefaults `zs_*` и `ads_state`,
templateId предметов, id сетов, классов, специализаций, апгрейдов, навыков, врагов и боссов (это данные пакета).
Окно переезда 2.0.1 → 2.1 (`LegacyNotice`) теперь включается только пакетом: `skin.json` →
`"legacyNotice": {"enabled": true}` (у зомби-игры включено и проверено её тестом; у базы и других игр — нет:
при запуске ничего не проверяется и отметка `zs_v21_notice_done` не пишется).

Вне проверки (не код движка): ключи сохранения в тестах совместимости (`zs_*`, `zombieKills`), `killZombies` в
`rules.json` демо и в слепке правил, журнал решений в README. Тексты базы о зомби ушли вместе с пакетом первой
игры (шаг F); `NeutralKeysTests` проверяет, что в таблицах `assets/i18n` слова больше нет.

## F. Базовый пакет — демо-игра (20.12.2026)

Данные первой игры в `assets/content/` заменены маленькой демо-игрой «Slime Siege» (README движка): у игр на движке
свои пакеты, и тесты движка больше не знают ни одного id первой игры — выбирают содержимое по блокам
(`Tests/BasePackIDs.swift`). Заглушки переименованы по той же схеме, что содержимое; карта для тех, кто брал
файлы из базы движка:

| было (первая игра) | стало (демо) |
|---|---|
| враги `walker`, `runner`, `screamer`, `spitter`, `swarm`, `tank`, `exploder`, `ghost`, `armored`, `construct`, `crystal`, `inferno`, `radiocative`, `rat`, `leaper`, `riot`, `burrower`, `splitter`, `necromancer`, `frost` | `slime`, `quickling`, `howler`, `spore`, `mite`, `boulder`, `bomb_beetle`, `wisp`, `shellback`, `lobber`, `prism`, `emberling`, `bog_toad`, `pup`, `hopper`, `shield_crab`, `mole`, `jelly`, `mender`, `icicle` |
| боссы `brute`, `abomination`, `construct`, `crystal_golem`, `hive_mother`, `horde_master`, `inferno`, `plaguebringer`, `spectral`, `omega`; мини `butcher`, `rat_king`, `captain`, `witch` | `ram_golem`, `thorn_beast`, `clockwork`, `prism_golem`, `slime_queen`, `beetle_lord`, `magma_golem`, `toadstool`, `mirage`, `storm_titan`; `bramble_knight`, `den_mother`, `shield_warden`, `marsh_sage` |
| классы `soldier`, `engineer`, `experimenter`; развилки `assault`, `marksman`, `juggernaut`, `vanguard`, `demolisher`, `executioner`, `gunsmith`, `toxicologist`, `mutant`, `plaguebearer`, `alchemist`, `adrenaline`, `symbiote` | `knight`, `tinker`, `herbalist`; `charger`, `duelist`, `bulwark`, `trailblazer`, `breaker`, `finisher`, `artificer`, `venomist`, `wildheart`, `sporebearer`, `distiller`, `quickstep`, `barkskin` (`mechanic`, `fortifier`, `trapper`, `overclocker`, `bastion` — те же) |
| эффекты `boss_bolt_construct`, `boss_bolt_omega`, `shockwave_blood` | `bolt_amber`, `bolt_violet`, `shockwave_red` |
| метки `telegraph_brute`, `_abomination`, `_construct`, `_crystal_golem`, `_inferno`, `_omega` | `telegraph_arrow`, `_ring`, `_target`, `_prism`, `_ember`, `_storm` |

`effects/telegraph_horde_master` из движка удалён: Timber Fury зовёт этот стиль (`shout` у бобра) и брала его `meta.json`
из движка — теперь он лежит в её пакете рядом с картинкой. Стволы, вещи, биомы и предметы карт первой игры из базы
удалены (у демо — свои).

