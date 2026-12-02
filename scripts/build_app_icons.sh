#!/bin/sh
# Иконки FrontierDoc «УКЛАД» из одного исходника (№542, v66.1.0).
#
# Зачем: APK и PWA несли разные наборы иконок, а иконка приложения была
# дефолтной от Capacitor. Источник истины — один файл, остальное — производные.
#
# Использование:
#   sh scripts/build_app_icons.sh <исходник.jpg|png> [корень_репо]
#
# Требуется ImageMagick (convert). Скрипт идемпотентен: перезапись тех же байт
# даёт те же файлы (без метаданных времени внутри PNG — см. -strip).
set -eu

SRC=${1:?укажите путь к исходнику (например, /tmp/uklad_app_icon_1024.jpg)}
ROOT=${2:-$(cd "$(dirname "$0")/.." && pwd)}
RES="$ROOT/deploy/mobile/android/app/src/main/res"
ICONS="$ROOT/priv/ui/icons"

[ -f "$SRC" ] || { echo "ICONS_FAIL: нет исходника $SRC"; exit 1; }
command -v convert >/dev/null 2>&1 || { echo "ICONS_FAIL: нужен ImageMagick (convert)"; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Квадратный мастер 2048x2048 без метаданных.
convert "$SRC" -auto-orient -resize 2048x2048^ -gravity center -extent 2048x2048 \
    -strip -define png:color-type=6 "$tmp/master.png"

# 1. Legacy launcher (48..192 dp) + round-варианты.
for spec in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
    d=${spec%%:*}; px=${spec##*:}
    mkdir -p "$RES/mipmap-$d"
    convert "$tmp/master.png" -resize "${px}x${px}" -strip "$RES/mipmap-$d/ic_launcher.png"
    convert "$tmp/master.png" -resize "${px}x${px}" \
        \( -size "${px}x${px}" xc:none -fill white -draw "circle $((px/2)),$((px/2)) $((px/2)),1" \) \
        -alpha off -compose CopyOpacity -composite -strip "$RES/mipmap-$d/ic_launcher_round.png"
    # 2. Adaptive foreground: холст 108dp, безопасная зона 72dp (66%).
    fg=$((px * 108 / 48))
    inner=$((fg * 66 / 100))
    convert "$tmp/master.png" -resize "${inner}x${inner}" \
        -background none -gravity center -extent "${fg}x${fg}" -strip \
        "$RES/mipmap-$d/ic_launcher_foreground.png"
done

# 3. PWA: те же 192/512, что в manifest.webmanifest.
for px in 192 512; do
    convert "$tmp/master.png" -resize "${px}x${px}" -strip "$ICONS/icon-$px.png"
done

# 4. Векторный favicon (единый цвет-заглушка не годится) — оставляем геометрию,
# но закрепляем размер через viewBox, чтобы браузер не тянул растр.
cat > "$ICONS/icon.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" role="img" aria-label="FrontierDoc">
  <rect width="64" height="64" rx="12" fill="#1d4ed8"/>
  <path d="M16 20h32M16 32h22M16 44h26" stroke="#ffffff" stroke-width="5" stroke-linecap="round"/>
</svg>
SVG

echo "ICONS_OK: mipmap mdpi..xxxhdpi (launcher/round/foreground), PWA 192/512, icon.svg"
