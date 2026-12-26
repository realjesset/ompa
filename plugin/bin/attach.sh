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
size() { sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixel/ {printf "%s ", $2}'; }
set -- $(size "$out.src")
[ "${2:-0}" -gt 0 ] 2>/dev/null || exit 2
if [ -z "$path" ]; then path=$out.png; sips -s format png "$out.src" --out "$path" >/dev/null 2>&1 || exit 2; fi
# Models read no more than about this; sips would also enlarge, so only larger pictures go through it.
if [ "$1" -gt 1568 ] || [ "$2" -gt 1568 ]; then sips -Z 1568 -s format png "$out.src" --out "$out.img"; else sips -s format png "$out.src" --out "$out.img"; fi >/dev/null 2>&1 || exit 2
mime=image/png
if [ "$(stat -f %z "$out.img")" -gt 1500000 ]; then
	sips -s format jpeg -s formatOptions 85 "$out.img" --out "$out.jpg" >/dev/null 2>&1 && mv "$out.jpg" "$out.img" && mime=image/jpeg
fi
set -- $(size "$out.img")
base64 -i "$out.img" | tr -d '\n' > "$out.b64"
sips -Z 160 -s format jpeg -s formatOptions 70 "$out.img" --out "$out.jpg" >/dev/null 2>&1 || exit 2
base64 -i "$out.jpg" | tr -d '\n' > "$out.thumb"
printf '%s %s %s %s\n%s\n' "$1" "$2" "$mime" "$name" "$path"
