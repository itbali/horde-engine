#!/usr/bin/env python3
"""Новая игра на движке: папка с проектом, движком-подмодулем и пакетом-заготовкой.

  python3 scripts/kit/new_game.py --dir ~/Projects/ninja-cat --id ninjacat --name "Ninja Cat" \\
      [--product NinjaCat] [--bundle com.example.NinjaCat] [--engine <путь или url репозитория движка>] \\
      [--branch <ветка движка>]

Что получится (как у Timber Fury — второй игры на движке):
  engine/                      — подмодуль движка (код игры в нём не меняется);
  project.yml                  — XcodeGen: приложение <product> со скином <id>, схема с тестами пакета;
  Resources/                   — иконка (пока — иконка движка) и Info.plist (генерирует XcodeGen);
  skins/<id>/skin.json         — название, палитра, шрифты, загрузка (советы), см. engine/skins/README.md;
  skins/<id>/content/*.json    — содержимое: копия демо-игры движка (Slime Siege — по примеру на каждый блок), её и переделывать (враги, боссы, оружие,
                                 биомы, навыки, апгрейды, классы; формат — engine/assets/content/README.md);
  skins/<id>/main_menu/layout.json — раскладка меню (копия движковой; карта мест — kit/menu_zones.py);
  skins/<id>/i18n/<язык>.json  — переводы поверх движковых (ключ — английский текст);
  art/prompts/, art/queue.txt  — промпты и очередь генерации картинок (kit/queue.sh, kit/gen_image.sh).

После создания: `cd <dir> && xcodegen generate && open <product>.xcodeproj` — игра собирается и запускается
сразу (пока — с содержимым демо-игры и картинками-заглушками движка). Дальше — чек-лист engine/skins/README.md.
"""
import argparse
import json
import shutil
import subprocess
from pathlib import Path

ENGINE = Path(__file__).resolve().parents[2]
ENGINE_URL = "https://github.com/itbali/horde-engine.git"
LANGS = ["en", "ru", "de", "es", "pt"]

