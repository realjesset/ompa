#!/bin/bash
# What crosses the border of a bot's space, each time after the user said yes.
#   border.sh folder PATH                     prints PATH resolved, if it may be opened to a bot
#   border.sh deliver DIR FROM TO [replace]   copies FROM out of the bot's home to TO
#   border.sh forget DIR ID                   the bot was deleted: its container goes, its files go to the Trash
set -u
no() { echo "$*" >&2; exit 1; }
H=$(cd "$HOME" && pwd -P)
expand() { case $1 in "~") echo "$H" ;; "~/"*) echo "$H/${1#"~/"}" ;; *) printf '%s\n' "$1" ;; esac; }

# Settings, keys and the system: not for bots, even if a tired user says yes.
guarded() {
	case $1 in
	/|/Users|/Users/Shared|/home|"$H") no "$1 is too much. Ask for the one folder you need." ;;
	"$H"/.*|"$H"/Library|"$H"/Library/*) no "$1 holds the user's settings and keys, which stay closed to bots in a space of their own." ;;
	"$H"/*|/Volumes/*/*|/private/tmp/*|/Users/Shared/*) ;;
	*) no "$1 is part of the system, which stays closed to bots in a space of their own." ;;
	esac
}

trash() { # PATH
	local name=${1##*/} to n=1
	mkdir -p "$H/.Trash"; to=$H/.Trash/$name
	while [ -e "$to" ]; do n=$((n + 1)); to="$H/.Trash/$name $n"; done
	mv "$1" "$to"
}

case $1 in
folder)
	want=$(expand "$2"); want=${want%/}
	case $want in /*) ;; *) no "Give the absolute path." ;; esac
	[ -d "$want" ] || no "There is no folder $want on the user's Mac."
	real=$(cd "$want" && pwd -P); case $want in /tmp/*) want=/private$want ;; esac
	case $real in *$'\t'*|*$'\n'*|*,*) no "Folders with a comma or tab in their path can't be opened." ;; esac
	guarded "$real"
	# The user read one path on the card, and must not have opened another.
	[ "$real" = "$want" ] || no "$2 leads to $real. Ask for that path, so that the user sees it."
	echo "$real" ;;
deliver)
	home=$(cd "$2/home" && pwd -P) from=$3 to=$(expand "$4")
	case $from in "~/"*) from=${from#"~/"} ;; /home/bot/*) from=${from#/home/bot/} ;; "$home"/*) from=${from#"$home/"} ;; /*) no "\`from\` must be in your home." ;; esac
	src=$home/$from
	[ -e "$src" ] || no "There is no $3 in your home."
	[ -L "${src%/}" ] && no "$3 is a link. Give the file itself."
	where=$(cd "$(dirname "$src")" && pwd -P); src=$where/$(basename "$src")
	case $src in "$home"/*) ;; *) no "\`from\` must be in your home." ;; esac
	case $to in /*) ;; *) no "\`to\` must be an absolute path on the user's Mac." ;; esac
	to=${to%/}; name=$(basename "$to")
	case $name in ''|.|..|/) no "Give the name of a file or folder to deliver." ;; esac
	parent=$(cd "$(dirname "$to")" 2>/dev/null && pwd -P) || no "Choose an existing destination folder: $(dirname "$to") can't be used."
	to=$parent/$name; guarded "$to"
	case $(expand "$4") in /tmp/*) want=/private$(expand "$4") ;; *) want=$(expand "$4") ;; esac
	[ "$to" = "${want%/}" ] || no "That path leads to $to. Ask for that exact path."
	[ -f "$src" ] || [ -d "$src" ] || no "Only files and folders can be delivered."
	if [ -e "$to" ] || [ -L "$to" ]; then
		[ "${5:-}" = replace ] || no "$to is already there. Choose another name, or ask the user whether to replace it and then set \`replace\`."
	fi
	temp=$(mktemp -d "$parent/.ompa-delivery.XXXXXX") || no "Could not stage the delivery."
	trap 'rm -rf "$temp"' EXIT
	cp -RP "$src" "$temp/item" || no "Copying failed."
	if [ -e "$to" ] || [ -L "$to" ]; then
		[ "${5:-}" = replace ] || no "$to appeared while copying. Choose another name."
		trash "$to" || no "The existing item could not be moved to the Trash."
		old=" The one before is in the Trash."
	fi
	mv -n "$temp/item" "$to" && [ ! -e "$temp/item" ] || no "Could not finish the delivery. ${old:-}"
	echo "It is at $to.${old:-}" ;;
forget)
	"$(dirname "$0")/place.sh" drop "$2" "$3"
	mkdir -p "$H/.Trash"; mv "$2/home" "$2/ompa bot $3" 2>/dev/null && [ -n "$(ls -A "$2/ompa bot $3" | grep -v '^\.')" ] && trash "$2/ompa bot $3"
	rm -rf "$2" ;;
esac
