# Скины — та же игра в другом оформлении

Движок игры (волны, враги, боссы, оружие, баланс, лут, сохранения, задания) не знает, как он выглядит и
звучит. Всё оформление он берёт через слой скина (`Sources/Skin/Skin.swift` + `Sources/Core/AssetStore.swift`):
файлы — по логическим именам, шрифты — `Skin.font` / `Skin.boldFont`, серые интерфейса — `Skin.ink(…)`,
именованные цвета — `Skin.color("ключ", базовый)`, заставка — `Skin.current.loading`.

Скин — папка `skins/<id>/`, повторяющая структуру `assets/`. Кладётся **только то, что меняется**:
каждый файл ищется сначала в скине, потом в `assets/`. Базовое оформление — сам `assets/`
(заглушки демо-игры движка «Slime Siege»), скин `base`.

## Что можно заменить

| что | куда положить | заметки |
|---|---|---|
| любая картинка | тот же путь, что в `assets/`: `enemies/slime.webp`, `main_menu/background.webp`, `hud/health_bar.webp` | размеры лучше сохранить: вёрстка меню и HUD замерена по картинкам 2.0.1 |
| анимации персонажей, эффектов, декора | `characters/<набор>/`, `effects/<набор>/` — кадры + `meta.json` | кладите набор целиком: недостающий кадр возьмётся из базы и смешается с новыми |
| звук | `sfx/<имя>.wav` или `.mp3` (имена — `SFXManager.Sound`) | формат можно сменить: `shot.mp3` → `shot.wav` |
| музыка | `music/menu_theme.mp3`, `main_game_theme.mp3`, `boss_theme.mp3` | рядом с треком можно положить слои `<трек>_tense.mp3` и `<трек>_peak.mp3` — раздел «Музыка по накалу боя» |
| комиксы | `story/story.json` + `story/<картинка>.webp` | раздел «Комиксы» ниже |
| заставка | `cover.webp` (или другое имя в `skin.json` → `loading.cover`) | |
| название и надписи | `i18n/<язык>.json` — только меняемые строки | ключ — английский текст из кода; `en.json` меняет английские строки |
| шрифты, цвета, параметры заставки | `skin.json` | см. ниже |

Название игры на главном экране нарисовано на `main_menu/background.webp` (и `_ipad`) — заменяется картинкой.
Живой фон меню — `main_menu/panel_life.json`: `{"phone": {"imageSize": [w, h], "lights": [{"x", "y",
"color": [r,g,b], "blink": "alarm|alarm_double|breathe|breathe_wink|flicker", "size"}], "screens": [{"x", "y", "width",
"height"}], "windowFlash": {"texture": "window_flash", "color": [r,g,b]}}, "pad": …}` (точки — пиксели картинки от
верхнего левого угла): огоньки, экраны-терминалы (мерцание, строка развёртки, курсор) и молнии за окном (маска
`main_menu/<texture>` во весь фон). Без файла (или без стороны `phone`/`pad`) — ничего; у базы — огоньки под
картинку меню первой игры на движке (`assets/main_menu/panel_life.json`).

## skin.json

Любое поле можно опустить — останется базовое значение.

```json
{
  "name": "Night",
  "fonts": {
    "regular": "Ark-Pixel-10px-Prop-latin-Regular",
    "bold": "Ark-Pixel-10px-Prop-latin-Regular",
    "files": ["fonts/ark-pixel-10px-proportional-latin.ttf"]
  },
  "palette": {
    "ink": "#E4F1FF",
    "shadow": "#06101F",
    "accent": "#7FE3FF",
    "colors": { "dialog.gold": "#7FE3FF" }
  },
  "loading": { "cover": "cover", "background": "#06101F", "minDuration": 1.6, "showTips": true }
}
```

- **fonts** — PostScript-имена. Свой шрифт: файл в папке скина и путь в `files`, он регистрируется при запуске
  (лицензию шрифта кладите рядом — папка `fonts/` проверкой файлов не считается).
  Шрифт обязан содержать буквы всех языков игры (en, ru, es, de, pt) — иначе SpriteKit молча подставит
  системный; это проверяет `SkinTests.testSkinFontsExist`. Ширина букв влияет на переносы: после смены
  шрифта прогоните тесты с этим скином (ниже). Они это ловят: с широким `Verdana-Bold` падает
  `DevPanelTests.testEveryTabFits` (надписи DEV-панели ужимаются до 7,5–8,5 pt при минимуме 9).
