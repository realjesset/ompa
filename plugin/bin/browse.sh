#!/bin/bash
# One step in a bot's browser.  browse.sh DIR ID open URL | read | look | click REF | fill REF TEXT | press KEY |
#   scroll up|down | back | shot FILE | close          (DIR, ID: as for place.sh)
# On a Mac with Ardia: background tabs in a profile of the bots' own, "ompa", without the user's sign-ins.
# Else, and for pages served inside the bot's space: headless Chromium in its container.
set -u
here=$(cd "$(dirname "$0")" && pwd)
D=$(cd "$1" && pwd -P) ID=$2 act=$3; shift 3
PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
PROFILE=ompa
case ${OMPA_KIND:-} in
mac) kind=mac ;;
container) kind=container ;;
*) kind=$("$here/place.sh" kind "$D" "$ID" | cut -f1) ;;
esac

ardia_cmd() { command -v ardia || { a=/Applications/Ardia.app/Contents/Resources/bin/ardia; [ -x $a ] && echo $a; }; }
A=$(ardia_cmd)
running() { [ -n "$A" ] && pgrep -x Ardia >/dev/null; }

# Whether URL is on the public internet, going by its name.
public() {
	local h; h=$(printf %s "$1" | sed -E 's#^https?://##; s#[/?\#].*##; s#^.*@##; s#:[0-9]*$##' | tr 'A-Z' 'a-z')
	case $h in *.local|*.localhost|*.internal|*.lan|*.home|*.arpa) return 1 ;; esac
	case $h in 10.*|127.*|0.*|169.254.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) printf %s "$h" | grep -qE '^[0-9.]+$' && return 1 ;; esac
	printf %s "$h" | grep -qE '^([a-z0-9_-]+\.)+[a-z][a-z0-9-]+\.?$|^[0-9]{1,3}(\.[0-9]{1,3}){3}$'
}

mac() {
	export AGENT_BROWSER_SESSION="ompa-$ID-$(printf %s "$D" | cksum | cut -d' ' -f1)"
	case $act in
	open)
		if ! running; then open -ga Ardia; for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do sleep 1; "$A" call profiles.list >/dev/null 2>&1 && break; done; fi
		"$A" call profiles.list 2>/dev/null | grep -qE "^ +name: $PROFILE\$" || "$A" call profiles.create -p name=$PROFILE -p color=green -p icon=🤖 >/dev/null || return
		# A page is opened in the bots' profile each time: a later open would else stay in the tab it finds.
		"$A" browse close >/dev/null 2>&1
		"$A" browse open "$1" --profile $PROFILE ;;
	read) "$A" browse read ;;
	look) "$A" browse snapshot -i ;;
	click) "$A" browse click "$1" ;;
	fill) "$A" browse fill "$1" "$2" ;;
	press) "$A" browse press "$1" ;;
	scroll) "$A" browse scroll "$1" 700 ;;
	back) "$A" browse back ;;
	shot) "$A" browse screenshot "$1" ;;
	close) "$A" browse close ;;
	esac
}

inside() { "$here/place.sh" exec "$D" "$ID" "~" "${SECS:-60}" env AGENT_BROWSER_ARGS=--no-sandbox AGENT_BROWSER_EXECUTABLE_PATH=/usr/bin/chromium "$@"; }
container() {
	case $act in
	open)
		inside sh -c 'command -v agent-browser' >/dev/null 2>&1 || {
			SECS=600 inside sh -c '(apt-get update -qq && apt-get install -y -qq --no-install-recommends chromium nodejs npm ca-certificates && npm i -g agent-browser) >/tmp/browser-setup.log 2>&1 || { tail -5 /tmp/browser-setup.log; exit 1; }' || return; }
		inside agent-browser open "$1" && inside agent-browser snapshot -i ;;
	read) inside agent-browser get text body ;;
	look) inside agent-browser snapshot -i ;;
	scroll) inside agent-browser scroll "$1" 700 ;;
	shot) inside sh -c 'agent-browser screenshot /tmp/shot.png >/dev/null && cat /tmp/shot.png' > "$1" ;;
	*) inside agent-browser "$act" "$@" ;;
	esac
}

if [ "$act" = open ]; then
	case $1 in http://*|https://*) ;; *) echo "Only http and https pages can be opened." >&2; exit 1 ;; esac
	if [ -n "$A" ] && [ "${OMPA_KIND:-}" != container ] && [ "${OMPA_BROWSER:-auto}" != inside ] && { public "$1" || [ "$kind" = mac ]; }; then use=mac
	elif [ "$kind" = container ]; then use=container
	elif [ -z "$A" ]; then echo "There is no browser for you on this Mac: it has neither Ardia nor a container engine. Read pages with curl, or tell the user that installing either one gives you a browser." >&2; exit 1
	else echo "That address is on the user's own network, which your browser doesn't reach. A server you started yourself: use curl." >&2; exit 1; fi
else
	use=$(cat "$D/browser" 2>/dev/null) || { echo "No page is open. Start with open." >&2; exit 1; }
	if [ "${OMPA_KIND:-}" = container ] && [ "$use" != container ]; then
		echo "Open the page again to use the browser in your container." >&2; exit 1
	fi
fi
if [ "$use" = mac ]; then mac "$@" || exit; else container "$@" || exit; fi
[ "$act" != open ] || echo "$use" > "$D/browser"
