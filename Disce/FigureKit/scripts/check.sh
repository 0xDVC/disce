#!/usr/bin/env bash
# Shoots a Disce figure in each phase so you can look at it, at a wide width and at a sidebar width, in light and Night.
# Needs agent-browser.
#
# Usage: check.sh FIGURE.html OUTDIR [PICK] [MID_S] [DONE_S]
#   PICK    which choice to answer, from 0 (default 0: a wrong one shows the most)
#   MID_S   timed figures: seconds after Check for the mid-run shot; pick a moment the run holds on (default 5)
#   DONE_S  timed figures: seconds after Check when the run has finished (default 10)
# A stepped figure (one with steps) is shot after each step instead, and MID_S and DONE_S are ignored.
# Runs Disce's check (assets/check.js) on the figure and prints what it finds, then writes OUTDIR/{wide,side}-ask.png, -retry.png (when PICK is wrong), -run.png (timed) or -step-N.png (stepped),
# -done.png, then side-done-night.png and wide-ask-night.png, and prints any page errors.
set -euo pipefail
if [ $# -lt 2 ] || [ "$1" = "--help" ]; then sed -n '2,11p' "$0"; exit 1; fi
FIG=$(realpath "$1"); OUT=$2; PICK=${3:-0}; MID=${4:-5}; DONE=${5:-10}
mkdir -p "$OUT"
# Off Apple, ui-serif and system-ui fall back to DejaVu. Stand Source Serif 4 and Inter in for New York and SF when the
# machine has them, so the shots show the type the app will.
STAND_IN="const st = document.createElement('style'); st.textContent = \":root { --serif: 'Source Serif 4', Georgia, serif; --sans: Inter, 'Helvetica Neue', sans-serif; --rounded: Inter, sans-serif }\"; document.head.appendChild(st); 1"
open_fig() { # width
	agent-browser open "file://$FIG" >/dev/null
	agent-browser set viewport "$1" 1000 2 >/dev/null
	agent-browser eval "$STAND_IN" >/dev/null
}
shoot() { # width tag
	local W=$1 TAG=$2
	open_fig "$W"
	agent-browser wait 300 >/dev/null
	agent-browser screenshot --full "$OUT/$TAG-ask.png" >/dev/null
	agent-browser click ".fig-choice[data-i=\"$PICK\"]" >/dev/null
	agent-browser click '[data-act="check"]' >/dev/null
	# A wrong first pick gets its hint and one more try: shoot that, then take the first choice still open.
	if [ "$(agent-browser eval "!!document.querySelector('.fig-tried')")" = "true" ]; then
		agent-browser wait 400 >/dev/null
		agent-browser screenshot --full "$OUT/$TAG-retry.png" >/dev/null
		agent-browser click '.fig-choice:not(:disabled)' >/dev/null
		agent-browser click '[data-act="check"]' >/dev/null
	fi
	if [ "$(agent-browser eval "!!document.querySelector('[data-act=next]')")" = "true" ]; then
		local n=1
		while [ "$(agent-browser eval "!!document.querySelector('[data-act=next]')")" = "true" ]; do
			sleep 1.8
			agent-browser screenshot --full "$OUT/$TAG-step-$n.png" >/dev/null
			agent-browser click '[data-act="next"]' >/dev/null
			n=$((n + 1))
		done
		sleep 0.5
	else
		sleep "$MID"
		agent-browser screenshot --full "$OUT/$TAG-run.png" >/dev/null
		sleep "$(python3 -c "print(max(0, $DONE - $MID))")"
	fi
	agent-browser screenshot --full "$OUT/$TAG-done.png" >/dev/null
}
# Disce's own check, the one every figure its model writes must pass, on the figure's script.
KIT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT_JSON=$(python3 -I -c '
import json, sys
h = open(sys.argv[1]).read()
try: print(json.dumps(h.split("((P) => {\n")[1].split("\n\t})(DisceParts))")[0]))
except IndexError: print("null")' "$FIG")
if [ "$SCRIPT_JSON" = null ]; then
	echo "Check: skipped, since the page doesn't mount its figure as ((P) => { … })(DisceParts)."
else
	open_fig 760
	agent-browser eval "document.head.insertAdjacentHTML('beforeend', '<style>.fig { max-width: none }</style>'); $(cat "$KIT/assets/check.js"); JSON.stringify(DisceCheck($SCRIPT_JSON))" |
		python3 -I -c 'import json, sys; p = json.loads(json.loads(sys.stdin.read())); print("Check: passes." if not p else "Check:\n" + "\n".join("- " + x for x in p))'
fi
shoot 680 wide
shoot 400 side
agent-browser eval "document.documentElement.dataset.theme = 'night'; 1" >/dev/null
agent-browser wait 200 >/dev/null
agent-browser screenshot --full "$OUT/side-done-night.png" >/dev/null
open_fig 680
agent-browser eval "document.documentElement.dataset.theme = 'night'; 1" >/dev/null
agent-browser wait 300 >/dev/null
agent-browser screenshot --full "$OUT/wide-ask-night.png" >/dev/null
agent-browser errors 2>/dev/null | head -20 || true
echo "Shots in $OUT"
