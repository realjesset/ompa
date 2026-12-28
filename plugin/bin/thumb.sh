#!/bin/sh
# thumb.sh FILE: makes the small JPEG FILE.jpg of the picture FILE and prints "WIDTH HEIGHT" of the picture (thumbs.luau).
set -- "$1" $(sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixel/ {printf "%s ", $2}')
[ "${3:-0}" -gt 0 ] 2>/dev/null || exit 1
sips -Z 160 -s format jpeg -s formatOptions 70 "$1" --out "$1.jpg" >/dev/null 2>&1 || exit 1
echo "$2 $3"
