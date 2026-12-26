#!/bin/sh
# worker.sh BRIEF CONFIG [FLAG...]: an omp session in a Tern tab, started on the task in the file BRIEF (workers.luau),
# with the flags the user's settings ask for.
# Without --allow-home, omp leaves a tab opened in ~ for a temporary directory.
brief=$1 config=$2
shift 2
exec /bin/sh "$(dirname "$0")/run.sh" omp --allow-home --config "$config" "$@" "$(cat "$brief")"
