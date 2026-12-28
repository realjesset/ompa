#!/bin/bash
# A bot's own space: a container in the engine this machine already has, else a macOS sandbox around one folder.
#   place.sh engines                         every engine found: NAME, up|down, CLI, SOCKET (tab-separated)
#   place.sh kind DIR ID                     only chooses what it will be, prints the same
#   place.sh make DIR ID                     gets it ready, prints "KIND<tab>NAME"; run before the first command
#   place.sh exec DIR ID CWD SECONDS CMD...  runs CMD there, with this script's stdin; status 124 when time ran out
#   place.sh remake DIR ID                   takes over changed folders; what is installed stays
#   place.sh drop DIR ID                     removes the container and its image; the folder is the caller's
# DIR holds home/ (the bot's), kind (what `make` chose, for good) and folders (lines "ro|rw<tab>PATH", the user's).
# OMPA_KIND=container requires an engine. OMPA_KIND=mac runs CMD unconfined for a bot the user moved onto the Mac.
# Only `home` is ever written by the bot, so nothing else in DIR may be taken from there.
set -u
here=$(cd "$(dirname "$0")" && pwd)
BASE=${OMPA_IMAGE:-debian:stable-slim}
TAB=$(printf '\t')
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin"

app() { for d in /Applications "$HOME/Applications"; do [ -d "$d/$1.app" ] && { echo "$d/$1.app"; return; }; done; return 1; }

# Any Docker client talks to any of these engines, so the first one found does.
client() {
	command -v docker && return
	for c in "$HOME/.orbstack/bin/docker" "$HOME/.dory/bin/docker" "$HOME/.rd/bin/docker" "$HOME/.docker/bin/docker" \
		"$(app Kiri)/Contents/Resources/bin/docker" "$(app OrbStack)/Contents/MacOS/xbin/docker" "$(app Docker)/Contents/Resources/bin/docker"; do
		[ -x "$c" ] && { echo "$c"; return; }
	done
	return 1
}

within() { # SECONDS CMD...: macOS has no timeout
	local s=$1; shift
	"$@" & local p=$!
	( sleep "$s"; kill -9 $p ) >/dev/null 2>&1 & local w=$!
	wait $p 2>/dev/null; local r=$?
	kill $w 2>/dev/null; wait $w 2>/dev/null
	return $r
}
answers() { [ -S "$2" ] && within 6 "$1" -H "unix://$2" version >/dev/null 2>&1; }

engines() {
	local docker seen=" " ctx
	docker=$(client)
	one() { # NAME SOCKET INSTALLED
		case $seen in *" $2 "*) return ;; esac
		[ -n "$docker" ] || return
		if answers "$docker" "$2"; then printf '%s\tup\t%s\t%s\n' "$1" "$docker" "$2"; seen="$seen$2 "
		elif [ -n "$3" ]; then printf '%s\tdown\t%s\t%s\n' "$1" "$docker" "$2"; seen="$seen$2 "; fi
	}
	one OrbStack "$HOME/.orbstack/run/docker.sock" "$(app OrbStack)"
	one Kiri "$HOME/.kiri/run/docker.sock" "$(app Kiri || command -v kiri)"
	one Dory "$HOME/.dory/dory.sock" "$(app Dory)"
	one Docker "$HOME/.docker/run/docker.sock" "$(app Docker)"
	one Colima "$HOME/.colima/default/docker.sock" "$(command -v colima)"
	one "Rancher Desktop" "$HOME/.rd/docker.sock" "$(app 'Rancher Desktop')"
	if [ -n "$docker" ]; then # whatever else the user points docker at, on this machine
		ctx=${DOCKER_HOST:-$(within 6 "$docker" context inspect -f '{{.Endpoints.docker.Host}}' 2>/dev/null)}
		case $ctx in unix://*) one Docker "${ctx#unix://}" "" ;; esac
	fi
	one Docker /var/run/docker.sock ""
	one Docker "${XDG_RUNTIME_DIR:-/nowhere}/docker.sock" ""
	if command -v podman >/dev/null; then
		if within 6 podman info >/dev/null 2>&1; then printf 'Podman\tup\t%s\t-\n' "$(command -v podman)"; else printf 'Podman\tdown\t%s\t-\n' "$(command -v podman)"; fi
	fi
}

start() { # NAME: starts an engine that is installed but not running
	case $1 in
	Kiri) k=$(command -v kiri || echo "$(app Kiri)/Contents/MacOS/kiri"); "$k" engine start ;;
	Colima) colima start ;;
	Podman) podman machine start ;;
	*) open -ga "$1" ;;
	esac >/dev/null 2>&1
}

