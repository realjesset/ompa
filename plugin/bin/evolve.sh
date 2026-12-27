#!/bin/bash
# Lets bots change ompa itself, and keeps those changes through updates.
# DATA/source is a git repository of the plugin: branch `shipped` is the release as installed, `mine` has the user's
# changes on top, one commit each. DIR is the installed plugin.
#   evolve.sh sync DATA DIR            after every start; prints one of
#       same | linked | release VERSION | merged VERSION | clash VERSION FILES      (tab-separated)
#   evolve.sh source DATA DIR          the code to work on, as a tar
#   evolve.sh stage DATA DIR < TAR     takes a changed copy in; prints the changed files, and leaves DATA/staged.diff
#   evolve.sh apply DATA DIR TITLE     tries the staged copy in a hidden Tern, then installs it. If it does not start,
#                                      the version before comes back. Prints ok | same | trial WHY | back WHY
#   evolve.sh show DATA COMMIT         one change as a patch
#   evolve.sh list DATA                the changes, newest first: COMMIT, DATE, TITLE
#   evolve.sh undo DATA DIR COMMIT     takes one change out; prints as `apply`, or clash
#   evolve.sh reset DATA DIR           back to the release; the old changes stay in branch `old-N`
# The user's git settings are ignored. The bot's copy only ever passes through a tar: git never runs inside it.
set -u
verb=$1 DATA=$2 DIR=${3:-}
S=$DATA/source
export COPYFILE_DISABLE=1 # no ._ files in a tar
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=ompa GIT_AUTHOR_EMAIL=ompa@localhost GIT_COMMITTER_NAME=ompa GIT_COMMITTER_EMAIL=ompa@localhost
PATH="/Applications/Tern.app/Contents/MacOS:$PATH:/opt/homebrew/bin:/usr/local/bin" # Homebrew has another program called tern
g() { git -C "$S" -c core.hooksPath=/dev/null -c core.fsmonitor=false -c commit.gpgsign=false "$@"; }
say() { local IFS=$'\t'; echo "$*"; }
version() { sed -n 's/^version = "\(.*\)"/\1/p' "$1/plugin.toml"; }

# Not part of the plugin: Tern's note of where it came from, its types file, and Finder's.
EXTRA=(--exclude .git --exclude .tern-origin.json --exclude tern.d.luau --exclude .DS_Store)
mirror() { rsync -a --delete --checksum "${EXTRA[@]}" "$1/" "$2/"; }
alike() { [ -z "$(rsync -rcn --delete --itemize-changes "${EXTRA[@]}" "$1/" "$2/" | grep -v '^\.')" ]; }
# A plugin that is linked is somebody's own checkout: their git looks after it.
linked() { [ "$(basename "$(dirname "$DIR")")" != plugins ]; }
save() { g add -A && { g diff --cached --quiet || g commit -qm "$1"; }; }
# The changes that count: neither those taken out again, nor the commits that did it (“Undo COMMIT”).
list() {
	[ -d "$S/.git" ] || return 0
	g log --no-merges --date=short --format='%H%x09%ad%x09%s' shipped..mine | awk -F'\t' '$3 ~ /^Undo [0-9a-f]+$/ {gone[substr($3,6)]=1; next} !($1 in gone)'
}

sync() {
	linked && { say linked; return; }
	if [ ! -d "$S/.git" ]; then
		mkdir -p "$S"; git init -q -b shipped "$S"; mirror "$DIR" "$S"; save "$(version "$DIR")"; g checkout -q -b mine; say same; return
	fi
	g merge --abort 2>/dev/null; g checkout -qf mine; g clean -qfd
	alike "$DIR" "$S" && { say same; return; }
	g checkout -qf shipped
	if ! alike "$DIR" "$S"; then mirror "$DIR" "$S"; save "$(version "$DIR")"; fi
	local v had; v=$(version "$DIR") had=$(list | grep -c .)
	g checkout -qf mine
	if [ "$had" = 0 ]; then g reset -q --hard shipped; say release "$v"; return; fi
	if g merge -q -m "Update to $v" shipped >/dev/null 2>&1; then say merged "$v" "$had"; return; fi
	local files; files=$(g diff --name-only --diff-filter=U | tr '\n' ' ')
	g merge --abort; say clash "$v" "$files"
}

