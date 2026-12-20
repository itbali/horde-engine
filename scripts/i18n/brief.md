# Перевод интерфейса игры на движке (мобильная игра, iOS; базовый пакет — демо-игра «Slime Siege»)

Игра: пиксельный top-down экшен про выживание против орд врагов (в базовом пакете — рыцарь в саду против слизней, жуков и големов). Волны (waves), боссы каждые 10 волн,
классы героя, оружейная (Armory) с оружием, улучшениями и навыками, рюкзак с экипировкой (шлем, броня,
перчатки, ботинки, модуль оружия), редкости и сеты вещей. Тон — короткий, бодрый, «игровой».

## Формат
- Вход: `build/i18n_keys.json` — список английских строк (ключей).
- Выход: `assets/i18n/<lang>.json` — объект {"английский ключ": "перевод"} для КАЖДОГО ключа, UTF-8,
  `ensure_ascii=False`, отступ 1, ключи по алфавиту. Ничего не пропускать.
- Проверка: `python3 scripts/i18n/check.py` (смотрит строку своего языка; ошибок для своего языка быть не должно).

## Правила
1. Спецификаторы `%d`, `%@`, `%.1f` — те же и в том же количестве. Можно менять порядок слов, но тогда
   используйте позиционные `%1$d`, `%2$@`. `%%` не нужен: в ключах без спецификаторов знак `%` — обычный текст.
2. Регистр: если ключ ЗАГЛАВНЫМИ — перевод ЗАГЛАВНЫМИ; иначе как в оригинале.
3. Шрифт моноширинный, места мало. Короткие подписи кнопок/вкладок — не длиннее бюджета (символов):
   NEW GAME 12, QUICK PLAY 14, ARMORY 10, SETTINGS 12, GO 5, WEAPONS 11, UPGRADES 11, SKILLS 11, EQUIP 10,
   UNEQUIP 10, MAX 6, FREE 8, MAXED 10, CLOSE 10, BUY 10, DASH 6, SELL ALL 12, AUTO 6, SLOT 8, RARITY 8,
   BEST 8, Helmet/Armor/Gloves/Boots/Mod 9. Сокращения характеристик (HP, SPD, ARM, DDG, CRT, C.D, DMG,
   F.R, MAG, RLD, STS, CDR, TUR) — не длиннее 4 символов, RPM и PICK — 5; придумайте понятные местные
   сокращения (или оставьте общепринятые HP/DMG, если так принято в играх на этом языке).
   Остальные строки старайтесь держать не длиннее английского более чем на ~30%.
4. Строки, которые в оригинале кончаются на «!», в переводе тоже кончаются на «!» (по этому игра выбирает
   вид всплывающей надписи). Испанское «¡…!» — нормально.
5. `Tempered %@` и `Damaged %@` — приставка качества к названию вещи (%@ — уже переведённое название
   любого рода/числа). Сделайте форму, не зависящую от рода: например «%@ (закалка)» / «%@ (износ)»,
   «%@ [templado]»… Не согласуйте прилагательное с подставляемым словом.
6. Аббревиатуры оружия и навыков EMP, LMG, SMG, SFX, AOE — можно оставить латиницей.
7. Названия вещей (шлемы, броня, перчатки, ботинки, модули) и описания — переводите по смыслу, коротко,
   в военно-постапокалиптическом стиле. Описания вещей — одна короткая фраза.
8. Ключ `Mod` — пятый слот экипировки (модуль/обвес оружия).
9. «+coin» — всплывает над подобранной монетой.
10. «Hostiles: %d/%d» — убито врагов из всего на волне.
11. Пробелы в «+%d coins   |   %d kills» — сохраните разделитель «   |   ».

## Общий глоссарий (обязательно, чтобы все экраны говорили одинаково)
| en | ru | es | de | pt (Бразилия) |
|---|---|---|---|---|
| Wave / WAVE | Волна / ВОЛНА | Oleada / OLEADA | Welle / WELLE | Onda / ONDA |
| ARMORY | АРСЕНАЛ | ARSENAL | ARSENAL | ARSENAL |
| SETTINGS | НАСТРОЙКИ | AJUSTES | OPTIONEN | AJUSTES |
| NEW GAME | НОВАЯ ИГРА | NUEVA PARTIDA | NEUES SPIEL | NOVO JOGO |
| QUICK PLAY | БЫСТРАЯ ИГРА | PARTIDA RÁPIDA | SCHNELLSTART | JOGO RÁPIDO |
| WEAPONS | ОРУЖИЕ | ARMAS | WAFFEN | ARMAS |
| UPGRADES | УЛУЧШЕНИЯ | MEJORAS | UPGRADES | MELHORIAS |
| SKILLS (способности расходники) | НАВЫКИ | HABILIDADES | FÄHIGKEITEN | HABILIDADES |
| Loadout | Набор | Equipo | Ausrüstung | Equipamento |
| Backpack | Рюкзак | Mochila | Rucksack | Mochila |
| INVENTORY | ИНВЕНТАРЬ | INVENTARIO | INVENTAR | INVENTÁRIO |
| EQUIP / UNEQUIP | НАДЕТЬ / СНЯТЬ | EQUIPAR / QUITAR | ANLEGEN / ABLEGEN | EQUIPAR / REMOVER |
| COMMON/MAGIC/RARE/LEGENDARY/SET | ОБЫЧНОЕ/МАГИЧЕСКОЕ/РЕДКОЕ/ЛЕГЕНДАРНОЕ/СЕТ | COMÚN/MÁGICO/RARO/LEGENDARIO/CONJUNTO | GEWÖHNLICH/MAGISCH/SELTEN/LEGENDÄR/SET | COMUM/MÁGICO/RARO/LENDÁRIO/CONJUNTO |
| coins | монет(ы) | monedas | Münzen | moedas |
| kills | убийств | bajas | Kills | abates |
| KNIGHT/TINKER/HERBALIST | РЫЦАРЬ/МАСТЕР/ТРАВНИК | CABALLERO/INVENTOR/HERBOLARIO | RITTER/TÜFTLER/KRÄUTERKUNDIGER | CAVALEIRO/INVENTOR/HERBALISTA |
| Set (сет вещей, «Knight Set») | комплект | conjunto | Set | conjunto |
| Turret | турель | torreta | Geschütz | torreta |
| Dash (рывок-уклонение) | рывок | esquiva | Sprint | esquiva |
| Boss / BOSS | босс | jefe | Boss | chefe |

Имена боссов демо (RAM GOLEM, THORN BEAST, CLOCKWORK GOLEM, PRISM GOLEM, SLIME QUEEN, BEETLE LORD, MAGMA GOLEM,
TOADSTOOL, MIRAGE, STORM TITAN) — переведите как звучные имена на вашем языке.
Русский — с «ё» там, где она нужна.
