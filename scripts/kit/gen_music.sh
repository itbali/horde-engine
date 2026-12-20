#!/bin/bash
# Трек через Gemini в браузере пользователя (Claude in Chrome, подписка Google, инструмент «Create music» — Lyria):
# дочерний `claude -p --chrome` открывает gemini.google.com в аккаунте N, включает «Create music», отправляет промпт,
# ждёт трек и скачивает MP3 («Audio only») в ~/Downloads; скрипт переносит новый файл в OUT (внутри art/).
# (POST-форму на 127.0.0.1 CSP Gemini блокирует — form-action, 20.12.2026.) Игровую версию делает make_music.py.
# Запуск из корня игры (или GAME_ROOT=<корень>):
#   engine/scripts/kit/gen_music.sh <аккаунт 0|1|2> <OUT.mp3 внутри art/> <prompt.txt>
# Вывод: последняя строка OK <путь> | LIMIT <текст> | FAIL <причина>
set -u
ROOT="$(cd "${GAME_ROOT:-$PWD}" && pwd)"
cd "$ROOT"
ACC="$1"; OUT="$2"; PROMPT_FILE="$3"
mkdir -p "$(dirname "$OUT")"
OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
ART_ABS="$(cd "$ROOT/art" && pwd)"
REL="${OUT_ABS#$ART_ABS/}"
case "$REL" in /*) echo "FAIL OUT должен быть внутри art/"; exit 1;; esac
PROMPT="$(cat "$PROMPT_FILE")"
STAMP="$(mktemp -t genmusic_stamp)"
TASK_FILE="$(mktemp -t genmusic)"
cat > "$TASK_FILE" <<TASK
Сгенерируй ОДИН музыкальный трек в приложении Gemini в браузере пользователя (инструменты mcp__claude-in-chrome__*).
Пользователь разрешил: открывать Gemini, генерировать музыку и сохранять трек в проект через локальный приёмник
127.0.0.1:8765. Больше ничего на сайтах не делай, чужие чаты не трогай. Адреса медиафайлов (с параметрами) в ответ не выводи.

1. tabs_context_mcp (createIfEmpty: true), затем tabs_create_mcp — работай только в своей новой вкладке.
2. navigate: https://gemini.google.com/u/${ACC}/app (новый чат в аккаунте №${ACC}).
3. Включи инструмент музыки: кнопка «+» (button[aria-label="Upload and tools"]) → пункт «Create music»; если его нет в
   меню — он в подменю «More tools»: найди пункт «More tools» через find и кликни по его ref (hover не раскрывает),
   тогда появится «Create music». Если интерфейс другой — сделай скриншот и найди.
4. Вставь промпт целиком (javascript: найди [contenteditable=true], focus, document.execCommand('insertText', false, <текст>)),
   отправь (кнопка aria-label="Send message" или Enter).
5. Жди трек: опрашивай JS-циклом по 5 с (до ~2 мин на вызов, всего до ~6 мин), пока не появится кнопка с aria-label,
   начинающимся на «Download» (Download track), и элемент <video> в последнем ответе. Если Gemini пишет про
   лимит/квоту/«try again later»/«reached your limit» — сразу закончи строкой: LIMIT <короткий текст>.
   Если Gemini отказал по другой причине — FAIL <его текст, коротко>.
6. Скачай трек: кликни кнопку aria-label="Download track" (если видна только при наведении — наведи мышь на плеер),
   подожди 1–2 с и выбери пункт меню «Audio only» (MP3 track). Файл уйдёт в ~/Downloads — это ожидаемо,
   его заберёт скрипт. Подожди 10 с после клика.
7. Ничего больше не скачивай.
8. Закрой свою вкладку (tabs_close_mcp).
Последняя строка ответа строго одна из: OK | LIMIT <текст> | FAIL <причина>.

ПРОМПТ ДЛЯ МУЗЫКИ (вставить дословно):
${PROMPT}
TASK
RESULT="$(claude -p --chrome --no-session-persistence --permission-mode bypassPermissions --model sonnet < "$TASK_FILE")"
rm -f "$TASK_FILE"
echo "$RESULT" | tail -5
LAST="$(echo "$RESULT" | tail -1)"
case "$LAST" in LIMIT*|FAIL*) rm -f "$STAMP"; exit 0;; esac
# Новый MP3 в «Загрузках» (Gemini называет его по началу промпта); ждём, пока докачается
for i in $(seq 1 24); do
  NEW="$(find "$HOME/Downloads" -maxdepth 1 -name '*.mp3' -newer "$STAMP" -print 2>/dev/null | head -1)"
  [ -n "$NEW" ] && [ -z "$(find "$HOME/Downloads" -maxdepth 1 -name '*.crdownload' -newer "$STAMP" 2>/dev/null)" ] && break
  sleep 5
done
rm -f "$STAMP"
[ -z "${NEW:-}" ] && { echo "FAIL в ~/Downloads нет нового mp3"; exit 0; }
mv "$NEW" "$OUT_ABS"
CODEC="$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$OUT_ABS")"
echo "OK $OUT_ABS ($CODEC)"
