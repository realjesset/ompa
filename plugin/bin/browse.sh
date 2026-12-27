#!/bin/bash
# One step in a bot's browser, with whatever the user has. ompa brings no browser and no browser CLI.
#   browse.sh detect        the browsers and CLIs on this machine, and which to use, as JSON
#   browse.sh DIR ID open URL | read | look | click REF | fill REF TEXT | press KEY |
#     scroll up|down | back | shot FILE | close          (DIR, ID: as for place.sh)
# Runs agent-browser, ardia or playwright-cli, each in a session of the bot's own without the user's sign-ins. Without
# any of them, and for pages served inside the bot's space: headless Chromium in its container.
set -u
here=$(cd "$(dirname "$0")" && pwd)
PATH="$PATH:$HOME/.local/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin"

json_esc() {
	printf %s "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g' | tr '\n' ' '
}

detect_platform() {
	case $(uname -s 2>/dev/null || echo unknown) in
	Darwin) echo macOS ;;
	Linux)
		if grep -qi microsoft /proc/version 2>/dev/null; then echo WSL; else echo Linux; fi ;;
	MINGW*|MSYS*|CYGWIN*) echo Windows ;;
	*) echo unknown ;;
	esac
}

# Find installed host browsers: lines of "ID\tNAME\tENGINE\tPATH"
find_browsers() {
	local plat=$1
	add_b() { [ -e "$4" ] && printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }
	add_cmd() { local p; p=$(command -v "$4" 2>/dev/null) && printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$p"; }
	case $plat in
	macOS)
		app_bin() {
			local app=$1 rel=$2 d
			for d in /Applications "$HOME/Applications" /System/Applications /System/Volumes/Preboot/Cryptexes/App/System/Applications; do
				[ -e "$d/$app/$rel" ] && { echo "$d/$app/$rel"; return 0; }
			done
			return 1
		}
		local p
		p=$(app_bin "Google Chrome.app" "Contents/MacOS/Google Chrome") && add_b chrome "Google Chrome" chromium "$p"
		p=$(app_bin "Chromium.app" "Contents/MacOS/Chromium") && add_b chromium "Chromium" chromium "$p" || add_cmd chromium "Chromium" chromium chromium
		p=$(app_bin "Brave Browser.app" "Contents/MacOS/Brave Browser") && add_b brave "Brave" chromium "$p"
		p=$(app_bin "Microsoft Edge.app" "Contents/MacOS/Microsoft Edge") && add_b edge "Microsoft Edge" chromium "$p"
		p=$(app_bin "Arc.app" "Contents/MacOS/Arc") && add_b arc "Arc" chromium "$p"
		p=$(app_bin "Dia.app" "Contents/MacOS/Dia") && add_b dia "Dia" chromium "$p"
		p=$(app_bin "Ardia.app" "Contents/MacOS/Ardia") && add_b ardia "Ardia" chromium "$p"
		p=$(app_bin "Vivaldi.app" "Contents/MacOS/Vivaldi") && add_b vivaldi "Vivaldi" chromium "$p"
		p=$(app_bin "Opera.app" "Contents/MacOS/Opera") && add_b opera "Opera" chromium "$p"
		p=$(app_bin "Helium.app" "Contents/MacOS/Helium") && add_b helium "Helium" chromium "$p"
		p=$(app_bin "Firefox.app" "Contents/MacOS/firefox") && add_b firefox "Firefox" gecko "$p"
		p=$(app_bin "Zen.app" "Contents/MacOS/zen") && add_b zen "Zen" gecko "$p"
		p=$(app_bin "Safari.app" "Contents/MacOS/Safari") && add_b safari "Safari" webkit "$p"
		p=$(app_bin "Orion.app" "Contents/MacOS/Orion") && add_b orion "Orion" webkit "$p"
		;;
	Linux|WSL)
		add_cmd chrome "Google Chrome" chromium google-chrome || add_cmd chrome "Google Chrome" chromium google-chrome-stable
		add_cmd chromium "Chromium" chromium chromium || add_cmd chromium "Chromium" chromium chromium-browser
		add_cmd brave "Brave" chromium brave-browser || add_cmd brave "Brave" chromium brave
		add_cmd edge "Microsoft Edge" chromium microsoft-edge || add_cmd edge "Microsoft Edge" chromium microsoft-edge-stable
		add_cmd vivaldi "Vivaldi" chromium vivaldi || add_cmd vivaldi "Vivaldi" chromium vivaldi-stable
		add_cmd firefox "Firefox" gecko firefox
		;;
	Windows)
		local pf="${PROGRAMFILES:-C:/Program Files}" pf86="${PROGRAMFILES_X86:-C:/Program Files (x86)}" la="${LOCALAPPDATA:-}"
		add_b edge "Microsoft Edge" chromium "$pf86/Microsoft/Edge/Application/msedge.exe" || add_b edge "Microsoft Edge" chromium "$pf/Microsoft/Edge/Application/msedge.exe"
		add_b chrome "Google Chrome" chromium "$pf/Google/Chrome/Application/chrome.exe" || add_b chrome "Google Chrome" chromium "$la/Google/Chrome/Application/chrome.exe"
		add_b brave "Brave" chromium "$pf/BraveSoftware/Brave-Browser/Application/brave.exe" || add_b brave "Brave" chromium "$la/BraveSoftware/Brave-Browser/Application/brave.exe"
		add_b firefox "Firefox" gecko "$pf/Mozilla Firefox/firefox.exe"
		;;
	esac
}