- **palette.ink / shadow** — концы шкалы серых интерфейса: `Skin.ink(0.7)` = 70% пути от `shadow` к `ink`.
  У базы это белый и чёрный.
- **palette.accent** — акцент (совет на заставке).
- **palette.colors** — именованные цвета кода. Сейчас: `dialog.green|blue|red|gold` (окна забега),
  `hud.green|orange|gold`, `armory.red|green|purple|selector`, `world.stain` (пятно на земле после смерти врага),
  `menu.caption|armory|best` (подписи кнопок главного меню и строка рекорда), `inventory.panel` (фон под манекеном), `chain.glow|core` (дуга цепного удара между врагами).
  Чтобы отдать скину ещё цвет — обернуть литерал в коде `Skin.color("новый.ключ", SKColor(…))` и дописать ключ сюда; базовая игра от этого не меняется.
- **damageNumbers** — цифры урона над врагами, например
  `{"color": "#FF9E1C", "outline": "#290D05", "size": 18, "critColor": "#FFFFFF", "critOutline": "#5C0505", "critSize": 20,
  "critIcon": "crit_star", "critStar": "#F23321"}`. `color` и `outline` — цифры и обводка обычного урона; крит — число
  (`critColor`, `critOutline`) внутри звезды. Звезда — картинка `ui_icons/crit_star.webp` (другое имя — в `critIcon`; квадрат от
  96×96, середина спокойная и заметно темнее или светлее числа: оно занимает до 72% ширины); нет картинки — звезду рисует движок
  цветом `critStar`.
  Размеры — от 10 до 40 в точках мира, на экране они вдвое мельче (камера отдалена): 18 — это около 9. Звезда растёт
  вместе с числом, после четырёх цифр ужимается само число. «Крупный текст» в настройках увеличивает всё в 1,2 раза.
- **loading** — обложка, фон, минимальное время показа, показывать ли совет, `tips` — советы (ключи перевода; пусто —
  без совета). Скин берёт всё, чего не задал, из `assets/skin.json` базы (у базы — 15 советов демо-игры).

## Сборка со скином

```bash
# отладка: любой скин из skins/ на лету (в Debug-сборку копируются все)
xcrun simctl launch <устройство> dev.hordeengine.HordeEngine -skin night -demoMute

# сборка игры в другом оформлении: в Release попадает только выбранный скин
xcodebuild … GAME_SKIN=night PRODUCT_BUNDLE_IDENTIFIER=<свой id> APP_DISPLAY_NAME="<своё имя>"

# проверка скина: весь набор модульных тестов под ним (вёрстка, читаемость текста, файлы скина)
xcodebuild test -scheme HordeEngine -only-testing:HordeEngineTests GAME_SKIN=night -destination …
```

Иконка приложения (`Resources/Assets.xcassets/AppIcon`) пока одна на все сборки — для отдельной игры
заведите свой набор иконок и `ASSETCATALOG_COMPILER_APPICON_NAME`.

`SkinTests` ловят типичные ошибки скина: файл с именем, которого нет в `assets/` (движок его не запросит),
строку перевода с несуществующим ключом, шрифт без кириллицы или латиницы с диакритикой, битый `skin.json`.

## Другая игра на том же движке

Скин со своим `content/` — уже не перекраска, а другая игра: свои враги, боссы и оружие из блоков движка
(`assets/content/README.md`). Пример — Timber Fury: отдельный репозиторий с движком-подмодулем, лесоруб против
заражённого леса, только ближний бой. Новые картинки, на которые ссылается пакет
(`weapons/axe.webp`, свой зверь), можно класть, даже если в `assets/` таких нет. Свои имена — в `i18n/` пакета.

Сохранения: у отдельной игры свой bundle id — и свои сохранения. При переключении `-skin` в отладке на одном
приложении сохранение общее; чужие id (стволы, враги) игра пропускает.

### Новая игра: чек-лист (по опыту Timber Fury — второй игры на движке)

0. **Заготовка одной командой**: `python3 scripts/kit/new_game.py --dir ~/Projects/<папка> --id <скин>
   --name "<Название>"` — репозиторий с движком-подмодулем, `project.yml`, пакетом-копией демо-игры движка и тестами
   пакета; собирается и запускается сразу. Дальше — по пунктам ниже, переделывая копию.
