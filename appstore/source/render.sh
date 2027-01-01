#!/bin/bash
# Renders pano.html and header.html into the App Store image sets. Needs Google Chrome and ffmpeg.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
shoot(){ "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$T/$1" --hide-scrollbars \
  --force-device-scale-factor=1 --allow-file-access-from-files --virtual-time-budget=10000 \
  --window-size="$2" --screenshot="$T/$1.png" "file://$PWD/$1.html" 2>/dev/null; }
ff(){ ffmpeg -nostdin -v error -y "$@"; }
shoot pano 7740,2796
mkdir -p ../screenshots ../screenshots-6.3
for i in 0 1 2 3 4 5; do
  n=0$((i+1)).png
  ff -i "$T/pano.png" -vf "crop=1290:2796:$((i*1290)):0" -pix_fmt rgb24 ../screenshots/$n
  ff -i ../screenshots/$n -vf "scale=1210:2622:flags=lanczos,crop=1206:2622" -pix_fmt rgb24 ../screenshots-6.3/$n
done
shoot header 5244,2950; ff -i "$T/header.png" -pix_fmt rgb24 ../header/header_5244x2950.png
shoot header 3840,1646; ff -i "$T/header.png" -pix_fmt rgb24 ../header/header_3840x1646.png