# First Chromium-family executable suitable for headless CLI driving (excludes Ardia which has its own daemon).
chromium_exec() {
	local browsers=$1
	printf '%s\n' "$browsers" | awk -F'\t' '$3=="chromium" && $1!="ardia" && $1!="arc" && $1!="dia" {print $4; exit}'
}

ardia_cmd() {
	command -v ardia 2>/dev/null && return 0
	local a=/Applications/Ardia.app/Contents/Resources/bin/ardia
	[ -x "$a" ] && { echo "$a"; return 0; }
	return 1
}

# Find installed browser CLIs: lines of "ID\tNAME\tPATH\tDRIVES"
find_clis() {
	local browsers=$1 p chrom_names
	chrom_names=$(printf '%s\n' "$browsers" | awk -F'\t' '$3=="chromium" && $1!="ardia" {if(s!="")s=s", "; s=s $2} END{print s}')
	p=$(command -v agent-browser 2>/dev/null) && printf 'agent-browser\tagent-browser\t%s\t%s\n' "$p" "${chrom_names:-Bundled Chromium}"
	p=$(command -v playwright-cli 2>/dev/null) && printf 'playwright\tplaywright-cli\t%s\t%s\n' "$p" "${chrom_names:-Google Chrome}"
	p=$(ardia_cmd 2>/dev/null) && printf 'ardia\tardia\t%s\tArdia (isolated ompa profile)\n' "$p"
	return 0
}

