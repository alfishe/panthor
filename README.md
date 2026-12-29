# panthor for RK3588 (vendor kernel 6.1)

**The Mali GPU driver of the Rockchip vendor kernel (RK3588, Mali-G610), without the GPU page faults that come when a
compositor or another program that uses the GPU ends.**

A fork of the kernel's `panthor` driver for one kernel: Armbian's vendor kernel 6.1.172 for RK35xx boards. It holds the
driver alone, not the whole kernel, and builds as a module. It runs on an Orange Pi 5 Plus, under the desktops that
[unreal-rdp](https://github.com/alfishe/unreal-rdp) streams from it.

| | Vendor driver | This fork |
|---|---|---|
| Compositor starts and stops with GPU page faults | 9 of 28 | **0 of 42** |
| glmark2 score (build, shading, terrain; three runs) | 3054-3128 | 2983-3115, the same within the spread |

It is a bug fix, not a speed-up. No crash or visible damage from these faults was seen; they filled the kernel log and
meant that the GPU's firmware was using memory already taken away from it.

## The bug

    panthor fb000000.gpu-panthor: [drm] *ERROR* Unhandled Page fault in AS1 at VA 0x0000800000015040

These messages come in pairs. A program's GPU address space (VM) serves its groups of command streams. Mesa, when a
headless mutter ends, destroys the VM and leaves one group behind, which may still occupy a slot of the GPU. The driver
unmapped the memory at once, and then:

1. the firmware suspended the group and wrote its heap context: the first fault;
2. the scheduler gave the group a slot again and the firmware read the context: the second fault.

## The changes

Branch `main` is the vendor's driver, unmodified (`drivers/gpu/drm/panthor` of
[armbian/linux-rockchip](https://github.com/armbian/linux-rockchip), commit `ca8deded5f72`). The default branch,
`fix/vm-teardown`, adds the fixes, [one commit each](https://github.com/alfishe/panthor/compare/main...fix/vm-teardown):

| Commit | What it does | Runs with faults |
|---|---|---|
| Evict groups before VM termination | ARM's fix from the mainline kernel, backported. Waits for an eviction that is already under way; here nobody had started one | 2 of 28 |
| Terminate all groups of a VM before its destruction | Ours. Marks the VM as destroyed under the scheduler's lock, so that none of its groups can run any more, has the scheduler terminate them, and unmaps the memory after that | **0 of 42** |

The rate depends on timing, so the second fix was also checked with a trace: in 42 teardowns a group was still on a slot
when the VM was destroyed, and in none of them when the memory was unmapped. With the GPU busy: 0 of 24 runs.

## Build and install

A module fits only the kernel it was built for. This one is tested on `6.1.172-vendor-rk35xx`; for another kernel take
its own driver and apply the two commits to it (`git format-patch`).

    ./build.sh                          # on the board, with the kernel's headers installed
    ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- ./build.sh KERNEL_BUILD_DIR     # elsewhere

    sudo install -D -m 644 drivers/gpu/drm/panthor/panthor.ko /lib/modules/$(uname -r)/updates/panthor.ko
    sudo depmod && sudo reboot

`updates/` comes before the kernel's own modules, whose driver stays in place. To go back, delete the file, run `depmod`
and reboot.

**Do not reload the driver on a running system** (`rmmod`, `insmod`): it hung the whole board, and only the power switch
helped.

Check: `tests/test-gpu-teardown.sh` starts and stops private headless compositors (needs `mutter`, `es2gears_wayland` and
passwordless `sudo` for `dmesg`) and counts the driver's messages.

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
