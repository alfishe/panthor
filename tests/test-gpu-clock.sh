#!/bin/bash
# The GPU keeps its clock across a runtime suspend (README.md). Sets a floor, lets the GPU sleep
# between short jobs and reads the real clock after each wake-up. Run on the board; no RDP client may be connected.
#   test-gpu-clock.sh [WAKEUPS]          exit 0: never below the floor
set -u
n=${1:-60}
[ -z "$(ss -Htn state established '( sport = :3389 )')" ] || { echo "an RDP client is connected: the GPU would not sleep" >&2; exit 2; }
D=$(echo /sys/class/devfreq/*.gpu-panthor); P=$(readlink -f "$D/device")/power
put() { echo "$1" | sudo -n tee "$2" >/dev/null; }
min0=$(cat "$D/min_freq"); as0=$(cat "$P/autosuspend_delay_ms"); d=$(mktemp -d "${TMPDIR:-$HOME}/gpu-clock.XXXXXX")
trap 'kill -TERM -- -$m 2>/dev/null; wait 2>/dev/null;  # its whole process group: the bus and mutter
	 put "$min0" "$D/min_freq"; put "$as0" "$P/autosuspend_delay_ms"
	fusermount3 -uz "$d/doc" 2>/dev/null; rm -rf --one-file-system "$d"' EXIT
put 50 "$P/autosuspend_delay_ms"; put 600000000 "$D/min_freq"
export XDG_RUNTIME_DIR=$d; chmod 700 "$d"; unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY DISPLAY
export GVFS_DISABLE_FUSE=1 GIO_USE_VFS=local
setsid dbus-run-session -- mutter --headless --wayland --no-x11 --virtual-monitor 1280x720 --wayland-display=gc-0 >"$d/log" 2>&1 & m=$!
for _ in $(seq 100); do [ -S "$d/gc-0" ] && break; sleep .05; done
sudo -n bash -c '
	P=$1 n=$2 d=$3 u=$4; low=0 seen=0 slept=0
	for i in $(seq "$n"); do
		for _ in $(seq 40); do [ "$(cat "$P/runtime_status")" = suspended ] && { slept=$((slept + 1)); break; }; sleep .02; done
		sudo -u "$u" XDG_RUNTIME_DIR="$d" WAYLAND_DISPLAY=gc-0 timeout .15 es2gears_wayland >/dev/null 2>&1 &
		for _ in $(seq 30); do
			if [ "$(cat "$P/runtime_status")" = active ]; then
				c=$(awk "/scmi_clk_gpu/{print \$5; exit}" /sys/kernel/debug/clk/clk_summary)
				[ "$(cat "$P/runtime_status")" = active ] && { seen=$((seen + 1)); [ "$c" -ge 600000000 ] || low=$((low + 1)); }
			fi
		done
		wait
	done 2>/dev/null  # es2gears crashes when it is ended
	echo "$slept of $n times asleep before a job; $low of $seen readings below the floor"
	[ "$slept" -gt $((n / 2)) ] && [ "$seen" -gt "$n" ] && [ "$low" = 0 ]' _ "$P" "$n" "$d" "$(id -un)"