detect_json() {
	local plat browsers clis engines has_container
	plat=$(detect_platform)
	browsers=$(find_browsers "$plat")
	clis=$(find_clis "$browsers")
	engines=$("$here/place.sh" engines 2>/dev/null || true)
	has_container=false
	[ -n "$engines" ] && has_container=true

	local has_ab="" has_pw="" has_ardia="" first_chrom_name="" first_chrom_id=""
	has_ab=$(printf '%s\n' "$clis" | awk -F'\t' '$1=="agent-browser"{print $3; exit}')
	has_pw=$(printf '%s\n' "$clis" | awk -F'\t' '$1=="playwright"{print $3; exit}')
	has_ardia=$(printf '%s\n' "$clis" | awk -F'\t' '$1=="ardia"{print $3; exit}')
	first_chrom_id=$(printf '%s\n' "$browsers" | awk -F'\t' '$3=="chromium" && $1!="ardia"{print $1; exit}')
	first_chrom_name=$(printf '%s\n' "$browsers" | awk -F'\t' '$3=="chromium" && $1!="ardia"{print $2; exit}')

	# Active backend in auto mode
	local active=none active_label="No browser CLI ready"
	if [ -n "$has_ab" ]; then
		active=agent-browser
		active_label="agent-browser${first_chrom_name:+ ($first_chrom_name)}"
	elif [ -n "$has_ardia" ]; then
		active=ardia
		active_label="Ardia (isolated ompa profile)"
	elif [ -n "$has_pw" ]; then
		active=playwright
		active_label="Playwright CLI"
	elif [ "$has_container" = true ]; then
		active=container
		active_label="Headless Chromium in container"
	fi

	# Platform-tailored recommendation (convenient for bots, isolated sessions, no vendor lock-in)
	local rec_browser rec_cli rec_reason rec_install
	if [ -n "$has_ab" ]; then
		rec_browser="${first_chrom_name:-Chromium}"
		rec_cli="agent-browser"
		rec_reason="Already installed: drives ${first_chrom_name:-Chromium} headlessly with isolated per-bot sessions and compact interactive refs."
		rec_install=""
	elif [ -n "$has_ardia" ] && [ "$plat" = macOS ]; then
		rec_browser="Ardia"
		rec_cli="ardia"
		rec_reason="Already installed on your Mac: uses an isolated 'ompa' profile without touching your personal sign-ins. For cross-platform headless browsing, agent-browser also works."
		rec_install=""
	elif [ -n "$first_chrom_name" ]; then
		rec_browser="$first_chrom_name"
		rec_cli="agent-browser"
		rec_reason="You already have $first_chrom_name on $plat. Installing agent-browser reuses it headlessly in isolated bot sessions with fast snapshot refs and works identically inside containers."
		rec_install="npm i -g agent-browser"
	else
		case $plat in
		macOS)
			rec_browser="Chromium (or Chrome/Brave)"
			rec_cli="agent-browser"
			rec_reason="Best cross-platform bot CLI on macOS: headless, isolated per-bot sessions, and matches container spaces. (If you prefer a Mac desktop browser with built-in isolated CLI profiles, Ardia at ardia.dev is another option.)"
			rec_install="npm i -g agent-browser && agent-browser install"
			;;
		Linux|WSL)
			rec_browser="Chromium"
			rec_cli="agent-browser"
			rec_reason="Lightest and most reliable headless browser stack on Linux; supports isolated per-bot sessions with zero desktop GUI overhead."
			rec_install="npm i -g agent-browser && agent-browser install"
			;;
		Windows)
			rec_browser="Microsoft Edge or Chrome"
			rec_cli="agent-browser"
			rec_reason="Reuses Windows' built-in Edge (or Chrome) headlessly with isolated per-bot sessions and compact interactive refs."
			rec_install="npm i -g agent-browser"
			;;
		*)
			rec_browser="Chromium"
			rec_cli="agent-browser"
			rec_reason="Cross-platform headless browser CLI with isolated bot sessions."
			rec_install="npm i -g agent-browser && agent-browser install"
			;;
		esac
	fi

	# Emit compact JSON
	printf '{"platform":"%s","has_container":%s,"active":"%s","active_label":"%s","browsers":[' \
		"$(json_esc "$plat")" "$has_container" "$(json_esc "$active")" "$(json_esc "$active_label")"
	local first=1 id name eng path drives
	while IFS=$'\t' read -r id name eng path; do
		[ -n "$id" ] || continue
		[ $first -eq 1 ] || printf ','
		first=0
		printf '{"id":"%s","name":"%s","engine":"%s","path":"%s"}' \
			"$(json_esc "$id")" "$(json_esc "$name")" "$(json_esc "$eng")" "$(json_esc "$path")"
	done <<< "$browsers"
	printf '],"clis":['
	first=1
	while IFS=$'\t' read -r id name path drives; do
		[ -n "$id" ] || continue
		[ $first -eq 1 ] || printf ','
		first=0
		printf '{"id":"%s","name":"%s","path":"%s","drives":"%s"}' \
			"$(json_esc "$id")" "$(json_esc "$name")" "$(json_esc "$path")" "$(json_esc "$drives")"
	done <<< "$clis"
	printf '],"recommendation":{"browser":"%s","cli":"%s","reason":"%s","install":"%s"}}\n' \
		"$(json_esc "$rec_browser")" "$(json_esc "$rec_cli")" "$(json_esc "$rec_reason")" "$(json_esc "$rec_install")"
}