1. **Отдельный репозиторий**, движок — подмодуль `engine/` (эта ветка). `project.yml` — свой bundle id и
   `APP_DISPLAY_NAME`, `GAME_SKIN: <пакет>`, ресурсы `engine/assets` + `skins/<пакет>`,
   `PRODUCT_MODULE_NAME: HordeEngine` (тесты движка импортируют модуль под этим именем).
2. **Содержимое** `skins/<пакет>/content/` — все файлы, без пропусков (недостающий — ошибка при запуске):
   `enemies`, `bosses`, `weapons`, `biomes`, `skills`, `upgrades` (апгрейды Арсенала и баффы сундука), `classes`
   (классы, перки, развилки), `rules` (волны, боссы по волнам, сложность, монеты, задания, мастерство, дроп,
   стартовые навыки), `items` (вещи и комплекты), `perks` (усиления забега и сочетания), `events` (события между волнами, необязательный) — `assets/content/README.md`.
   Механики — блоки движка (`kind`, `mechanic`, `melee`, `crush`…). Начать можно с копии файла демо-игры: в ней по примеру на каждый блок.
3. **Картинки, которые пакет называет сам**: `enemies/<sprite>` и `enemies/boss_<sprite>`, кадры врагов `characters/enemy_<sprite>[_death]` и боссов `characters/boss_<sprite>[_death|_skill]`,
   `weapons/<icon>`, `effects/<эффект>`, `backgrounds/bg_<биом>`, `obstacles/`, `props/`. Без них падает
   `PackTests.testEveryPackArtExists`.
4. **Что видно в каждой игре и иначе останется заглушкой движка** (переодеть всё — иначе вперемешку):
   герой и классы `characters/hero|<класс>` (+ `_attack` и `_attack_<оружие>` для ближнего боя, к каждому необязательный `…_damage` — тот же замах в крови; у эволюции без своих кадров — замах исходного оружия), `hud/*` (рамки,
   полосы, `doll_mannequin`, `slot_<тип>`), `main_menu/*` + `panel_life.json`, `cover`, иконка приложения,
   `items/<id>` (вещи из `content/items.json`), `ui_icons/<icon>` усилений (`content/perks.json`) и `book|skull|stat_damage`, `skills/` (улучшения), `abilities/`,
   `classes/<класс>_icon` и `spec_<id>` (по значку на развилку), `support/`, `buffs/`, `encounters/<sprite>` и стены с ходами мини-карт (если есть `content/encounters.json`), `companions/<sprite>` (если есть `content/companions.json`), `sfx/` (имена как у движка), музыка `music/`.
5. **Тексты**: ключ — английский текст движка, `i18n/<язык>.json` пакета перекрывает по ключу. Пять языков
   (en, ru, de, es, pt) с одним набором ключей; кроме имён из `content/` переодеть видимые строки движка:
   подписи характеристик (`ItemPower.swift`), приставки качества вещей (`Tempered %@`, `Damaged %@`),
   подсказки загрузки, названия экранов. Поиск остатков: ключи движка без перекрытия, где есть gun,
   ammo, magazine, reload, turret, serum…
6. **Палитра** `skin.json → palette.colors`: `world.stain`, `menu.caption|armory|best`, `armory.selector`,
   `inventory.panel`, `hud.*`, `dialog.gold` — под дерево/магию/неон новой игры.
7. **Тесты в схеме игры**: `PackTests`, `PackSmokeTests` и тесты раскладки движка (`…Fits`, `testSetLinesReadable`,
   `ChoiceCardTests`, `SettingsLayoutTests`) через `selectedTests` — они гоняют экраны на 5 языках с текстами пакета.
   Тесты движка выбирают содержимое по блокам, а не по id (`BasePackIDs.swift` — тоже в таргет): «враг с прыжком»,
   «босс с рывком», «класс удара оземь»; нет у пакета такого блока — тест падает с его названием.
8. **Главное меню** — `main_menu/layout.json` пакета (`MenuLayout.swift`): фон и элементы для телефона и iPad,
   место — доли фона или экрана и сдвиг в точках, `hidden`. Прежде чем рисовать фон меню, снимите карту занятых
   мест: `python3 engine/scripts/menu_zones.py --skin skins/<пакет> --out art/ui/zones` → маска к промпту
   («оставь чёрные места пустой стеной»).
