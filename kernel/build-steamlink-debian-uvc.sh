#!/bin/bash
# Build the steamlink-debian kernel (https://github.com/djmuted/steamlink-debian) with webcam support
# (V4L2 + uvcvideo), for Autodarts on a Valve Steam Link.
#
# Same kernel version, same config and same compiler (Valve's SDK toolchain) as the steamlink-debian release
# image; the changes are the media options below and mwifiex-force-5ghz.patch (a Wi-Fi driver option that is
# off unless you set it). Output: one tarball with /boot and /lib/modules to unpack
# onto the stick.
#
# Run it in a Debian bookworm amd64 container, from an empty work directory next to your clone of this repo:
#   mkdir kbuild && cd kbuild
#   docker run --rm -v "$PWD":/w -v "$PWD/../steamlink-autodarts/kernel":/s:ro -w /w \
#     debian:bookworm bash /s/build-steamlink-debian-uvc.sh
# (podman works the same). Takes a few minutes on 8+ cores; needs about 3 GB of disk.
#
# By default it builds 6.1.115, the kernel of the bookworm image. For the bullseye image add
# -e KERNEL_VERSION=5.10.228 to the docker/podman command. Both were tested on a Link.
set -euo pipefail

KERNEL_VERSION=${KERNEL_VERSION:-6.1.115}
SUFFIX=${SUFFIX:--steam-uvc}       # kernel release becomes e.g. 6.1.115-steam-uvc (the image's own is -steam)
PROJECT_COMMIT=216b58b6e9bb4ba20a9648d1ef089d7b6dbb58df   # steamlink-debian, release 09-11-2024
W=$(pwd)
HERE=$(cd "$(dirname "$0")" && pwd)

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
	ca-certificates curl git xz-utils build-essential flex bison libssl-dev libelf-dev bc kmod >/dev/null

# 1. Kernel source, checked against kernel.org's published checksum
major=${KERNEL_VERSION%%.*}
T=linux-$KERNEL_VERSION.tar.xz
[ -f "$T" ] || curl -fsSLO "https://cdn.kernel.org/pub/linux/kernel/v$major.x/$T"
curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v$major.x/sha256sums.asc" | grep " $T\$" | sha256sum -c -

# 2. The release image's kernel config
curl -fsSL -o steamlink-debian.config \
	"https://raw.githubusercontent.com/djmuted/steamlink-debian/$PROJECT_COMMIT/kernel/$KERNEL_VERSION.config"

# 3. Valve's SDK toolchain (armv7a-cros-linux-gnueabi-gcc 9.2.0); only its toolchain/ folder is fetched
if [ ! -d sdk/toolchain ]; then
	git clone -q --filter=blob:none --sparse --depth 1 https://github.com/ValveSoftware/steamlink-sdk sdk
	git -C sdk sparse-checkout set toolchain
fi
export ARCH=arm CROSS_COMPILE=armv7a-cros-linux-gnueabi- LOCALVERSION=$SUFFIX LC_ALL=C
export PATH=$W/sdk/toolchain/bin:$PATH LD_LIBRARY_PATH=$W/sdk/toolchain/lib

# 4. Configure: the release config, plus media + UVC
rm -rf "linux-$KERNEL_VERSION" out; tar xf "$T"; cd "linux-$KERNEL_VERSION"
if git apply --check "$HERE/mwifiex-force-5ghz.patch" 2>/dev/null; then
	git apply "$HERE/mwifiex-force-5ghz.patch"
else
	echo "note: mwifiex-force-5ghz.patch does not apply to $KERNEL_VERSION; building without it"
fi
cp ../steamlink-debian.config .config
make -s olddefconfig
cmp -s ../steamlink-debian.config .config || echo "note: the release config changed under olddefconfig"
cat >>.config <<'EOF'
CONFIG_MEDIA_SUPPORT=m
CONFIG_MEDIA_SUPPORT_FILTER=y
CONFIG_MEDIA_CAMERA_SUPPORT=y
CONFIG_MEDIA_USB_SUPPORT=y
CONFIG_VIDEO_DEV=m
CONFIG_VIDEO_V4L2=m
CONFIG_USB_VIDEO_CLASS=m
CONFIG_USB_VIDEO_CLASS_INPUT_EVDEV=y
# CONFIG_USB_GSPCA is not set
EOF
make -s olddefconfig
echo "== config changes against the release image:"
diff ../steamlink-debian.config .config | grep '^> CONFIG_' || true
grep -q '^CONFIG_USB_VIDEO_CLASS=m' .config || { echo "UVC did not get enabled"; exit 1; }

# 5. Build and collect
make -s -j"$(nproc)" zImage dtbs modules
REL=$(make -s kernelrelease)
mkdir -p "$W/out/boot"
make -s INSTALL_MOD_PATH="$W/out" modules_install
rm -f "$W/out/lib/modules/$REL/build" "$W/out/lib/modules/$REL/source"
cp arch/arm/boot/zImage "$W/out/boot/zImage"
cp "$(find arch/arm/boot/dts -name berlin2cd-valve-steamlink.dtb)" "$W/out/boot/"
cp .config "$W/out/boot/config-$REL"
cd "$W"
tar czf "steamlink-kernel-$REL.tar.gz" --owner=0 --group=0 -C out boot lib

echo "== built $REL"
modinfo -F vermagic "$(find out/lib/modules -name uvcvideo.ko)"
find out/lib/modules -path '*drivers/media*' -name '*.ko' -printf '%f\n' | sort | tr '\n' ' '; echo
modinfo -F parm "$(find out/lib/modules -name mwifiex.ko)" | grep force_5ghz || true
ls -la "steamlink-kernel-$REL.tar.gz"; sha256sum "steamlink-kernel-$REL.tar.gz"