if [ "${1:-}" = detect ]; then
	detect_json
	exit 0
fi

D=$(cd "$1" && pwd -P) ID=$2 act=$3; shift 3
PROFILE=ompa
case ${OMPA_KIND:-} in
mac) kind=mac ;;
container) kind=container ;;
*) kind=$("$here/place.sh" kind "$D" "$ID" | cut -f1) ;;
esac

# Whether URL is on the public internet, going by its name.
public() {
	local h; h=$(printf %s "$1" | sed -E 's#^https?://##; s#[/?\#].*##; s#^.*@##; s#:[0-9]*$##' | tr 'A-Z' 'a-z')
	case $h in *.local|*.localhost|*.internal|*.lan|*.home|*.arpa) return 1 ;; esac
	case $h in 10.*|127.*|0.*|169.254.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) printf %s "$h" | grep -qE '^[0-9.]+$' && return 1 ;; esac
	printf %s "$h" | grep -qE '^([a-z0-9_-]+\.)+[a-z][a-z0-9-]+\.?$|^[0-9]{1,3}(\.[0-9]{1,3}){3}$'
}

SESSION="ompa-$ID-$(printf %s "$D" | cksum | cut -d' ' -f1)"

# Backend 1: agent-browser on host (cross-platform, isolated per-bot session, reuses installed Chromium browser)
run_agent_browser() {
	local ab; ab=$(command -v agent-browser 2>/dev/null) || { echo "agent-browser is not installed. Run: npm i -g agent-browser" >&2; return 1; }
	local plat browsers exec_path
	plat=$(detect_platform)
	browsers=$(find_browsers "$plat")
	exec_path=$(chromium_exec "$browsers")
	export AGENT_BROWSER_SESSION="$SESSION"
	[ -n "$exec_path" ] && export AGENT_BROWSER_EXECUTABLE_PATH="$exec_path"
	case $act in
	open) "$ab" open "$1" && "$ab" snapshot -i ;;
	read) "$ab" get text body ;;
	look) "$ab" snapshot -i ;;
	scroll) "$ab" scroll "$1" 700 ;;
	shot) "$ab" screenshot "$1" ;;
	*) "$ab" "$act" "$@" ;;
	esac
}

# Backend 2: user-installed Ardia CLI (never bundled; macOS isolated 'ompa' profile)
run_ardia() {
	local A; A=$(ardia_cmd 2>/dev/null) || { echo "Ardia CLI is not installed on this machine." >&2; return 1; }
	export AGENT_BROWSER_SESSION="$SESSION"
	case $act in
	open)
		if ! pgrep -x Ardia >/dev/null 2>&1; then
			open -ga Ardia
			for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
				sleep 1
				"$A" call profiles.list >/dev/null 2>&1 && break
			done
		fi
		"$A" call profiles.list 2>/dev/null | grep -qE "^ +name: $PROFILE\$" || "$A" call profiles.create -p name=$PROFILE -p color=green -p icon=🤖 >/dev/null || return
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

# Backend 3: user-installed playwright-cli (cross-platform, isolated session)
run_playwright() {
	local exec_path
	exec_path=$(chromium_exec "$(find_browsers "$(detect_platform)")")
	# By itself it only looks for Google Chrome.
	[ -n "$exec_path" ] && export PLAYWRIGHT_MCP_EXECUTABLE_PATH="$exec_path"
	cd "$D" || return # it leaves its snapshots in the folder it runs in
	pw() { playwright-cli -s="$SESSION" "$@"; }
	case $act in
	open) pw open "$1" > "$D/browser.log" 2>&1 || { cat "$D/browser.log" >&2; return 1; }; pw snapshot ;;
	read|look) pw snapshot ;;
	click) pw click "${1#@}" ;;
	fill) pw fill "${1#@}" "$2" ;;
	press) pw press "$1" ;;
	scroll) if [ "$1" = up ]; then pw mousewheel 0 -700; else pw mousewheel 0 700; fi ;;
	back) pw go-back ;;
	shot) pw screenshot --filename="$1" ;;
	close) pw close; rm -rf "$D/.playwright-cli" ;;
	esac
}

