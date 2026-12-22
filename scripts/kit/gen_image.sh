#!/bin/bash
# Картинка через Gemini в браузере пользователя (Claude in Chrome, подписка Google): дочерний `claude -p --chrome`
# открывает gemini.google.com в аккаунте N, включает «Create image», прикладывает референсы, ждёт и скачивает
# полноразмерный файл в OUT.
# Запуск из корня игры (там art/ и skins/) или с GAME_ROOT=<корень>:
#   engine/scripts/kit/gen_image.sh <аккаунт 0|1|2> <OUT.png внутри art/> <prompt.txt> [референс]...
# Нужен приёмник: python3 engine/scripts/kit/receiver.py (127.0.0.1:8765). SAME_DIFF — порог проверки на копию
# референса (check_result.py; для правки по образцу — 0.5).
# Дочерний claude иногда зависает молча. Пределы: GEN_TIMEOUT — на всю работу (900 с), GEN_IDLE — без единого шага (300 с).
# Не вышло — журнал его шагов остаётся, путь — строкой выше FAIL.
# Вывод: последняя строка OK <путь> | LIMIT <текст> | FAIL <причина>
set -u
KIT="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${GAME_ROOT:-$PWD}" && pwd)"
cd "$ROOT"
ACC="$1"; OUT="$2"; PROMPT_FILE="$3"; shift 3
REFS=""; REF_PATHS=()
for r in "$@"; do
  a="$(cd "$(dirname "$r")" && pwd)/$(basename "$r")"; REF_PATHS+=("$a")
  REFS="$REFS