up() { if [ "$SOCK" = - ]; then within 6 "$CLI" info >/dev/null 2>&1; else answers "$CLI" "$SOCK"; fi; }
engine() { if [ "$SOCK" = - ]; then "$CLI" "$@"; else "$CLI" -H "unix://$SOCK" "$@"; fi; }

# Reads `kind`: KIND, NAME, CLI, SOCK. The client may have moved with an update, the engine stays.
known() {
	[ "${OMPA_KIND:-}" = mac ] && { KIND=mac NAME=mac CLI=- SOCK=-; return; }
	[ -f "$D/kind" ] || return 1
	IFS=$TAB read -r KIND NAME CLI SOCK < "$D/kind"
	[ "${OMPA_KIND:-}" != container ] || [ "$KIND" = container ] || return 1
	[ "$KIND" != container ] || [ "$SOCK" = - ] || [ -x "$CLI" ] || CLI=$(client)
}

choose() {
	[ "${OMPA_KIND:-}" = sandbox ] || {
		local list; list=$(engines)
		line=$(printf '%s\n' "$list" | awk -F'\t' '$2=="up"{print;exit}')
		[ -n "$line" ] || line=$(printf '%s\n' "$list" | awk -F'\t' '$2=="down"{print;exit}')
	}
	if [ -n "${line:-}" ]; then
		printf 'container\t%s\t%s\t%s\n' "$(echo "$line" | cut -f1)" "$(echo "$line" | cut -f3)" "$(echo "$line" | cut -f4)" > "$D/kind"
	elif [ "${OMPA_KIND:-}" != container ] && [ "$(uname)" = Darwin ]; then
		printf 'sandbox\tmacOS\t-\t-\n' > "$D/kind"
	else
		echo "No container engine was found. Open or install a supported container app, then try again." >&2; return 3
	fi
	known
}

box() { echo "ompa-$ID-$(printf %s "$D" | cksum | cut -d' ' -f1)"; }
image() { echo "ompa-space/$(box)"; }
shape() { cksum < "$D/folders" | cut -d' ' -f1; }

run_new() { # IMAGE
	local args=()
	while IFS=$TAB read -r how path; do
		[ -n "$path" ] && args+=(--mount "type=bind,source=$path,target=$path$([ "$how" = rw ] || echo ,readonly)")
	done < "$D/folders"
	engine run -d --init --name "$(box)" --hostname "$ID" --label "dev.ompa.space=$D" --label "dev.ompa.folders=$(shape)" \
		--security-opt no-new-privileges --cap-drop NET_RAW --cap-drop MKNOD --pids-limit 2048 --memory "${OMPA_MEMORY:-4g}" \
		--mount "type=bind,source=$D/home,target=/home/bot" -e HOME=/home/bot -e LANG=C.UTF-8 -w /home/bot \
		"${args[@]+"${args[@]}"}" "$1" sleep infinity >/dev/null
}

look() { within 6 engine inspect -f '{{.State.Running}} {{index .Config.Labels "dev.ompa.folders"}}' "$BOX" 2>/dev/null; }

# Sees to it that the container runs and has the user's folders as they are now. `box` then says so to place.luau: the
# container's name, and under it the folders it was made with.
ensure() {
	local state have open
	[ "$KIND" = container ] || return 0
	BOX=$(box) open=$(cat "$D/folders")
	state=$(look) || state=
	if [ -z "$state" ] && ! up; then
		start "$NAME"
		local n=0
		until up; do n=$((n + 1)); [ $n -gt 60 ] && { echo "$NAME did not start. Open it once, then try again." >&2; return 4; }; sleep 1; done
		state=$(look) || state=
	fi
	get "$state" || return
	printf '%s\n%s\n' "$BOX" "$open" > "$D/box"
}

get() { # STATE, as `look` prints it
	local state=$1 have=${1#* }
	if [ -n "$state" ] && [ "$have" != "$(shape)" ]; then
		# Mounts are fixed for a container's life: keep what is installed in an image and go on from that.
		engine commit "$(box)" "$(image)" >/dev/null && engine rm -f "$(box)" >/dev/null || return 5
		state=
	fi
	case $state in
	true*) return 0 ;;
	false*) engine start "$(box)" >/dev/null && return 0; return 5 ;;
	esac
	if engine image inspect "$(image)" >/dev/null 2>&1; then run_new "$(image)"; return; fi
	engine image inspect "$BASE" >/dev/null 2>&1 || engine pull -q "$BASE" >/dev/null || return 5
	run_new "$BASE" || return 5
	# A new engine, or the image is gone: the bot's own recipe brings its tools back.
	if [ -f "$D/setup.sh" ]; then engine exec -i "$(box)" bash -s < "$D/setup.sh" >/dev/null 2>&1; fi
	return 0
}