# Backend 4: headless Chromium + agent-browser inside the bot's isolated Linux container
inside() { "$here/place.sh" exec "$D" "$ID" "~" "${SECS:-60}" env AGENT_BROWSER_ARGS=--no-sandbox AGENT_BROWSER_EXECUTABLE_PATH=/usr/bin/chromium "$@"; }
run_container() {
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

pick_host_backend() {
	local pref=${OMPA_BROWSER:-auto}
	case $pref in
	agent-browser) command -v agent-browser >/dev/null 2>&1 && { echo agent-browser; return 0; }; return 1 ;;
	ardia) ardia_cmd >/dev/null 2>&1 && { echo ardia; return 0; }; return 1 ;;
	playwright) command -v playwright-cli >/dev/null 2>&1 && { echo playwright; return 0; }; return 1 ;;
	inside|container) return 1 ;;
	auto|*)
		if command -v agent-browser >/dev/null 2>&1; then echo agent-browser; return 0; fi
		if ardia_cmd >/dev/null 2>&1; then echo ardia; return 0; fi
		if command -v playwright-cli >/dev/null 2>&1; then echo playwright; return 0; fi
		return 1 ;;
	esac
}

if [ "$act" = open ]; then
	case $1 in http://*|https://*) ;; *) echo "Only http and https pages can be opened." >&2; exit 1 ;; esac
	rm -f "$D/browser" # when this fails, the next step must not go on in the page before
	host_be=""
	if [ "${OMPA_KIND:-}" != container ] && [ "${OMPA_BROWSER:-auto}" != container ] && [ "${OMPA_BROWSER:-auto}" != inside ] && { public "$1" || [ "$kind" = mac ]; }; then
		host_be=$(pick_host_backend || true)
	fi
	if [ -n "$host_be" ]; then
		use=$host_be
	elif [ "$kind" = container ]; then
		use=container
	else
		plat=$(detect_platform)
		if [ "${OMPA_BROWSER:-auto}" != auto ] && [ "${OMPA_BROWSER:-auto}" != container ] && [ "${OMPA_BROWSER:-auto}" != inside ]; then
			echo "Selected browser CLI '${OMPA_BROWSER}' is not installed. Choose another in ompa Settings › Chat › Browsing, or install it." >&2
			exit 1
		elif [ -z "$(pick_host_backend || true)" ]; then
			echo "No browser CLI is installed on this $plat machine and no container engine is running. Recommended: install agent-browser (npm i -g agent-browser) to drive your existing browser headlessly, or install a container app. Run browser(action=\"detect\") for details." >&2
			exit 1
		else
			echo "That address is on the user's own network, which the host browser won't open for an isolated bot. For a server you started yourself, use curl." >&2
			exit 1
		fi
	fi
else
	use=$(cat "$D/browser" 2>/dev/null) || { echo "No page is open. Start with open." >&2; exit 1; }
	# Backward compatibility for spaces created under 0.4.0 that stored "mac"
	[ "$use" = mac ] && use=$(pick_host_backend || echo ardia)
	if [ "${OMPA_KIND:-}" = container ] && [ "$use" != container ]; then
		echo "Open the page again to use the browser in your container." >&2; exit 1
	fi
fi

case $use in
agent-browser) run_agent_browser "$@" || exit ;;
ardia) run_ardia "$@" || exit ;;
playwright) run_playwright "$@" || exit ;;
container) run_container "$@" || exit ;;
*) echo "Unknown browser backend: $use" >&2; exit 1 ;;
esac
[ "$act" != open ] || echo "$use" > "$D/browser"