- $a"; done
mkdir -p "$(dirname "$OUT")"
OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
ART_ABS="$(cd "$ROOT/art" && pwd)"
REL="${OUT_ABS#$ART_ABS/}"
case "$REL" in /*) echo "FAIL OUT должен быть внутри art/"; exit 1;; esac
PROMPT="$(cat "$PROMPT_FILE")"
TASK_FILE="$(mktemp -t genbrowser)"
cat > "$TASK_FILE" <<TASK
Сгенерируй ОДНУ картинку в приложении Gemini в браузере пользователя (инструменты mcp__claude-in-chrome__*). Пользователь
разрешил: открывать Gemini, генерировать и сохранять картинку в проект через локальный приёмник 127.0.0.1:8765. Больше ничего на сайтах не делай, чужие чаты не трогай.

1. tabs_context_mcp (createIfEmpty: true), затем tabs_create_mcp — работай только в своей новой вкладке.
2. navigate: https://gemini.google.com/u/${ACC}/app (новый чат в аккаунте №${ACC}).
3. Включи инструмент создания картинок: кнопка «+»/«Upload and tools» (или «Tools») → пункт «Create image» / «Images»
   (если интерфейс другой — сделай скриншот и найди). Если есть выбор модели — возьми самую сильную для картинок
   (например «Nano Banana Pro» / «Thinking»), если она доступна.
4. Референсы (если список ниже не пуст) приложи через file_upload в поле ввода/кнопку загрузки:${REFS:- нет}
5. Вставь промпт целиком (javascript: найди [contenteditable=true], focus, document.execCommand('insertText', false, <текст>)),
   Прямо ПЕРЕД отправкой запомни все картинки страницы: window.__before = new Set([...document.images].map(i => i.src)).
   Отправь (кнопка «Send message» или Enter).
6. Жди картинку: опрашивай страницу циклом JS по 5 с до ~5 минут. Если Gemini пишет про лимит/квоту/«try again later»/
   «you've reached your limit» — сразу закончи строкой: LIMIT <короткий текст>.
7. Забери картинку БЕЗ скачивания (папка «Загрузки» недоступна, а CSP Gemini не пускает fetch на 127.0.0.1). Проверенный способ:
   javascript_tool в странице Gemini: найди картинку ответа — <img>, которого НЕ было в window.__before, внутри последнего
   ответа модели (не в твоём сообщении: приложенный референс тоже показывается там картинкой, его брать НЕЛЬЗЯ), самый
   большой из таких; дождись img.complete, нарисуй её на canvas в натуральном размере (naturalWidth/naturalHeight) и
   возьми dataURL: сначала canvas.toDataURL('image/png'); если строка длиннее 1 900 000 символов — canvas.toDataURL('image/jpeg', 0.95).
   Сохрани строку в window.__img. Затем той же вкладкой перейди (location.href = ...) на
   'http://127.0.0.1:8765/upload#path=' + encodeURIComponent('${REL}') + '&data=' + encodeURIComponent(window.__img)
   (собери адрес в JS и присвой location.href прямо там, не передавай мегабайты через navigate).
   Подожди 2–3 с и прочитай текст страницы (get_page_text или JS document.body.innerText): должно быть «SAVED {...}».
   Если canvas «tainted» (SecurityError) — img.src скорее всего https://…googleusercontent… : тогда fetch(src,{credentials:'include'})
   → blob → FileReader.readAsDataURL → тот же переход. Не получилось — FAIL с текстом ошибки.
8. Проверь через Bash: file "${OUT_ABS}" (должно быть изображение) и его размер в пикселях (python3 -c "from PIL import Image; print(Image.open('${OUT_ABS}').size)").
9. Закрой свою вкладку (tabs_close_mcp).
Последняя строка ответа строго одна из: OK ${OUT_ABS} | LIMIT <текст> | FAIL <причина>.

ПРОМПТ ДЛЯ КАРТИНКИ (вставить дословно):
${PROMPT}
TASK
LOG="$(mktemp -t genimage)"
claude -p --chrome --no-session-persistence --permission-mode bypassPermissions --model sonnet \
  --output-format stream-json --verbose < "$TASK_FILE" > "$LOG" 2>&1 &
CHILD=$!
trap 'kill "$CHILD" 2>/dev/null; rm -f "$TASK_FILE"' EXIT
trap 'exit 130' INT TERM
STOPPED=""; SIZE=-1; STEP_AT=$SECONDS; BEGAN=$SECONDS
while kill -0 "$CHILD" 2>/dev/null; do
  sleep 1
  NOW=$(wc -c < "$LOG"); [ "$NOW" -ne "$SIZE" ] && { SIZE=$NOW; STEP_AT=$SECONDS; }
  if [ $((SECONDS - BEGAN)) -ge "${GEN_TIMEOUT:-900}" ]; then STOPPED="не уложился в ${GEN_TIMEOUT:-900} с"
  elif [ $((SECONDS - STEP_AT)) -ge "${GEN_IDLE:-300}" ]; then STOPPED="завис: ${GEN_IDLE:-300} с без единого шага"; fi
  if [ -n "$STOPPED" ]; then
    kill "$CHILD" 2>/dev/null; sleep 3; kill -9 "$CHILD" 2>/dev/null
    break
  fi
done
wait "$CHILD" 2>/dev/null
# Ответ — в последней записи журнала вида {"type": "result", "result": "…"}
RESULT="$(python3 -c '
import json, sys
answer = ""
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    try: step = json.loads(line)
    except ValueError: continue
    if isinstance(step, dict) and step.get("type") == "result": answer = step.get("result") or ""
print(answer.strip())' "$LOG")"
if [ -z "$RESULT" ]; then
  echo "Журнал шагов: $LOG"
  echo "FAIL ${STOPPED:-дочерний claude закончил без ответа}"
  exit 1
fi
rm -f "$LOG"
echo "$RESULT" | tail -5
LAST="$(echo "$RESULT" | tail -1)"
# Защита: дочерний агент дважды забрал приложенный референс вместо ответа — такой файл в брак
if [[ "$LAST" == OK* ]] && [ -f "$OUT_ABS" ] && [ ${#REF_PATHS[@]} -gt 0 ]; then
  if ! SAME=$(python3 "$KIT/check_result.py" "$OUT_ABS" "${REF_PATHS[@]}"); then
    mkdir -p art/rejects
    mv "$OUT_ABS" "art/rejects/$(basename "${OUT_ABS%.*}")_ref_$(date +%H%M).png"
    echo "FAIL скачан референс вместо результата ($SAME)"
  fi
fi