quoted() { printf %s "$1" | sed 's/[\\"]/\\&/g'; }
profile() {
	cat "$here/place.sb"
	while IFS=$TAB read -r how path; do
		[ -n "$path" ] || continue
		printf '(allow file-read* (subpath "%s"))\n' "$(quoted "$path")"
		[ "$how" = rw ] && printf '(allow file-write* (subpath "%s"))\n' "$(quoted "$path")"
	done < "$D/folders"
	# Tools the user has under their home folder: programs only, never their settings or keys.
	for t in .bun/bin .cargo/bin .rustup/toolchains .nvm/versions .local/share/mise/installs .deno/bin .pyenv/versions go/bin; do
		[ -d "$HOME/$t" ] && printf '(allow file-read* (subpath "%s"))\n' "$(quoted "$HOME/$t")"
	done
}

inside() { # CWD CMD...
	local cwd=$1; shift
	if [ "$KIND" = container ]; then
		# Its own process group, noted by the id of this call, so stopping reaches all of it. The outer shell stays to
		# remove that note.
		engine exec -i -w "$cwd" "$BOX" sh -c 'exec 9>&2; setsid -w sh -c "echo \$\$ > /tmp/.ompa.'$$'; exec \"\$@\" 2>&9 9>&-" sh "$@" 2>/dev/null; s=$?; rm -f /tmp/.ompa.'$$'; exit $s' sh "$@"
	elif [ "$KIND" = mac ]; then
		cd "$cwd" && "$@"
	else
		profile > "$D/profile.sb"
		local bins=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
		for b in "$HOME/.bun/bin" "$HOME/.cargo/bin" "$HOME/.local/share/mise/installs"/*/*/bin; do [ -d "$b" ] && bins="$bins:$b"; done
		cd "$cwd" 2>/dev/null || { echo "No such folder in the bot's space: $cwd" >&2; return 1; }
		env -i HOME="$D/home" USER=bot TMPDIR="$D/home/.tmp" LANG=en_US.UTF-8 PATH="$D/home/.local/bin:$D/home/bin:$bins" \
			CURL_CA_BUNDLE="$(for c in /opt/homebrew/etc/ca-certificates/cert.pem /etc/ssl/cert.pem; do [ -f $c ] && { echo $c; break; }; done)" \
			/usr/bin/sandbox-exec -D "HOME=$D/home" -f "$D/profile.sb" "$@"
	fi
}

verb=${1:-}; shift || true
[ "$verb" = engines ] && { engines; exit; }
[ $# -ge 2 ] || { echo "place.sh: see its first lines" >&2; exit 64; }
mkdir -p "$1/home/.tmp" || exit 1
D=$(cd "$1" && pwd -P); ID=$2; shift 2
[ -f "$D/folders" ] || : > "$D/folders"

case $verb in
kind) known || choose || exit; printf '%s\t%s\n' "$KIND" "$NAME" ;;
make) known || choose || exit; ensure || exit; printf '%s\t%s\n' "$KIND" "$NAME" ;;
remake) known || choose || exit; ensure ;;
drop) known && [ "$KIND" = container ] && up && { engine rm -f "$(box)"; engine rmi "$(image)"; } >/dev/null 2>&1; rm -f "$D/kind" "$D/box"; true ;;
exec)
	known || choose || exit; ensure || exit
	cwd=$1 most=$2; shift 2
	case $cwd in "~"|"~/"*|"") rest=${cwd#"~"}; if [ "$KIND" = container ]; then cwd=/home/bot$rest; else cwd=$D/home$rest; fi ;; esac
	set -m # the command gets a process group of its own
	exec 3<&0 4>&2 2>/dev/null # what this shell says of a stopped job is nobody's business
	inside "$cwd" "$@" <&3 2>&4 &
	job=$!
	stop() {
		[ "$KIND" = container ] && engine exec "$(box)" sh -c 'kill -TERM -$(cat /tmp/.ompa.'$$'); sleep 1; kill -KILL -$(cat /tmp/.ompa.'$$')' >/dev/null 2>&1
		kill -TERM -$job 2>/dev/null; sleep 0.3; kill -KILL -$job 2>/dev/null
	}
	clock=
	trap '[ -n "$clock" ] && kill -TERM -$clock; stop; exit 143' TERM INT HUP
	trap 'late=1; stop' USR1
	( sleep "$most"; kill -USR1 $$ ) >/dev/null 2>&1 & clock=$!
	late=; wait $job; status=$?
	[ -n "$late" ] && { wait $job 2>/dev/null; status=124; }
	kill -TERM -$clock 2>/dev/null
	exit $status ;;
*) echo "place.sh: no such verb: $verb" >&2; exit 64 ;;
esac
