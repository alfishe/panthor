#!/bin/bash
# The GPU driver under changing load (README.md): several compositors with clients at once, so that
# more groups run than the GPU has slots, clients killed in the middle of a frame, pauses in which the GPU sleeps.
# Fails on any new kernel message about the GPU and when a benchmark at the end cannot run.
#   test-gpu-stress.sh [SECONDS]         exit 0: no message
set -u
end=$((SECONDS + ${1:-60})); d=$(mktemp -d "${TMPDIR:-$HOME}/gpu-stress.XXXXXX")
clean() { for m in "$d"/run*/doc; do fusermount3 -uz "$m" 2>/dev/null; done; rm -rf --one-file-system "$d"; }
trap clean EXIT
[ -z "$(ss -Htn state established '( sport = :3389 )')" ] || { echo "an RDP client is connected" >&2; exit 2; }
msgs() { sudo -n dmesg | grep -iE 'panthor|gpu-sched|drm_sched|WARNING:|BUG:|Oops|hung task|rcu.*stall' | grep -vc 'dmesg'; }
unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY DISPLAY; export GVFS_DISABLE_FUSE=1 GIO_USE_VFS=local
one() { # NUMBER ROUND: a compositor with four clients, two of them killed while they draw
	export XDG_RUNTIME_DIR=$d/run$1.$2; mkdir -m 700 "$XDG_RUNTIME_DIR"
	timeout -k 2 20 dbus-run-session -- bash -c '
	mutter --headless --wayland --no-x11 --virtual-monitor 1920x1080 --wayland-display=gs-0 & m=$!
	for _ in $(seq 60); do [ -S "$XDG_RUNTIME_DIR/gs-0" ] && break; sleep .05; done
	export WAYLAND_DISPLAY=gs-0; p=
	for c in "glmark2-es2-wayland -b terrain" "glmark2-es2-wayland -b build" es2gears_wayland "vkcube --wsi wayland"; do $c & p="$p $!"; done
	sleep $((RANDOM % 3 + 1)).$((RANDOM % 10)); set -- $p; kill -KILL $1 $4; sleep .5; kill -TERM $2 $3; sleep .1; kill -TERM $m; wait' >"$d/log.$1" 2>&1
}
b=$(msgs); r=0
while [ $SECONDS -lt $end ]; do
	r=$((r + 1)); pids=
	for i in 1 2 3 4; do one $i $r & pids="$pids $!"; done
	wait $pids; sleep .$((RANDOM % 4 + 1))
done
a=$(msgs); echo "$r rounds of 4 compositors, $((a - b)) kernel messages"
[ "$a" = "$b" ] || { sudo -n dmesg | tail -40; exit 1; }
export XDG_RUNTIME_DIR=$d/run.end; mkdir -m 700 "$XDG_RUNTIME_DIR"
timeout 60 dbus-run-session -- bash -c 'mutter --headless --wayland --no-x11 --virtual-monitor 1920x1080 --wayland-display=gs-0 2>/dev/null & m=$!
	for _ in $(seq 60); do [ -S "$XDG_RUNTIME_DIR/gs-0" ] && break; sleep .05; done
	WAYLAND_DISPLAY=gs-0 glmark2-es2-wayland -b build:duration=5 -b terrain:duration=5 | grep -E "FPS|Score"; kill $m; wait' | tee "$d/bench"
grep -q Score "$d/bench"
