#!/bin/sh
# Prepares one image for a message. attach.sh paste|pick OUT, or attach.sh file OUT PATH.
# Leaves OUT.b64 (what the model gets) and OUT.thumb (a small JPEG), both base64, and prints
# "WIDTH HEIGHT MIME NAME" and, on a second line, the image's file: the user's own, or OUT.png for a picture that
# was only on the clipboard. Exits 1 without output when there is no image, 2 when it can't be read.
here=$(dirname "$0"); out=$2
trap 'rm -f "$out.src" "$out.img" "$out.jpg"' EXIT
case $1 in
paste)
	path=$(osascript -l JavaScript "$here/clip-image.js" "$out.src" 2>/dev/null) || exit 1
	if [ -n "$path" ]; then name=$(basename "$path"); else name="Pasted image"; fi ;;
pick)
	path=$(osascript -e 'POSIX path of (choose file of type {"public.image"} with prompt "Attach an image")' 2>/dev/null) || exit 1
	name=$(basename "$path"); cp "$path" "$out.src" || exit 2 ;;
file) path=$3; name=$(basename "$path"); cp "$path" "$out.src" || exit 2 ;;
esac
# Read dimensions and format in a single sips invocation.
info=$(sips -g pixelWidth -g pixelHeight -g format "$out.src" 2>/dev/null | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} /format:/{f=$2} END{print w, h, f}')
set -- $info
w=${1:-0} h=${2:-0} fmt=${3:-}
[ "$h" -gt 0 ] 2>/dev/null || exit 2
if [ -z "$path" ]; then
	path=$out.png
	if [ "$fmt" = png ]; then cp "$out.src" "$path" || exit 2; else sips -s format png "$out.src" --out "$path" >/dev/null 2>&1 || exit 2; fi
fi
# Skip re-encoding images that are already PNG/JPEG within the 1568px and 1.5MB limits.
raw_size=$(stat -f %z "$out.src" 2>/dev/null || echo 9999999)
if [ "$w" -le 1568 ] && [ "$h" -le 1568 ] && [ "$raw_size" -le 1500000 ] && { [ "$fmt" = png ] || [ "$fmt" = jpeg ]; }; then
	cp "$out.src" "$out.raw" || exit 2
	mime=$([ "$fmt" = jpeg ] && echo image/jpeg || echo image/png)
else
	if [ "$w" -gt 1568 ] || [ "$h" -gt 1568 ]; then
		sips -Z 1568 -s format png "$out.src" --out "$out.raw" >/dev/null 2>&1 || exit 2
	else
		sips -s format png "$out.src" --out "$out.raw" >/dev/null 2>&1 || exit 2
	fi
	mime=image/png
	if [ "$(stat -f %z "$out.raw")" -gt 1500000 ]; then
		sips -s format jpeg -s formatOptions 85 "$out.raw" --out "$out.jpg" >/dev/null 2>&1 && mv "$out.jpg" "$out.raw" && mime=image/jpeg
	fi
	set -- $(sips -g pixelWidth -g pixelHeight "$out.raw" 2>/dev/null | awk '/pixel/ {printf "%s ", $2}')
	w=${1:-$w} h=${2:-$h}
fi
sips -Z 160 -s format jpeg -s formatOptions 70 "$out.raw" --out "$out.thumb.jpg" >/dev/null 2>&1 || exit 2
printf '%s %s %s %s\n%s\n' "$w" "$h" "$mime" "$name" "$path"