PROJECT = """# {name} — игра на движке Horde Engine (подмодуль engine/). Своё здесь — только пакет игры
# skins/{id} (content/*.json, картинки, звуки, переводы, skin.json, раскладка меню), иконка и настройки сборки.
# Чего нет в пакете (кнопки, рамки HUD, звуки интерфейса), берётся из engine/assets.
name: {product}
options:
  bundleIdPrefix: {prefix}
  deploymentTarget:
    iOS: "16.0"
  createIntermediateGroups: true

# Аналитика (engine/Sources/Core/Telemetry.swift, engine/skins/README.md → «Аналитика»): Firebase без IDFA.
# Шлёт, когда в Resources есть GoogleService-Info.plist из консоли Firebase; без файла игра работает как обычно
packages:
  Firebase:
    url: https://github.com/firebase/firebase-ios-sdk
    from: "13.3.0"

targets:
  {product}:
    type: application
    platform: iOS
    sources:
      - path: engine/Sources
      - path: Resources
      - path: engine/assets
        type: folder
        buildPhase: resources
    postCompileScripts:
      - name: Copy skins
        basedOnDependencyAnalysis: false
        script: |
          DST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/skins"
          rm -rf "$DST"; mkdir -p "$DST"
          for dir in "$SRCROOT"/skins/*/; do
            id=$(basename "$dir")
            if [ "$CONFIGURATION" = "Debug" ] || [ "$id" = "$GAME_SKIN" ]; then /bin/cp -R "$dir" "$DST/$id"; fi
          done
          if [ "$GAME_SKIN" != "base" ] && [ ! -d "$DST/$GAME_SKIN" ]; then
            echo "error: GAME_SKIN=$GAME_SKIN, а папки skins/$GAME_SKIN нет"; exit 1
          fi
    # Картинки базового пакета движка (демо-игры), которые пакет не называет, — вон из бандла (PRUNE_ENGINE_ASSETS=NO — оставить)
    postBuildScripts:
      - name: Prune unused engine art
        basedOnDependencyAnalysis: false
        script: python3 "$SRCROOT/engine/scripts/kit/prune_bundle.py" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/assets" --pack "$SRCROOT/skins/$GAME_SKIN"
    info:
      path: Resources/Info.plist
      properties:
        CFBundleDisplayName: $(APP_DISPLAY_NAME)
        CFBundleShortVersionString: "0.1"
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        GameSkin: $(GAME_SKIN)
        ITSAppUsesNonExemptEncryption: false
        # Экраны в аналитику пишет движок (screen_view: menu, armory, game…); свой подсчёт Firebase по
        # контроллерам iOS здесь бесполезен — контроллер один на всю игру
        FirebaseAutomaticScreenReportingEnabled: false
        CFBundleDevelopmentRegion: en
        CFBundleLocalizations: [en, ru, es, de, pt]
        UILaunchScreen: {{}}
        UIApplicationSceneManifest:
          UIApplicationSupportsMultipleScenes: false
        UIStatusBarHidden: true
        UIRequiresFullScreen: true
        UISupportedInterfaceOrientations:
          - UIInterfaceOrientationLandscapeLeft
          - UIInterfaceOrientationLandscapeRight
        UISupportedInterfaceOrientations~ipad:
          - UIInterfaceOrientationPortrait
          - UIInterfaceOrientationPortraitUpsideDown
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: {bundle}
        PRODUCT_MODULE_NAME: HordeEngine
        TARGETED_DEVICE_FAMILY: "1,2"
        APP_DISPLAY_NAME: {name}
        GAME_SKIN: {id}
        CURRENT_PROJECT_VERSION: "1"
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        SWIFT_VERSION: "5.9"
        ENABLE_USER_SCRIPT_SANDBOXING: NO
        OTHER_LDFLAGS: $(inherited) -ObjC
    dependencies:
      - package: Firebase
        product: FirebaseAnalyticsCore
    scheme:
      testTargets:
        # Пакет (PackTests) и тесты движка «текст помещается» на текстах этого пакета (5 языков × экраны)
        - name: {product}Tests
          selectedTests:
            - PackTests
            - PackSmokeTests
            - AimSettingsTests/testAimTabFits
            - BestiaryLayoutTests/testEveryDescriptionFits
            - BestiaryLayoutTests/testItemsTabFitsAboveBack
            - BestiaryLayoutTests/testRestartWarningFitsEveryBoost
            - BestiaryLayoutTests/testPauseButtonsStayOnScreen
            - SettingsLayoutTests
            - ClassProgressTests/testClassTabFits
            - ClassProgressTests/testSpecChoiceOverlayFits
            - InventoryTests/testSetLinesReadable
            - ChoiceCardTests
            - Version21Tests/testLegacyNoticeFits
            - MenuLayoutTests/testCurrentSkinLayoutComplete

  {product}Tests:
    type: bundle.unit-test
    platform: iOS
    sources:
      - path: engine/Tests/PackTests.swift
      - path: engine/Tests/PackTestSupport.swift
      - path: engine/Tests/AimSettingsTests.swift
      - path: engine/Tests/BasePackIDs.swift
      - path: engine/Tests/BestiaryBarricadeTests.swift
      - path: engine/Tests/ClassProgressTests.swift
      - path: engine/Tests/InventoryTests.swift
      - path: engine/Tests/ChoiceCardTests.swift
      - path: engine/Tests/Version21Tests.swift
      - path: engine/Tests/MenuLayoutTests.swift
    dependencies:
      - target: {product}
    settings:
      base:
        SWIFT_VERSION: "5.9"
        GENERATE_INFOPLIST_FILE: YES
        TEST_HOST: "$(BUILT_PRODUCTS_DIR)/{product}.app/{product}"
        BUNDLE_LOADER: "$(TEST_HOST)"
"""

GITIGNORE = """.DS_Store
*.xcodeproj/
DerivedData/
build/
xcuserdata/
__pycache__/
Resources/Info.plist
"""

QUEUE = """# Очередь генерации картинок в Gemini через браузер: «имя|выход внутри art/|референс1,референс2».
# Промпт — art/prompts/<имя>.txt. Запуск из корня игры (нужен приёмник kit/receiver.py):
#   python3 engine/scripts/kit/receiver.py &   engine/scripts/kit/queue.sh art/queue.txt
# hero|art/hero/hero_sheet.png|
"""


