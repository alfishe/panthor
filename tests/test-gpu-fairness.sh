#!/bin/bash
# Equal GPU programs get equal shares (README.md): several copies of a heavy scene under one private
# compositor, the frame rate of each. Run on the board; nothing else may use the GPU.
#   test-gpu-fairness.sh [PROGRAMS...]     default: 3 6 10; exit 0: the slowest has at least 60 % of the fastest
set -u
[ -z "$(ss -Htn state established '( sport = :3389 )')" ] || { echo "an RDP client is connected" >&2; exit 2; }
[ $# -gt 0 ] || set -- 3 6 10
D=$(echo /sys/class/devfreq/*.gpu-panthor); min0=$(cat "$D/min_freq"); d=$(mktemp -d "${TMPDIR:-$HOME}/gpu-fair.XXXXXX")
put() { echo "$1" | sudo -n tee "$D/min_freq" >/dev/null; }
trap 'kill -TERM -- -$m 2>/dev/null; wait 2>/dev/null; put "$min0"; fusermount3 -uz "$d/doc" 2>/dev/null
	rm -rf --one-file-system "$d"' EXIT
put "$(cat "$D/max_freq")"; chmod 700 "$d"; export XDG_RUNTIME_DIR=$d WAYLAND_DISPLAY=gf-0 GVFS_DISABLE_FUSE=1 GIO_USE_VFS=local
unset DBUS_SESSION_BUS_ADDRESS DISPLAY
setsid dbus-run-session -- mutter --headless --wayland --no-x11 --virtual-monitor 1920x1080 --wayland-display=gf-0 >"$d/log" 2>&1 & m=$!
for _ in $(seq 100); do [ -S "$d/gf-0" ] && break; sleep .05; done
bad=0
for n in "$@"; do
	pids=
	for i in $(seq "$n"); do
		glmark2-es2-wayland -b terrain:duration=8 2>/dev/null | sed -n 's/.*FPS: \([0-9]*\).*/\1/p' >"$d/fps$i" & pids="$pids $!"
	done
	wait $pids
	cat "$d"/fps* | sort -n | awk -v n="$n" '{ s += $1; if (NR == 1) lo = $1; hi = $1; l = l " " $1 }
		END { printf "%d programs:%s (sum %d)\n", n, l, s; exit !(NR == n && hi > 0 && lo >= .6 * hi) }' || bad=1
	rm -f "$d"/fps*
done
exit $bad
