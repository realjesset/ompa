#!/bin/sh
# run.sh COMMAND...: with `tern`, `hc` and `omp` on the PATH, and none of the marks of an agent session Tern itself was
# started from: they would pick another omp profile or make a bot pass for that agent.
# Tern comes first: Homebrew has another program of that name.
PATH="/Applications/Tern.app/Contents/MacOS:$PATH:$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
unset OMP_PROFILE PI_PROFILE PI_CODING_AGENT_DIR PI_CONFIG_DIR PI_CONFIG_FILES PI_TERMINAL_OWNER_PID HC_TERMINAL_ID
exec "$@"