def run(*cmd, cwd):
    subprocess.run(cmd, cwd=cwd, check=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dir", required=True)
    ap.add_argument("--id", required=True, help="id скина: латиница, без пробелов (папка skins/<id>)")
    ap.add_argument("--name", required=True, help="название игры на экране")
    ap.add_argument("--product", help="имя приложения Xcode (по умолчанию — из названия без пробелов)")
    ap.add_argument("--bundle", help="bundle id (по умолчанию com.example.<product>)")
    ap.add_argument("--engine", default=ENGINE_URL, help="репозиторий движка для подмодуля (по умолчанию — открытый на GitHub; локальная копия — путь)")
    ap.add_argument("--branch", help="ветка движка (по умолчанию main; у локальной копии — её текущая ветка)")
    a = ap.parse_args()

    root = Path(a.dir).expanduser().resolve()
    if root.exists() and any(root.iterdir()):
        raise SystemExit(f"{root} уже есть и не пуста")
    product = a.product or "".join(w[:1].upper() + w[1:] for w in a.name.split())
    bundle = a.bundle or f"com.example.{product}"
    # Ветка: у адреса — main, у локальной копии — её текущая
    local = Path(a.engine).expanduser().is_dir()
    branch = a.branch or ("main" if not local else subprocess.run(
        ["git", "-C", a.engine, "rev-parse", "--abbrev-ref", "HEAD"], capture_output=True, text=True, check=True).stdout.strip())

    root.mkdir(parents=True, exist_ok=True)
    run("git", "init", "-q", cwd=root)
    run("git", "-c", "protocol.file.allow=always", "submodule", "add", "-q", "-b", branch, a.engine, "engine", cwd=root)
    engine = root / "engine"

    (root / "project.yml").write_text(PROJECT.format(name=a.name, id=a.id, product=product, bundle=bundle,
                                                      prefix=bundle.rsplit(".", 1)[0]))
    (root / ".gitignore").write_text(GITIGNORE)
    shutil.copytree(engine / "Resources/Assets.xcassets", root / "Resources/Assets.xcassets")

    skin = root / "skins" / a.id
    (skin / "content").mkdir(parents=True)
    for f in sorted((engine / "assets/content").glob("*.json")):
        shutil.copy(f, skin / "content" / f.name)
    (skin / "main_menu").mkdir()
    shutil.copy(engine / "assets/main_menu/layout.json", skin / "main_menu/layout.json")
    (skin / "i18n").mkdir()
    for lang in LANGS:
        (skin / "i18n" / f"{lang}.json").write_text("{}\n")
    (skin / "skin.json").write_text(json.dumps({
        "name": a.name,
        "palette": {"ink": "#FFFFFF", "shadow": "#000000", "accent": "#FFD95A"},
        "loading": {"background": "#000000"},
        "analytics": {"enabled": True},
    }, indent=2, ensure_ascii=False) + "\n")
    (root / "art/prompts").mkdir(parents=True)
    (root / "art/queue.txt").write_text(QUEUE)
    (root / "README.md").write_text(
        f"# {a.name}\n\nИгра на движке Horde Engine (`engine/`, ветка `{branch}`). Пакет игры — `skins/{a.id}`.\n\n"
        f"Сборка: `xcodegen generate && open {product}.xcodeproj`. Пока содержимое — от демо-игры движка, картинки — заглушки;\n"
        "что менять и в каком порядке — чек-лист `engine/skins/README.md`, инструменты — `engine/scripts/kit/`.\n")

    if shutil.which("xcodegen"):
        run("xcodegen", "generate", "--quiet", cwd=root)
    run("git", "add", "-A", cwd=root)
    run("git", "commit", "-q", "-m", f"{a.name}: новая игра из шаблона движка (engine/scripts/kit/new_game.py)", cwd=root)
    print(f"готово: {root} (продукт {product}, скин {a.id}, {bundle})")


if __name__ == "__main__":
    main()