9. **Картинки и музыка через Gemini в браузере** — `scripts/kit/` (запуск из корня игры): `receiver.py` (приёмник),
   `queue.sh art/queue.txt` (очередь картинок, промпты `art/prompts/<имя>.txt`, смена аккаунта на лимите;
   правка по образцу — `SAME_DIFF=0.5`), `gen_music.sh` + `make_music.py` (треки −14 LUFS), `prune_bundle.py`
   (шаг сборки: вырезать врагов, боссов, карты и препятствия демо-игры движка, которых пакет не называет; классы,
   стволы и вещи демо он не знает — их заглушки остаются в бандле). Рука с оружием — `weapons/hold.json`
   (`{"hand": [x, y]}` в долях роста героя), хваты — `weapons/grips.json`. Советы загрузки — `skin.json →
   loading.tips`.
10. **Аналитика** — раздел «Аналитика» ниже: `"analytics": {"enabled": true}` в `skin.json`, Firebase в
   `project.yml` (заготовка `new_game.py` это уже делает) и `GoogleService-Info.plist` из консоли Firebase в
   `Resources/`.
   Окно игрокам прошлой версии (`LegacyNotice`, `"legacyNotice": {"enabled": true}` в `skin.json`) — только у
   первой игры (переезд 2.0.1 → 2.1 в App Store); новой игре его не включать.
11. **Службы платформы** — раздел «Службы платформы» ниже: оценка, «Поделиться», Game Center, напоминание, iCloud —
   поля `skin.json`, entitlements в `project.yml` и записи в App Store Connect.
12. **Проверка глазами**: `-demoMenu`, `-demoArmory weapons|upgrades|skills|class|companions`, `-demoCollection`,
   `-demoRun hero <волна> -demoGod`, `-demoScreen inventory|inventory_hero|inventory_sets|perks|event|evolution|spec|victory`, `-demoZoo`, `-demoChop`,
   `-demoDaily`, `-demoLang <язык>`; `-demoSettings -demoSettingsPage 0…4` — вкладка настроек; `-demoField night,rain` — погода и время суток; `-demoEncounter <id>` — задача, гость или тайник на первой волне; `-demoDungeon <id>` — сразу в мини-карту; `-demoCompanion <id>:<уровень>` — спутник с героем; `-demoComfort colorMarks,bigText,leftHand` —
   крупный текст, знаки у цвета, левая рука; `-demoKeys 3:81,3.4:40` — нажатия клавиш по секундам (коды HID).

## Музыка по накалу боя

Рядом с треком лежат `<трек>_tense.mp3` и `<трек>_peak.mp3` — они играют вместе с ним, а слышны, когда бой накаляется: `tense` —
врагов рядом прибавилось или вышла элита, `peak` — толпа, босс, герой на грани. Слои нарастают за секунду-две и стихают за
несколько секунд; в окнах и в передышке остаётся сам трек. Слоёв нет — трек играет как обычно.

- Длина, темп и начало у всех трёх файлов совпадают (проверяет `MusicMoodTests`): петли крутятся одновременно.
- Есть только готовый трек — `python3 engine/scripts/kit/make_layers.py skins/<id>/music/main_game_theme.mp3` разложит его на низ,
  середину и верх; исходник останется в `art/music/layers_src/`. Настоящие дорожки (ударные, мелодия) звучат лучше.
- Слои ищутся только в папке самого трека: слои базового пакета поверх музыки скина не лягут.
- Сколько врагов — «толпа»: `rules.json` → `music` (`{"crowd": 14, "radius": 700}`).

## Геймпад, клавиатура и удобство

Работают в любой игре без настройки: назначения кнопок — вкладка CONTROLS настроек, крупный текст, знаки у цвета, левая рука и
замедление — COMFORT. Новому окну вести ничего не надо: `FocusNavigator` сам находит `GameButton`; окну, которое накрывает
экран, — протокол `FocusLayer`, своим зонам вместо кнопок — `FocusHost`, кнопке «назад» — `role = .back`, главной — `.main`.
Чтобы магазин показывал «Поддерживает игровые контроллеры», в `project.yml` игры в `info.properties` — `GCSupportsControllerUserInteraction: true`
и `GCSupportedGameControllers: [{ProfileName: ExtendedGamepad}]`.

