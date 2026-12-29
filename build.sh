#!/bin/sh
# Builds panthor.ko out of tree.
#   build.sh [KERNEL_BUILD_DIR]     default: the running kernel's headers
# On another architecture set ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
k=${1:-/lib/modules/$(uname -r)/build}
make -C "$k" M="$here/drivers/gpu/drm/panthor" CONFIG_DRM_PANTHOR=m -j"${JOBS:-4}" modules
modinfo -F vermagic "$here/drivers/gpu/drm/panthor/panthor.ko"
