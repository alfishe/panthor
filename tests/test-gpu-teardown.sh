#!/bin/bash
# GPU page faults when programs end (README.md). Runs private headless compositors, ends each by
# SIGTERM soon after its start and counts the driver's messages. Run on the board; nothing may use the GPU heavily.
#   test-gpu-teardown.sh [RUNS]          exit 0: no fault
set -u
n=${1:-28}; d=$(mktemp -d "${TMPDIR:-$HOME}/gpu-teardown.XXXXXX"); 
# the session bus may start the document portal, which mounts $XDG_RUNTIME_DIR/doc
clean() { for m in "$d"/run*/doc; do fusermount3 -uz "$m" 2>/dev/null; done; rm -rf --one-file-system "$d"; }
trap clean EXIT
faults() { sudo -n dmesg | grep -c "panthor.*\(Unhandled Page\|timedout\|timeout\)"; }
unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY DISPLAY
export GVFS_DISABLE_FUSE=1 GIO_USE_VFS=local
one() { # DELAY CLIENT
	export XDG_RUNTIME_DIR=$d/run$i; mkdir -m 700 "$XDG_RUNTIME_DIR"
	timeout 15 dbus-run-session -- bash -c '
	mutter --headless --wayland --no-x11 --virtual-monitor 1920x1080 --wayland-display=gt-0 & m=$!
	for _ in $(seq 60); do [ -S "$XDG_RUNTIME_DIR/gt-0" ] && break; sleep .02; done
	WAYLAND_DISPLAY=gt-0 timeout 5 '"$2"' & c=$!
	sleep '"$1"'; kill -TERM $m $c; wait' >"$d/log" 2>&1
}
total=$(faults); bad=0
for i in $(seq "$n"); do
	b=$(faults)
	if [ $((i % 2)) = 1 ]; then one 0.5 true; else one 0.8 "${CLIENT:-es2gears_wayland}"; fi
	sleep .3; a=$(faults); [ "$a" = "$b" ] || { bad=$((bad + 1)); echo "run $i: +$((a - b))"; }
done
echo "$bad of $n runs with faults, $(( $(faults) - total )) messages"
[ $bad = 0 ]
