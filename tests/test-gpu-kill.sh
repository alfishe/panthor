#!/bin/bash
# The GPU driver when programs are killed while they draw (README.md): four compositors, in each three
# heavy programs that are started and killed all the time. The driver must take a program off the GPU before it unmaps
# its memory. The page fault that follows otherwise is rare (one in thousands of kills), so the order itself is traced:
# a destruction that stops waiting while the program is still on the GPU counts as a failure.
#   test-gpu-kill.sh [SECONDS]        exit 0: no early end, no kernel message; needs sudo without a password
set -u
left=${1:-120}; T=/sys/kernel/tracing; d=$(mktemp -d "${TMPDIR:-$HOME}/gpu-kill.XXXXXX")
s() { sudo -n sh -c "cd $T; $1"; }
clean() {
	s 'echo 0 > tracing_on; [ -e events/kprobes/enable ] && echo 0 > events/kprobes/enable; echo > kprobe_events; echo > trace; echo 1408 > buffer_size_kb; echo 1 > tracing_on'
	for m in "$d"/run*/doc; do fusermount3 -uz "$m" 2>/dev/null; done; rm -rf --one-file-system "$d"
}
[ -z "$(ss -Htn state established '( sport = :3389 )')" ] || { rm -r "$d"; echo "an RDP client is connected" >&2; exit 2; }
[ -z "$(s 'cat kprobe_events')" ] || { rm -r "$d"; echo "somebody else is tracing" >&2; exit 2; }
trap clean EXIT
s 'echo 16384 > buffer_size_kb
echo "p:prep panthor_sched_prepare_for_vm_destruction vm=\$arg2" > kprobe_events
echo "r:prep_end panthor_sched_prepare_for_vm_destruction" >> kprobe_events
echo "p:idle panthor_vm_idle vm=\$arg1" >> kprobe_events
echo 1 > events/kprobes/enable; echo > trace' || exit 2
msgs() { sudo -n dmesg | grep -iE 'panthor|gpu-sched|drm_sched|WARNING:|BUG:|Oops|hung task|rcu.*stall' | grep -vc 'dmesg'; }
unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY DISPLAY; export GVFS_DISABLE_FUSE=1 GIO_USE_VFS=local
load() { # SECONDS
	local p=; export S=$1; rm -f "$d"/kills.*
	for i in 1 2 3 4; do
		export XDG_RUNTIME_DIR=$d/run$i N=$d/kills.$i; mkdir -pm 700 "$XDG_RUNTIME_DIR"
		timeout -k 3 $((S + 20)) dbus-run-session -- bash -c '
		mutter --headless --wayland --no-x11 --virtual-monitor 1920x1080 --wayland-display=gs-0 & m=$!
		for _ in $(seq 60); do [ -S "$XDG_RUNTIME_DIR/gs-0" ] && break; sleep .05; done
		export WAYLAND_DISPLAY=gs-0; end=$((SECONDS + S)); w=
		for j in 1 2 3; do (
			n=0; while [ $SECONDS -lt $end ]; do
				glmark2-es2-wayland -b terrain & c=$!; sleep $((RANDOM % 2)).$((RANDOM % 9 + 1))
				if [ $((RANDOM % 3)) = 0 ]; then kill -TERM $c; else kill -KILL $c; fi; wait $c; n=$((n + 1))
			done; echo $n >>"$N" ) & w="$w $!"; done
		wait $w; kill $m; wait' >/dev/null 2>&1 & p="$p $!"
	done; wait $p
}
b=$(msgs); kills=0; ends=0; early=0
while [ "$left" -gt 0 ]; do # in pieces that fit into the trace buffer
	n=$((left < 30 ? left : 30)); left=$((left - n)); load $n; kills=$((kills + $(cat "$d"/kills.* | awk '{ s += $1 } END { print s + 0 }')))
	# the address of a destroyed VM is used again, but not within a millisecond
	read -r e x < <(s 'cat trace; echo > trace' | awk '
		{ v = ""; for (i = 1; i <= NF; i++) { if ($i ~ /^[0-9]+\.[0-9]+:$/) { t = $i + 0; ev = $(i + 1) } if ($i ~ /^vm=/) v = $i } }
		ev == "prep:" { cur[$1] = v }
		ev == "prep_end:" && ($1 in cur) { n++; done[cur[$1]] = t; delete cur[$1] }
		ev == "idle:" && (v in done) { if (t - done[v] < .001) e++; delete done[v] }
		END { print n + 0, e + 0 }')
	ends=$((ends + e)); early=$((early + x))
done
a=$(msgs); echo "$kills programs killed, $ends VMs destroyed, $early while still on the GPU, $((a - b)) kernel messages"
[ "$kills" -gt 0 ] && [ "$ends" -gt 0 ] || { echo "the load did not run" >&2; exit 2; }
[ "$a" = "$b" ] || sudo -n dmesg | tail -20
[ "$early" = 0 ] && [ "$a" = "$b" ]