stage() {
	rm -rf "$DATA/staged"; mkdir -p "$DATA/staged"
	tar -xf - -C "$DATA/staged" || { echo "The copy could not be read." >&2; return 1; }
	rm -rf "$DATA/staged/.git"
	[ -z "$(find "$DATA/staged" \( ! -type f ! -type d \) -o \( -type f -links +1 \) | head -1)" ] || { echo "Links and special files are not allowed." >&2; return 1; }
	[ "$(du -sk "$DATA/staged" | cut -f1)" -lt 8192 ] || { echo "It is larger than 8 MB: leave out what is not the plugin." >&2; return 1; }
	grep -qx 'id = "ompa"' "$DATA/staged/plugin.toml" 2>/dev/null || { echo "plugin.toml is missing, or its id changed." >&2; return 1; }
	# The release sets the version, so that an update never clashes there.
	sed -i '' "s/^version = .*/version = \"$(version "$DIR")\"/" "$DATA/staged/plugin.toml" 2>/dev/null || sed -i "s/^version = .*/version = \"$(version "$DIR")\"/" "$DATA/staged/plugin.toml"
	(cd "$DATA" && rm -rf now && mkdir now && rsync -a "${EXTRA[@]}" "$DIR/" now/ && git diff --binary --no-index --no-ext-diff --no-textconv --no-color now staged > staged.diff; rm -rf now)
	sed -n 's#^diff --git a/\(.*\) b/.*#\1#p' "$DATA/staged.diff" | sed 's#^now/##; s#^staged/##' | sort -u
}