## Комиксы

Пакет может рассказать историю страницами комикса (`Sources/UI/ComicOverlay.swift`): панели по тапу влетают косыми
кусками, у каждой — плашка подписи, «ПРОПУСТИТЬ» закрывает сразу. Нет `story/story.json` — комиксов нет (так у демо-игры).

```json
{
  "finaleAfter": "<id босса>",
  "scenes": {
    "intro": { "panels": [ { "image": "intro_1", "caption": "English text = translation key" } ] },
    "boss_<id>": { "panels": [ … ] },
    "finale": { "panels": [ … ] }
  }
}
```

- **Сцены**: `intro` — в начале первого забега, `boss_<id>` — при первой встрече с боссом или мини-боссом (id из
  `content/bosses.json`), `finale` — после победы над большим боссом `finaleAfter` (мини-босс не подходит). Каждая показывается один раз
  (UserDefaults, ключ `story_seen`), в задании дня комиксов нет. Нет сцены — игра идёт дальше без неё.
- **Панели**: от 1 до 4 на сцену, порядок — порядок чтения. `image` — файл `story/<image>.webp`, картинка заполняет
  рамку, лишнее срезается: важное держите в середине. `caption` можно опустить; это ключ перевода — строки на
  остальных языках кладутся в `i18n/<язык>.json` пакета (пропуски ловит `scripts/i18n/check.py`).
- **Сборка**: страницы целиком — `art/story/pages/<сцена>.png|jpg` (панели разделены ровными полями цвета бумаги),
  подписи — `art/story/captions.json` (`{"intro": ["…", "…"]}`), затем из корня игры
  `uv run engine/scripts/sprites/build_story.py --pack skins/<пакет> --finale-after <id босса>` — нарежет панели и
  соберёт `story.json`.
- **Отладка**: `-demoStory <сцена>` — показать сцену в начале забега, даже виденную; `-demoNoStory` — без комиксов.

## Аналитика

Движок сам отправляет события игры (`Sources/Core/Telemetry.swift`, список событий — там же):

| событие | когда | параметры |
|---|---|---|
| `screen_view` | открылся экран: menu, armory, collection, records, settings, tasks, game | `screen_name` |
| `run_start` | новый забег («Продолжить» после босса — тот же забег) | `wave`, `class`, `daily`, `weekly` (только в забеге недели), `weapons`, `run_number`, `companion` (если есть) |
| `run_suspend`, `run_resume` | забег отложен из паузы; продолжен из записи (`resumeRun`) | `wave`; `hours` — сколько ждал (у `run_resume`) |
| `perk_tool` | перемешали, убрали или отложили карточку усиления (`perkTools`) | `tool` (reroll, ban, hold), `perk`, `wave` |
| `wave_start` | началась волна; последняя без `run_end` — игру закрыли посреди боя | `wave`, `class`, `daily`, `weekly` |
| `boss_defeated` | убит босс волны | `boss`, `wave` |
| `run_end` | забег кончился, числа за весь забег | `result` (died, quit, restart, daily_won), `start_wave`, `end_wave`, `waves`, `seconds`, `kills`, `coins`, `bosses`, `class`, `daily`, `weekly` |
| `earn_virtual_currency` | монеты за забег | `value` |
| `spend_virtual_currency` | покупка в Арсенале | `value`, `item_name` (id), `item_category` (weapon, upgrade, skill, skill_level, respec) |
| `select_class`, `select_spec` | выбран класс, ветка класса | `class`, `spec`, `tier`, `wave` |
| `review_request` | попросили систему показать окно оценки (показала ли — неизвестно) | `version` |
| `share_open`, `share` | открыто окно «Поделиться»; отправлено | `wave`, `method` (id приложения; у `share`) |
| `unlock_achievement` | заслужено достижение Game Center | `achievement_id` |
| `leaderboards_open` | нажата кнопка таблиц в «Рекордах» или в окне забега недели | |
| `reminder_answer`, `reminder_open` | ответ на окно о напоминаниях; вход в игру по уведомлению | `answer` (allowed, denied, not_now; у `reminder_answer`) |
| `cloud_choice`, `cloud_restore` | выбор из двух сохранений; прогресс взят из облака | `choice` (device, cloud, later); `wave` |

