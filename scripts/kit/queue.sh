#!/bin/bash
# Очередь генерации через браузер: строки файла очереди — «имя|выход внутри art/|референс1,референс2».
# Готовые (выход уже есть) пропускает. На LIMIT переключает аккаунт 0 → 1 → 2 и повторяет; все три в лимите — пауза 20 мин.
# Запуск из корня игры (или GAME_ROOT=<корень>); промпт — art/prompts/<имя>.txt:
#   engine/scripts/kit/queue.sh art/queue.txt
KIT="$(cd "$(dirname "$0")" && pwd)"
cd "${GAME_ROOT:-$PWD}"
QUEUE="$1"; LOG=art/queue.log; ACC=${ACC:-0}
while IFS='|' read -r NAME OUT REFS; do
  [ -z "$NAME" ] && continue; case "$NAME" in \#*) continue;; esac
  [ -f "$OUT" ] && { echo "$(date +%H:%M) skip $NAME" >> $LOG; continue; }
  tries=0
  while :; do
    ARGS=(); IFS=',' read -ra R <<< "$REFS"; for r in "${R[@]}"; do [ -n "$r" ] && ARGS+=("$r"); done
    echo "$(date +%H:%M) start $NAME acc=$ACC" >> $LOG
    RES=$("$KIT/gen_image.sh" "$ACC" "$OUT" "art/prompts/$NAME.txt" "${ARGS[@]}" 2>&1 | tail -1)
    echo "$(date +%H:%M) $NAME: $RES" >> $LOG
    case "$RES" in
      OK*) [ -f "$OUT" ] && break ;;
      LIMIT*) ACC=$(( (ACC + 1) % 3 )); tries=$((tries+1)); [ $((tries % 3)) -eq 0 ] && sleep 1200 ;;
      *) tries=$((tries+1)); [ $tries -ge 2 ] && break ;;
    esac
  done
done < "$QUEUE"
echo "$(date +%H:%M) queue done" >> $LOG
