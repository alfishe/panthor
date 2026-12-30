#!/bin/bash
# The GPU driver when many programs need more tiler heap at once (README.md): twelve programs, more
# than the GPU has slots, draw frames whose geometry makes the heap grow, so groups are suspended in the middle of it:
# first small heaps, then frames over Mesa's limit of 128 MB, with a new context for each and with one for all.
# Every picture is checked. Fails on a wrong picture or a kernel message.
#   test-gpu-heap.sh [SECONDS [PROGRAMS]]        SECONDS for each load; exit 0: all pictures right
# needs cc, libegl-dev, libgles-dev
set -u
here=$(cd "$(dirname "$0")" && pwd); d=$(mktemp -d "${TMPDIR:-$HOME}/gpu-heap.XXXXXX"); trap 'rm -rf "$d"' EXIT
[ -z "$(ss -Htn state established '( sport = :3389 )')" ] || { echo "an RDP client is connected" >&2; exit 2; }
cc -O2 "$here/gpu-heap.c" -o "$d/gpu-heap" -lEGL -lGLESv2 || exit 2
msgs() { sudo -n dmesg | grep -iE 'panthor|gpu-sched|drm_sched|WARNING:|BUG:|Oops|hung task|rcu.*stall' | grep -vc 'dmesg'; }
bad=0
for load in "1" "4" "4 keep"; do
	b=$(msgs); rm -f "$d"/out.*
	for i in $(seq "${2:-12}"); do timeout -k 5 $((${1:-30} + 60)) "$d/gpu-heap" "${1:-30}" $load >"$d/out.$i" & done; wait
	sleep 1; a=$(msgs)
	read -r done frames wrong < <(cat "$d"/out.* | awk '{ n++; f += $1; w += $2 } END { print n + 0, f + 0, w + 0 }')
	echo "draws $load: $done of ${2:-12} programs, $frames frames, $wrong wrong, $((a - b)) kernel messages"
	[ "$a" = "$b" ] || sudo -n dmesg | tail -12
	[ "$done" = "${2:-12}" ] && [ "$frames" -gt 0 ] && [ "$wrong" = 0 ] && [ "$a" = "$b" ] || bad=1
done
exit $bad