Свойства игрока: `game_pack` (id пакета), `player_class`, `best_wave` (десятками: «30-39»), `runs`.
Удержание (D1/D7/D30), сессии и первый запуск сервис считает сам.

**Включить в игре:**
1. `skin.json`: `"analytics": {"enabled": true}`. Без этого движок ничего не отправляет. У базовой игры
   (Zombie Shooter) своего `skin.json` нет — у неё это ключ `AnalyticsEnabled: true` в `project.yml` → `info`.
2. `project.yml` игры: пакет `https://github.com/firebase/firebase-ios-sdk`, продукт `FirebaseAnalyticsCore`
   (без рекламного идентификатора: запрос ATT не нужен), `OTHER_LDFLAGS: $(inherited) -ObjC`, в `info` —
   `FirebaseAutomaticScreenReportingEnabled: false` (экраны пишет движок; иначе Firebase добавит свои, по
   единственному контроллеру игры). Код приёмника (`TelemetryFirebase.swift`) собирается, только когда пакет подключён.
3. Консоль Firebase → проект → приложение iOS с bundle id игры → `GoogleService-Info.plist` в `Resources/`.
   Без файла игра работает и пишет в лог «Firebase выключен».
4. App Store Connect → «Конфиденциальность приложения»: ответы — по списку данных Firebase Analytics
   (firebase.google.com/docs/ios/app-store-data-collection), сверить перед релизом. Политика приватности игры
   должна упоминать аналитику; для игроков из ЕС — решить, нужен ли экран согласия (сейчас его в игре нет).

**Отладка.** Отладочные сборки, тесты и полигон не отправляют ничего. `-analytics` — отправлять из отладочной
сборки (вместе с `-FIRDebugEnabled` события видны в Firebase → DebugView), `-analyticsLog` — печатать события
в консоль (`log stream --predicate 'eventMessage CONTAINS "[analytics]"'`). Другой сервис (GameAnalytics и т.п.) —
ещё один `TelemetrySink` рядом с `TelemetryFirebase.swift`.

## Службы платформы: оценка, «Поделиться», Game Center, напоминание, iCloud

Каждую службу игра включает в **своём** `skin.json`. Нет поля — службы нет, игра ведёт себя как прежде. От базы
движка эти поля **не наследуются** (в `assets/skin.json` лежит пример демо-игры), в отличие от `loading`.
Код — `Sources/Platform/`.

```json
{
  "review": {"enabled": true},
  "share": {"title": "Beat my wave!", "url": "https://apps.apple.com/app/id0000000000"},
  "gameCenter": {
    "leaderboards": {"bestWave": "…lb.bestWave", "daily": "…lb.daily", "kills": "…lb.kills",
                     "weekly": "…lb.weekly"},
    "achievements": [
      {"id": "…ach.wave10", "when": {"kind": "wave", "value": 10}},
      {"id": "…ach.queen", "when": {"kind": "boss", "value": "queen"}}
    ]
  },
  "dailyReminder": {"enabled": true, "hour": 19, "texts": ["Your daily challenge is waiting!"]},
  "cloudSave": true
}
```

`share.title` и `dailyReminder.texts` — ключи перевода: переводы — в `i18n/` пакета, пропуски найдёт
`scripts/i18n/check.py`.

- **review** — системное окно оценки через 1,5 с после окна победы над боссом, не раньше третьего забега, раз на
  версию игры, никогда по кнопке. Показывать ли его, решает iOS (не чаще трёх раз в год); в TestFlight его не бывает.
- **share** — кнопка на экране конца забега: картинка 1080×1350 (обложка `loading.cover`, имя игры, волна, убийства,
  класс, оружие, усиления), текст и ссылка. `title` и `url` необязательны; без `url` уходят картинка и текст. Логотип
  на обложке держите в верхней трети: имя игры и волна пишутся ниже. Пункт «Сохранить изображение» появится,
  только если в `Info.plist` игры есть `NSPhotoLibraryAddUsageDescription` (без него iOS роняет приложение, поэтому
  движок пункт прячет).
