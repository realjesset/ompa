#!/bin/sh
# connect.sh: a line to the engine for a screen that is not omp's, such as ompa's in Tern: engine/protocol.ts on stdin
# and stdout. Starts the engine when none runs, as launch.ts does. It outlives this script and whoever started it.
# Ends with 3 and why on stderr when the engine doesn't start.
# With --engine it becomes the engine itself, or ends when one runs: for engine/login.ts.
here=$(cd "$(dirname "$0")" && pwd -P)
export PI_CODING_AGENT_DIR="${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}"
root=$PI_CODING_AGENT_DIR/ompa
umask 077
mkdir -p "$root" && cd "$root" || exit 3

# Where it listens: a socket's path can't be long, so the engine says (engine/server.ts).
up() { sock=$(cat engine.addr 2>/dev/null) && [ -S "$sock" ] && nc -U "$sock" </dev/null >/dev/null 2>&1; }

engine() { exec omp --mode rpc --no-ui --no-session --no-extensions -e "$here/engine/index.ts" <>engine.in >/dev/null; }
export OMPA_ENGINE=1

if ! up; then
	[ -p engine.in ] || mkfifo engine.in || exit 3
	[ "$1" = --engine ] && engine
	start=engine.start.$$
	set -m # a process group of its own: what ends this script leaves the engine alone
	engine 2>"$start" &
	engine=$!
	set +m
	n=0
	until up; do
		n=$((n + 1))
		# One that ends may have found another screen's engine starting: that one is given its time too.
		if [ $n -gt 300 ] || { ! kill -0 $engine 2>/dev/null && [ $n -gt 50 ]; }; then
			tail -n 12 "$start" >&2
			rm -f "$start"
			exit 3
		fi
		sleep 0.1
	done
	# The engine keeps writing to it under the name launch.ts uses.
	mv "$start" engine.log
fi
[ "$1" = --engine ] || exec nc -U "$sock"