# Starts DATA/staged in a Tern without a window, away from the user's data, and opens a bot's chat in it.
trial() {
	local W log ok= n; W=$(mktemp -d /tmp/ompa-trial.XXXXXX)
	mkdir -p "$W/cfg" "$W/home"; cp -R "$1" "$W/ompa"; log=$W/log
	(
		unset TERN_PANE TERN_WINDOW_KEY TERN_PANE_SOCKET
		export TERN_CONFIG_DIR=$W/cfg TERN_DAEMON_SOCKET=$W/d.sock STENCIL_LOG_DIR=$W/logs OMPA_HOME=$W/home OMPA_TRIAL=1
		c() { tern ctl --control "$W/c" "$@" 2>/dev/null; }
		have() { c tree "$1" | grep -q '"count":[1-9]'; }
		cd "$W"; tern serve --control "$W/c" --out "$W/shots" > "$log" 2>&1 & pid=$!
		( sleep 90; kill $pid ) >/dev/null 2>&1 & clock=$!
		until [ -S "$W/c" ] || ! kill -0 $pid 2>/dev/null; do sleep 0.2; done
		[ -S "$W/c" ] || { echo "the hidden Tern for the trial did not start, which is not the change's fault:" > "$W/why"; exit; }
		c plugins load "$W/ompa" >> "$log"
		B=".plugin-mount[data-plugin='ompa'][data-ui='toggle'] button"
		row=".bots-side-list > .bots-row:first-of-type"
		step() { local n=0; until have "$1"; do n=$((n + 1)); [ $n -gt 60 ] && { echo "$2" > "$W/why"; return 1; }; c wait 200 >/dev/null; sleep 0.1; done; }
		if step "$B" "the Bots button does not appear"; then
			if have .mdl-cancel; then c click .mdl-cancel >> "$log"; fi
			if ! have "$row"; then c click "$B" >> "$log"; fi
			if step "$row" "the team list does not open"; then
				c wait 350 >/dev/null
				for _ in 1 2 3; do
					have .bots.on && break
					c click "$row" >> "$log"
					c wait 1000 >/dev/null
				done
				step ".bots-draft, .bots-mode" "a bot's chat does not open" && touch "$W/ok"
			fi
		fi
		c quit >/dev/null; kill $clock 2>/dev/null; wait $pid 2>/dev/null
	) >/dev/null 2>&1
	local why; why=$(cat "$W/logs"/*.log "$log" 2>/dev/null | grep -E 'ERROR|failed to load|exceeded|ompa.*(failed|error)' | grep -v 'stencil_login' | head -3 | cut -c1-400 | tr '\n\t' '  ')
	[ -f "$W/ok" ] && [ -z "$(printf %s "$why" | grep -E 'failed to load')" ] && ok=1
	[ -n "$ok" ] || say trial "$(cat "$W/why" 2>/dev/null) $why"
	pkill -f "daemon --socket $W/d.sock" 2>/dev/null; rm -rf "$W"
	[ -n "$ok" ]
}

put() { # FROM: makes the installed plugin equal to it, in one step where it can
	if linked; then mirror "$1" "$DIR"; return; fi
	local P; P=$(dirname "$DIR"); rm -rf "$P/.ompa-new" "$P/.ompa-old"
	cp -R "$1" "$P/.ompa-new" && rm -rf "$P/.ompa-new/.git" || return
	if [ -f "$DIR/.tern-origin.json" ]; then
		cp "$DIR/.tern-origin.json" "$P/.ompa-new/" || return
	fi
	mv "$DIR" "$P/.ompa-old" || return
	if ! mv "$P/.ompa-new" "$DIR"; then
		mv "$P/.ompa-old" "$DIR"
		return 1
	fi
	rm -rf "$P/.ompa-old"
}

# Installs FROM and waits for ompa to say that it is up (host.luau writes DATA/alive when the team is loaded).
install() {
	local n=0
	rm -rf "$DATA/before"; mkdir -p "$DATA/before"; mirror "$DIR" "$DATA/before"
	rm -f "$DATA/alive"; put "$1" || { put "$DATA/before"; say back "it could not be written"; return 1; }
	until [ -f "$DATA/alive" ]; do
		n=$((n + 1)); sleep 0.5
		[ $n = 24 ] && tern plugin reload ompa >/dev/null 2>&1 # its folder watch missed it
		if [ $n -gt 80 ]; then
			put "$DATA/before" && tern plugin reload ompa >/dev/null 2>&1
			say back "ompa did not come up with it"
			return 1
		fi
	done
}

apply() { # TITLE
	[ -f "$DATA/staged/plugin.toml" ] || { say trial "nothing is staged"; return; }
	alike "$DATA/staged" "$DIR" && { say same; return; }
	trial "$DATA/staged" || return
	install "$DATA/staged" || return
	if ! linked; then
		g checkout -qf mine
		# After a clash this copy is what brings the two together.
		g merge-base --is-ancestor shipped mine || g merge -q -s ours -m "Update to $(version "$DIR")" shipped >/dev/null
		mirror "$DATA/staged" "$S"; save "$1"; fi
	say ok
}

case $verb in
sync) sync ;;
source) tar -C "$DIR" --exclude .git --exclude .tern-origin.json --exclude .DS_Store -cf - . ;;
stage) stage ;;
list) list ;;
show) g show --no-color --no-ext-diff --no-textconv --format='%s%n' "$3" ;;
# What follows replaces the folder this script is in, so it runs from a copy. It also restarts the plugin that asked, so
# what came of it is left in DATA/outcome.
apply|undo|reset|settle)
	if [ -z "${OMPA_COPY:-}" ]; then cp "$0" "$DATA/evolve-run.sh"; OMPA_COPY=1 exec bash "$DATA/evolve-run.sh" "$@"; fi
	rm -f "$DATA/outcome"
	{
	case $verb in
	apply) apply "$4" ;;
	settle) # installs `mine` after `sync` said merged; the release stays when that does not work
		trial "$S" && install "$S" && say ok ;;
	undo)
		g checkout -qf mine; at=$(g rev-parse HEAD)
		g revert --no-commit "$4" >/dev/null 2>&1 || { g revert --abort 2>/dev/null; g reset -q --hard "$at"; say clash; }
		if ! g diff --cached --quiet; then g commit -qm "Undo $4"; fi
		if [ "$(g rev-parse HEAD)" = "$at" ]; then :; elif trial "$S" && install "$S"; then say ok; else g reset -q --hard "$at"; fi ;;
	reset)
		n=1; while g rev-parse -q --verify "old-$n" >/dev/null; do n=$((n + 1)); done
		g checkout -qf mine; g branch "old-$n"; g reset -q --hard shipped
		if install "$S"; then say ok; else g reset -q --hard "old-$n"; fi ;;
	esac
	} > "$DATA/outcome.tmp"
	mv "$DATA/outcome.tmp" "$DATA/outcome"; cat "$DATA/outcome" ;;
*) echo "evolve.sh: no such verb: $verb" >&2; exit 64 ;;
esac