- **gameCenter** — вход тихий: окно входа само не всплывает, только по кнопке таблиц в «Рекордах». Без входа и сети
  результаты ждут в очереди и уходят при следующем запуске, входе или конце забега. Неизвестный id или отказ сервиса
  игре не мешает: запись остаётся в очереди, достижения уходят по одному. Любую таблицу можно не задавать.
  - `bestWave` — лучшая волна обычного забега; `kills` — больше всего убийств за **один** забег; `daily` — очки
    задания дня: выполнил — 10 000 + (3600 − секунды, не меньше 0); нет — доля задачи × 5000 + убийства (до 4999).
  - Задана `daily` — день задания считается **по UTC**, чтобы у всех в одну дату было одно задание (серия и награда
    тоже). Не задана — по часам игрока, как прежде. Новичку, у которого волна задания урезана до достигнутой, результат в
    таблицу не идёт: задание у него легче.
  - `weekly` — очки забега недели (`rules.json` → `weeklyRun`): пройденная волна — 1000, начатая — доля убитых. Уходит только
    результат своей недели, лучший; прошлая неделя в новую таблицу не попадёт.
  - `when.kind`: `wave` (волна), `boss` (сколько боссов убито или id босса), `kills` (всего убийств), `evolution`
    (сколько разных эволюций или id оружия), `synergy` (сколько разных сочетаний или id), `prestige`, `bestiary`
    (открыто записей). Прошлые заслуги засчитываются при первом запуске.
  - App Store Connect: таблицы — целое число, больше — лучше; `daily` — повторяющаяся (recurring), начало 00:00 UTC,
    длительность и повтор — сутки; `weekly` — тоже повторяющаяся: начало — понедельник 00:00 UTC, длительность и повтор — 7 дней. В `project.yml` игры — entitlement `com.apple.developer.game-center: true`,
    у App ID — возможность Game Center.
- **dailyReminder** — одно местное уведомление в день в `hour` часов по времени игрока, если задание дня не пройдено.
  Окно игры спрашивает о нём один раз после первого пройденного задания, и лишь после «да» — система. Выключатель —
  Настройки → Экран. Уведомления ставятся на неделю вперёд и переставляются при запуске, выходе и выполнении задания:
  кто неделю не заходил, того больше не зовём. `texts` чередуются по дням; пусто — строка движка.
- **cloudSave** — прогресс, рюкзак, рекорды и просмотренные комиксы в iCloud (хранилище «ключ — значение»). В
  `project.yml` игры:

  ```yaml
  entitlements:
    path: Game.entitlements
    properties:
      com.apple.developer.game-center: true
      com.apple.developer.ubiquity-kvstore-identifier: $(TeamIdentifierPrefix)$(CFBundleIdentifier)
  ```

  У App ID — возможность iCloud (Key-value storage), профиль подписи перевыпустить.
  - Одно сохранение продолжает другое — берётся более новое. Новая установка забирает облачное сама.
    Разошлись (играли на двух устройствах без сети) — окно с волной, монетами и датой обоих; «Решить позже» ничего не
    меняет, а облако до ответа не перезаписывается.
  - Проигравшее сохранение — местное или облачное — перед заменой копируется на устройство (последние 3 копии,
    `CloudSave.backups`; кнопки восстановления в игре нет).
  - NEW GAME не стирает облако другого устройства молча: будет то же окно. Если облако писало только это устройство,
    прежнее сохранение остаётся и в облаке (ключ `save_previous`), и в копии на устройстве.
  - Нет iCloud, входа или места — игра живёт на локальном сохранении.

**Отладка.** Отладочная сборка наружу ничего не отправляет, запуски `-demo…` и тесты сами окон не показывают.
Аргументы: `-demoReview` — просить оценку после каждого босса; `-gameCenterLog` — печатать, что ушло бы в Game Center;
`-demoReminder` — окно о напоминании сразу и список поставленных уведомлений в лог; `-demoCloud` — окно двух сохранений с
ненастоящим облаком (прогресс не меняется), `-demoCloudNew` — новое устройство берёт прогресс из такого облака; `-cloudSave` — настоящий iCloud из отладочной сборки. В DEV-панели:
WAVE → CHOICE WINDOWS → BOSS VICTORY, GAME OVER, SHARE CARD. Настоящие Game Center и iCloud проверяются в
TestFlight, облако — на двух устройствах с одним Apple ID.

## Реклама и покупка «Без рекламы»

