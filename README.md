# panthor for RK3588 (vendor kernel 6.1)

**The Mali GPU driver of the Rockchip vendor kernel (RK3588, Mali-G610) with 43 fixes: equal programs get equal shares of
the GPU, no garbage in frames, the right clock after a sleep, no page faults when programs end.**

A fork of the kernel's `panthor` driver for one kernel: Armbian's vendor kernel 6.1.172 for RK35xx boards. It holds the
driver alone, not the whole kernel, and builds as a module. It runs on an Orange Pi 5 Plus, under the desktops that
[unreal-rdp](https://github.com/alfishe/unreal-rdp) streams from it.

| Test (`tests/`) | Before | This fork |
|---|---|---|
| Three equal programs, frames a second | 6 / 29 / 119 | **42 / 43 / 46** |
| Ten equal programs, frames a second in all | 61 | **119** |
| 12 programs whose geometry outgrows their heaps: wrong pictures | 38 of 665 | **0 of 3063** |
| 12 programs drawing frames that need 220 MB of heap: wrong pictures | 3 of 110 | **0 of 355** |
| Clock below the set minimum after a sleep | 45 of 68 readings | **0 of 51** |
| Compositor starts and stops with GPU page faults | 9 of 28 | **0 of 42** |
| Programs killed while they draw | not measured | 6471 kills, no kernel message |

"Before" is the vendor driver for the page faults, and the vendor driver plus two page fault fixes for the other rows.

**The price:** one heavy program alone (glmark2 `terrain`) is about 10 % slower, 157 against 174 frames a second, because the
compositor beside it now gets its share. A program with very complex geometry can take up to 512 MB of memory for it, not 128.

## The changes

Branch `main` is the vendor's driver, unmodified (`drivers/gpu/drm/panthor` of
[armbian/linux-rockchip](https://github.com/armbian/linux-rockchip), commit `ca8deded5f72`). The default branch, `fixes`,
adds the fixes, [one commit each](https://github.com/alfishe/panthor/compare/main...fixes): 39 of the mainline kernel up to
December 2026, backported, and four of our own.

| Bug | Effect | Commit |
|---|---|---|
| The scheduler sorted running groups the wrong way round when it rotated their priority | one of three equal programs got most of the GPU | Fix the group priority rotation logic, and the tick fixes before it |
| devfreq drops to 200 MHz before a runtime suspend, remembers that as the frequency to go back to and wakes up there, even below `min_freq` | the frame after every pause was drawn at 200 MHz | **Go back to the previous frequency after a runtime suspend** (ours; mainline fixed devfreq itself) |
| A group suspended while it waited for a tiler heap chunk was resumed with the address another program had left in the slot | wrong pictures, page faults, killed jobs | **Resume groups with the tiler heap chunk they asked for** (ours) |
| A frame over Mesa's limit of 128 MB of geometry has to be drawn in parts, and the firmware sometimes hangs when the group is suspended before or during that | wrong pictures, jobs killed after seconds | **Let tiler heaps grow past the limit while memory is available** (ours) |
| The memory of a program (VM) was unmapped while one of its groups still used it | page faults in the kernel log | **Terminate all groups of a VM before its destruction** (ours), Evict groups before VM termination |
| Use after free, a panic on a partial unmap, leaks | rare crashes | several |
| A lock taken without disabling interrupts, fence errors not reported, a cache flush that never ends | possible deadlocks and hangs | several |
| Firmware and request sizes not checked | crashes on bad input | several |

### Page faults when a program ends

    panthor fb000000.gpu-panthor: [drm] *ERROR* Unhandled Page fault in AS1 at VA 0x0000800000015040

Mesa, when a headless mutter ends, destroys the VM and leaves one group behind, which may still occupy a slot of the GPU.
The driver unmapped the memory at once; the firmware then wrote the group's heap context at its suspend and read it at its
resume. Now the VM is marked as destroyed under the scheduler's lock, the scheduler terminates its groups, and the memory is
unmapped after that. The driver looks at the slots themselves: `flush_work()` on the scheduler's tick returns early when
the tick is queued again with `mod_delayed_work()` while the previous one is still running.

### Garbage in frames

The GPU asks for another chunk of tiler heap with an event. When the group was suspended before the answer, the driver dropped
the request and expected a new event after the resume. The firmware sends none: it takes what the slot's input registers hold
as the answer, and that was a chunk of the group that ran there before. Zero is no way out, it means "no memory" and the job
hangs. Now the request is saved at the suspend, and the group is resumed only when its chunk is there.

### Hangs at the heap limit

At the limit the driver answers "no memory", and the firmware should render what it has and go on. A group that was suspended
while it was tiling often never does: its queue stays blocked on resources at the tiling instruction, even when it is alone on
the GPU, until the job timeout. So the driver hands out chunks beyond the limit, up to four times of it (512 MB), while a
quarter of the system's memory is available. Beyond that, or when memory is short, the hang is still there.

Not taken from mainline: fixes of bugs this driver does not have (atomic page table updates, huge pages, the shrinker) and
those that need `disable_work()`, which 6.1 lacks (the unplug path, the per-queue job timeout).

## Build and install

A module fits only the kernel it was built for. This one is tested on `6.1.172-vendor-rk35xx`; for another kernel take
its own driver and apply the commits to it (`git format-patch`).

    ./build.sh                          # on the board, with the kernel's headers installed
    ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- ./build.sh KERNEL_BUILD_DIR     # elsewhere

    sudo install -D -m 644 drivers/gpu/drm/panthor/panthor.ko /lib/modules/$(uname -r)/updates/panthor.ko
    sudo depmod && sudo reboot

`updates/` comes before the kernel's own modules, whose driver stays in place. To go back, delete the file, run `depmod`
and reboot.

**Do not reload the driver on a running system** (`rmmod`, `insmod`): it hung the whole board, and only the power switch
helped.

A kernel tree prepared from unpacked headers on another host may lose options (without `pahole`, for one): the module then
has another layout with a matching vermagic, and the kernel crashes while loading it. Compare the size of
`.gnu.linkonce.this_module` (`readelf -SW`) with that of a module of the running kernel.

## Tests

On the board, with nothing else using the GPU. They need `mutter`, `glmark2-es2-wayland`, `es2gears_wayland`, `vkcube` and
`sudo` without a password; they start private headless compositors.

| Test | What it checks |
|---|---|
| `test-gpu-fairness.sh` | equal programs, equal shares |
| `test-gpu-clock.sh` | the clock after a wake-up |
| `test-gpu-heap.sh` | many programs whose heaps grow, also past the limit, every picture compared (needs a C compiler, EGL and GLES headers) |
| `test-gpu-kill.sh` | programs killed all the time; the order of the cleanup is traced |
| `test-gpu-stress.sh` | several compositors, clients killed in the middle of a frame, pauses |
| `test-gpu-teardown.sh` | page faults when a compositor ends |

## Works best together

| Project | Role |
|---|---|
| [unreal-rdp](https://github.com/alfishe/unreal-rdp) | The RDP server for GNOME on Wayland; on RK3588 it encodes with the Rockchip hardware encoder (MPP) |
| [unreal-rdp-client](https://github.com/alfishe/unreal-rdp-client) | The RDP client, `urdpc` (macOS, Linux, Windows) |
| [mutter-rt](https://github.com/alfishe/mutter-rt) | Real-time GNOME compositor: GNOME Shell's JavaScript and GC can no longer cost applications a frame |
| [gnome-shell-rt](https://github.com/alfishe/gnome-shell-rt) | gnome-shell 46 with cheaper UI frames for mutter-rt's split session |
| [gnome-system-monitor](https://github.com/alfishe/gnome-system-monitor/tree/perf/graph-rendering) | System Monitor with a fraction of the CPU use, and a GPU section that shows this driver's load and clock |

Each works on its own.

## License

GPL-2.0 or MIT, as the original driver (`LICENSES/`). Copyright of the original authors; see the file headers.
