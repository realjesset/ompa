#!/bin/sh
# engine.sh: ompa itself is a plugin of omp, and this one is its screens in Tern. Puts ompa into omp first when it is
# missing there or older than this half, from the very commit this half came from; then becomes the line to its engine
# (src/connect.sh there). A newer one in omp stays. Run it through run.sh.
# Ends with 127 without omp, 2 when ompa can't be put into omp, 3 when the engine doesn't start; stderr says why.
here=$(cd "$(dirname "$0")/.." && pwd -P)
command -v omp >/dev/null || exit 127

# Linked for development: the omp half is the folder next to this one.
if [ ! -f "$here/.tern-origin.json" ] && [ -f "$here/../src/connect.sh" ]; then
	exec /bin/sh "$here/../src/connect.sh"
fi

mine=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$here/plugin.toml")
# "VERSION<tab>PATH" of ompa in omp, or nothing.
theirs() {
	omp plugin list --json 2>/dev/null | awk -F'"' '
		$2 == "name" { name = $4; version = "" }
		$2 == "version" && version == "" { version = $4 }
		$2 == "path" && name == "ompa" { print version "\t" $4; exit }'
}
older() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]; }

found=$(theirs)
if [ -z "$found" ] || older "${found%%	*}" "$mine"; then
	commit=$(sed -n 's/.*"commit": *"\([0-9a-f]*\)".*/\1/p' "$here/.tern-origin.json" 2>/dev/null)
	[ -n "$commit" ] || { echo "This copy of ompa doesn't say which version it is. Install it again: tern plugin install github.com/realjesset/ompa/plugin --force" >&2; exit 2; }
	echo "ompa: installing" >&2 # engine.luau tells the user
	omp plugin install "github:realjesset/ompa#$commit" >&2 || exit 2
	found=$(theirs)
	[ -n "$found" ] || { echo "omp has no ompa after installing it" >&2; exit 2; }
fi
exec /bin/sh "${found#*	}/src/connect.sh"