Модуль `Sources/Monetization` (правила — свод монетизации): видео за награду — **второй шанс** после гибели (раз за
забег, не в задании дня; после ролика бой стоит, пока игрок не нажмёт «Продолжить», и неуязвимость `reviveShield`
начинается с этого нажатия), **×2 монеты** на экране гибели, **сундук** в меню раз в несколько часов; **межстраничная** —
только между забегами (не в первую сессию, раз в N забегов и не чаще N секунд, не сразу после видео); покупка
**«Без рекламы навсегда»** убирает межстраничную, видео остаются по желанию. Окно согласия Google (ЕС/UK) — при запуске,
«Конфиденциальность» — в окне «Без рекламы». Окно ATT не показывается. События — `ad_offer`, `ad_show`,
`ad_reward_earned`, `ad_paid` (доход с показа), `remove_ads_purchase`.

**Включить в игре:**
1. `skin.json` → `"ads": {"enabled": true, "units": {"revive", "doubleCoins", "chest", "interstitial"},
   "interstitial": {"skipFirstSessions": 1, "everyRuns": 3, "minSeconds": 150, "afterRewardedSeconds": 60},
   "chest": {"cooldownHours": 4, "coinsBase": 200, "coinsPerWave": 10, "item": true}, "reviveHealth": 0.5,
   "reviveShield": 3, "reviveInDaily": false, "removeAdsProduct": "<id покупки>"}`. Незаданное — по своду
   (`reviveInDaily` — возрождение за видео и в задании дня). В отладочной сборке всегда тестовые блоки Google, в
   остальных — если в Info.plist `AdsTestUnits` = YES (сборка для своего телефона): свою настоящую рекламу нажимать
   нельзя — AdMob блокирует аккаунт.
2. `project.yml`: пакет `https://github.com/googleads/swift-package-manager-google-mobile-ads` (продукт
   `GoogleMobileAds`, окно согласия UMP приходит с ним), в `info` — `GADApplicationIdentifier` (ID приложения AdMob)
   и `SKAdNetworkItems` (`cstr6suwn9.skadnetwork` у Google; при медиации — списки сетей).
3. Меню: элементы с действиями `free_chest` и `shop` в `main_menu/layout.json` (без включённой рекламы не видны).
4. Покупка: non-consumable в App Store Connect с тем же id; локально — файл `.storekit` в схеме (`storeKitConfiguration`).
5. AdMob: приложение, четыре блока, сообщение согласия (Privacy & messaging); `app-ads.txt` в корне сайта из
   Marketing URL игры; анкета приватности App Store — данные AdMob и Firebase.

Проверка: `AdsTests` (правила, награда ровно один раз и только при досмотре, переход после межстраничной, раскладка
экрана гибели), `-demoAds` — реклама «понарошку» без SDK, `-demoEEA` — окно согласия как в ЕС.

## Пример: skins/night

Демо-скин «ночь»: перекрашенные обложка и фон меню, свой выстрел (WAV вместо MP3) и тема меню
(в этом репозитории картинки и звуки скина — заглушки `scripts/kit/make_placeholder_assets.py`), пиксельный шрифт Ark Pixel из файла (OFL, `fonts/OFL-ark-pixel.txt`),
холодная палитра, своя надпись загрузки. Всё остальное — из базы. Все модульные тесты проходят и под ним.

## Что пока не в скине

- Вёрстка экранов, кроме главного меню (координаты, размеры кнопок), — в коде, замерена по картинкам 2.0.1.
- Цвета: скину отданы серые интерфейса (шкала `ink`) и 10 именованных цветов; остальные ~200 литералов —
  цвета редкости и карточек, всё в `GameScene`, цвета оружия, статусов, телеграфов и вспышек — пока в коде.
  Отдаются по одному через `Skin.color`.
- Иконка приложения и название на фоне меню (оно нарисовано на картинке) — меняются только сборкой/картинкой.
- Сборка с другим скином везёт и все базовые картинки `assets/` (~140 МБ) — замещённые файлы не вырезаются.
  Другая игра (скин со своим `content/`) может вырезать картинки базового содержимого шагом сборки по списку
  из данных — так делает Timber Fury (`scripts/kit/prune_bundle.py --pack skins/<пакет>`); `PackTests` в такой сборке
  картинки базового пакета не проверяют.
