# Autodarts headless on a Valve Steam Link

A community guide to turning an original Valve Steam Link into an Autodarts board computer: the official
Autodarts headless build (`linux-armv7l`), three USB webcams, and nothing changed on the Link's internal flash.

**What has been tested** on one Steam Link, with Autodarts 3.0.2 and three UVC webcams:

| | Status |
|---|---|
| Debian base system (step 3) | ✅ runs on the Link |
| Webcams via **option B** (extra modules on the stock kernel, step 4) | ✅ 3 cameras at 1600x1200, 30 fps each |
| Webcams via **option A** (rebuilt kernel, step 4, recommended) | ✅ boots; 3 cameras found and picked by Autodarts automatically |
| Wi-Fi 2.4 GHz | ✅ works with the image as is |
| Wi-Fi 5 GHz (option A kernel + `force_5ghz`, step 3) | ✅ connects, 300 Mbit/s link; cold boot without a cable tested |
| Autodarts web UI / API on port 3180, systemd service | ✅ |
| Full setup from a fresh stick (option A, 5 GHz Wi-Fi): sign-in, calibration, detection running | ✅ 3 x 30 fps; about 60 % CPU while waiting for darts |
| Dart detection on the Link's single 1 GHz core | ✅ 27 of 27 darts in 9 turns, all scored correctly and shown quickly; every takeout recognised; cameras steady at 30 fps; Autodarts at about 70 % CPU while playing (max 82 %), 70 MB RAM in use |
| Debian 12 (bookworm) image instead of bullseye (option A kernel 6.1.115, 5 GHz Wi-Fi, step 3) | ✅ full setup from a fresh stick; 3 x 30 fps; every dart that stuck was detected (62 in 22 turns); every takeout recognised; Autodarts at about 55 % CPU while playing (max 72 %); no DNS fix needed; cold boot without a cable tested |

Having an AI coding agent do the setup? Point it at [AGENTS.md](AGENTS.md): the order of the work, what you have to
do by hand, safety rules and checks.

---

## 1. How it works

Valve's own firmware (Linux 3.8, glibc 2.19) is too old for Autodarts, which needs glibc 2.28 or newer. Instead,
the Link boots a modern Debian from a USB stick, using the community project
[djmuted/steamlink-debian](https://github.com/djmuted/steamlink-debian) (GPL-2.0):

1. Valve's firmware boots as usual. Its startup script `/etc/init.d/startup/S01config` mounts every partition on
   a USB stick at `/mnt/disk`. If a partition has a `steamlink/` folder, the script runs
   `steamlink/factory_test/run.sh` as root. This is Valve's factory-test hook.
2. `run.sh` loads `kexec_load.ko`, a module that adds kexec support to Valve's 3.8 kernel. It then **kexecs** the
   stick's own kernel, replacing Valve's system in memory:

   ```sh
   insmod /mnt/disk/boot/kexec_load.ko
   chroot /mnt/disk/ /usr/bin/kexec -l /boot/zImage --initrd /boot/initramfs-linux-steam.img \
     --dtb /boot/berlin2cd-valve-steamlink.dtb \
     --command-line "root=/dev/sda1 rootwait rw init=/lib/systemd/systemd console=ttyS0,115200n8 usbcore.autosuspend=-1"
   chroot /mnt/disk/ /usr/bin/kexec -e
   ```
3. A mainline kernel boots with the Steam Link device tree (`berlin2cd-valve-steamlink`, in mainline Linux since
   2018). It runs Debian with systemd from the stick, and a systemd unit starts Autodarts.

What follows from this:
- **The stick is the operating system, so it must stay plugged in.** Pull it and the Link boots normally into
  Steam Link again, because nothing is written to internal flash.
- **Don't plug other USB storage into the Link.** The kernel command line hard-codes `root=/dev/sda1`.
- **Changing the kernel only means changing files.** `run.sh` boots whatever `/boot/zImage` is on the stick.
- `usbcore.autosuspend=-1` turns off USB power saving, which helps keep cameras from dropping out.
- These limits come from steamlink-debian:
  - **No HDMI output** once Debian starts, so you manage it over SSH.
  - **No reboot or poweroff.** Power-cycle the Link instead.
  - **No real-time clock**, so the time comes from the network.
  - The NAND, DMA controller and audio don't work either.
- **The image's kernel has no webcam support** (`CONFIG_MEDIA_SUPPORT` is off). Step 4 fixes that.

Credits: [steamlink-debian](https://github.com/djmuted/steamlink-debian), which builds on
[heap.ovh: Getting Linux on Valve Steam Link](https://heap.ovh/getting-linux-on-valve-steam-link.html) and
[regmibijay/steamlink-archlinux](https://github.com/regmibijay/steamlink-archlinux).

---

## 2. What you need

- An original Valve Steam Link.
- A USB stick, 2 GB or larger. An SD card in a USB reader works too.
- A wired network connection, needed for the first boot. Wi-Fi can be set up later.
- Three UVC webcams that output MJPEG. The test setup used generic `USB Camera` models (`vid 1e45`, `pid 8025`) that
  offer 1600x1200 at 30 fps.
- A powered USB hub. The Link has 3 USB ports, and the stick takes one of them.
- For option A in step 4: a Linux PC with Docker or Podman, and about 3 GB of free disk space.

---

## 3. Base system: steamlink-debian

1. Download **`steamlink-debian-bullseye-5.10.228.img.xz`** from the steamlink-debian
   [releases](https://github.com/djmuted/steamlink-debian/releases) (release `09-11-2024`).
   That is the Debian 11 build with kernel 5.10.228, the combination tested here.
   ```
   sha256  487de82e22d583b212bb8fd5215bc89671eb22ec43f16ff78c86806f4cc60b5b  steamlink-debian-bullseye-5.10.228.img.xz
   ```
   A Debian 12 (bookworm) image is also published, and it works just as well. It still gets security updates; see
   [Bookworm instead of bullseye](#bookworm-instead-of-bullseye) below.
2. Flash it to the stick with balenaEtcher, or with `dd`:
   ```sh
   xz -dc steamlink-debian-bullseye-5.10.228.img.xz | sudo dd of=/dev/sdX bs=4M status=progress conv=fsync
   ```
3. Plug the stick into the Link, connect Ethernet, and power on. After a minute or two the Link appears in your
   router's DHCP list. Log in over SSH with user `debian`, password `steamlink`.
4. Basic setup. The image doesn't include `curl` or the Wi-Fi tools, so install them now while you're on Ethernet:
   ```sh
   passwd                                            # change the default password first
   sudo hostnamectl set-hostname steamlink
   echo '127.0.0.1 steamlink' | sudo tee -a /etc/hosts
   sudo parted /dev/sda resizepart 1 100%            # answer "Yes"
   sudo resize2fs /dev/sda1
   # Debian 11 is end of life (Aug 2026); its packages now live on archive.debian.org
   sudo tee /etc/apt/sources.list >/dev/null <<'EOF'
   deb http://archive.debian.org/debian bullseye main non-free
   deb http://archive.debian.org/debian-security bullseye-security main non-free
   deb http://archive.debian.org/debian bullseye-updates main non-free
   EOF
   sudo apt-get update
   sudo apt-get install -y curl usbutils v4l-utils wpasupplicant iw
   ```
   From your PC, copy your SSH key across with `ssh-copy-id debian@<link-ip>`.
5. Fix DNS. The image starts two DHCP clients for `eth0`: one from `/etc/network/interfaces`, and the `dhcpcd`
   service, which already handles every interface. The extra one empties `/etc/resolv.conf` a minute or two after
   boot, and then nothing that needs a hostname works (`apt`, Autodarts' server connection). Leave `eth0` to the
   `dhcpcd` service:
   ```sh
   sudo sed -i -E 's/^(allow-hotplug eth0|auto eth0|iface eth0 inet dhcp)$/#\1/' /etc/network/interfaces
   ```
   It takes effect at the next boot; `cat /etc/resolv.conf` should then say "Generated by dhcpcd" and list your router.

### Wi-Fi (optional)

The Link's Wi-Fi uses the Marvell `mwifiex_sdio` driver. The image already includes its firmware, from the
`firmware-libertas` package. Do this while the Link is still on the cable; it needs `wpasupplicant` and `iw`
from the `apt-get install` line above.

The quickest way is [`scripts/wifi-setup`](scripts/wifi-setup). It loads the driver (and makes it load at every
boot), lists the networks in range with their band, asks for the name and password, writes the config and
connects:

```sh
curl -fsSLO https://raw.githubusercontent.com/dotty-dev/steamlink-autodarts/main/scripts/wifi-setup
sh wifi-setup
```

Run it again to switch networks. To do the same by hand:

If `mlan0` doesn't show up in `ip link`, load the driver and have it load at every boot:

```sh
sudo modprobe mwifiex_sdio
echo mwifiex_sdio | sudo tee /etc/modules-load.d/mwifiex.conf
sudo ip link set mlan0 up
sudo iw dev mlan0 scan | grep SSID       # check it sees your network
```

Then add the interface to `/etc/network/interfaces` (fill in your network name and password first) and bring it up:

```sh
sudo tee -a /etc/network/interfaces >/dev/null <<'EOF'

allow-hotplug mlan0
iface mlan0 inet dhcp
    wpa-ssid "YourNetworkName"
    wpa-psk  "YourWiFiPassword"
EOF
sudo chmod 600 /etc/network/interfaces   # it now holds your Wi-Fi password
sudo ifup mlan0
ip addr show mlan0                       # should show an inet address
```

Over Wi-Fi the Link gets a different IP address than over the cable.

#### 5 GHz

Out of the box only 2.4 GHz networks show up. The Link's radio does 5 GHz (Valve's own system uses it), but the
chip's firmware leaves 5 GHz out of the capability list it reports, and the open-source driver believes it. The
option A kernel (step 4) carries a small driver patch, [`kernel/mwifiex-force-5ghz.patch`](kernel/mwifiex-force-5ghz.patch),
that adds the band anyway when you set `force_5ghz=1`. After installing that kernel:

```sh
# your two-letter country code instead of DE, so 5 GHz follows your local rules
echo 'options mwifiex force_5ghz=1 reg_alpha2=DE' | sudo tee /etc/modprobe.d/mwifiex-5ghz.conf
# Debian's copy of the regulatory database is signed with a key this kernel doesn't accept ("regulatory.db is
# malformed" in dmesg), which locks 5 GHz to restrictive worldwide rules; the upstream copy is accepted
sudo update-alternatives --set regulatory.db /lib/firmware/regulatory.db-upstream
sudo mkinitramfs -o /boot/initramfs-linux-steam.img 5.10.228-steam-uvc   # the initramfs carries a copy too
sync     # then power-cycle
```

Check after the reboot:

```sh
sudo dmesg | grep force_5ghz         # "force_5ghz: enabling 5 GHz"
sudo iw reg get | head -2            # your country, not "country 00"
sudo iw list | grep 'Band '          # Band 1 and Band 2
sudo iw dev mlan0 link               # once connected: freq 5xxx
```

On the tested Link it connected on channel 116 (DFS) with a 300 Mbit/s link (802.11n, 40 MHz).

Two more details, neither needed for 5 GHz:

- **Calibration data.** Valve's system loads a per-unit calibration file from the Link's factory partition. The
  tested Link also had it, copied by the boot script. Whether it makes a difference is unknown. To do the same,
  add this to `steamlink/factory_test/run.sh` on the stick, before `sync` (it only reads Valve's partition):
  ```sh
  mkdir -p /mnt/disk/boot/factory_setting
  for f in WlanCalData.conf WIFI_MAC_ADDR txpwrlimit_cfg.bin; do
  	[ -f /mnt/factory_setting/$f ] && cp /mnt/factory_setting/$f /mnt/disk/boot/factory_setting/
  done
  ```
  and on Debian:
  ```sh
  sudo ln -sf /boot/factory_setting/WlanCalData.conf /lib/firmware/mrvl/WlanCalData.conf
  echo 'options mwifiex cal_data_cfg=mrvl/WlanCalData.conf' | sudo tee /etc/modprobe.d/mwifiex-cal.conf
  ```
- **MAC address.** Under this driver every Link's Wi-Fi uses `00:50:43:02:fe:01`. That only matters with two
  Links on one network. The Link's real Wi-Fi MAC is in `/boot/factory_setting/WIFI_MAC_ADDR` if you copied it
  above; add `hwaddress ether 02:11:22:33:44:55` (your value, with colons) to the `iface mlan0` block.

Valve's own firmware build (`sd8897_uapsta.bin` from their SDK) was also tried. It reports the same capabilities
and one of its start-up commands fails, so keep Debian's.

Ethernet is recommended for a dart board, because three camera streams already put a heavy load on the Link's
USB 2.0 bus.

### Bookworm instead of bullseye

The same steamlink-debian release also has a Debian 12 image with kernel 6.1.115:
```
sha256  dc1db455557578d0d4cd175fe0cd4a3ad53217d9bc9b53d948184972dcba5aeb  steamlink-debian-bookworm-6.1.115.img.xz
```
In the long run it's the better base: Debian 12 still gets security updates (long-term support until about mid-2028),
while Debian 11 no longer does. It was tested on a Link with a full setup from a fresh stick: option A kernel, 5 GHz
Wi-Fi, sign-in, calibration and play (see the status table).

**Differences when you follow this guide with it:**
- **Step 3:** skip the `archive.debian.org` switch, because the normal servers still work. **The DNS fix isn't
  needed:** on bookworm, ifupdown hands `eth0` to the running `dhcpcd` instead of starting a second DHCP client, and
  `/etc/resolv.conf` stayed intact across reboots and when the cable was pulled. Applying the fix anyway does no harm.
- **Wi-Fi:** the driver loads by itself (`mlan0` is there at boot), so the `modprobe` / `modules-load.d` lines aren't
  needed. The 5 GHz steps work unchanged (upstream regulatory database, `force_5ghz=1`), apart from the kernel
  version in the `mkinitramfs` line.
- **Step 4:** only option A works (the option B symbol list is for 5.10). Build with `-e KERNEL_VERSION=6.1.115`, and
  in every command replace `5.10.228-steam-uvc` with `6.1.115-steam-uvc`, including the 5 GHz `mkinitramfs` line.
  The image's `/lib` is a symlink to `/usr/lib`, which is why the install command uses `--keep-directory-symlink`.
  The result has the webcam modules (6.1 adds `v4l2-async` and `v4l2-fwnode`) and the 5 GHz patch.

**Measured on the Link** (Autodarts 3.0.2, 3 x 1600x1200 at 30 fps, 5 GHz Wi-Fi only, about 6 minutes of play,
sampled once per second):

| | Bookworm 6.1.115-steam-uvc |
|---|---|
| Cameras | 30 fps each, never below 25 fps; one camera stall when detection first started, none while playing or after a reboot |
| Detection | 62 of 62 darts that stuck, in 22 turns; every takeout recognised (2 bounce-outs aren't counted as a miss, as with any camera setup) |
| Autodarts CPU | about 55 % while playing, max 72 % |
| Kernel USB work (`kworker`) | about 13 % |
| Memory | about 90 MB in use of 498 MB |
| Calibration | about 2 s per camera on the first fit; restored from the previous fit after a reboot |
| Cold boot on Wi-Fi only | detecting about 50 s after power-on |

That is at least as good as bullseye. The sampling itself costs some CPU on the single core, so read small
differences as noise.

---

## 4. Webcam support (V4L2 + uvcvideo)

The kernel in the steamlink-debian image was built without media support, so no webcam shows up. There are two
ways to add it. **Option A** rebuilds the kernel with webcam support, which is clean and easy to maintain.
**Option B** adds modules to the unchanged kernel, which needs a workaround. The Link this guide was tested on
used option B. Option A is the one recommended for new setups.

### Option A (recommended): rebuild the kernel with webcam support

[`kernel/build-steamlink-debian-uvc.sh`](kernel/build-steamlink-debian-uvc.sh) rebuilds the image's kernel with
the **same version, same config and same compiler** (Valve's SDK toolchain, gcc 9.2.0) as steamlink-debian's
own CI. The changes are the media options and one small Wi-Fi driver patch (an option that stays off unless you
set it; see 5 GHz in step 3). Its steps:

1. Download `linux-5.10.228.tar.xz` from kernel.org and check it against kernel.org's sha256 list.
2. Download the image's kernel config from steamlink-debian (pinned to the commit of the `09-11-2024` release).
3. Sparse-clone only the `toolchain/` folder of [Valve's steamlink-sdk](https://github.com/ValveSoftware/steamlink-sdk)
   (about 300 MB instead of 3 GB).
4. Apply `kernel/mwifiex-force-5ghz.patch`, turn on media + UVC and build `zImage`, the device tree and the modules, with release name `5.10.228-steam-uvc`.
5. Pack everything into `steamlink-kernel-5.10.228-steam-uvc.tar.gz`.

#### Build (on a Linux PC)

```sh
git clone https://github.com/dotty-dev/steamlink-autodarts
mkdir kbuild && cd kbuild
docker run --rm -v "$PWD":/w -v "$PWD/../steamlink-autodarts/kernel":/s:ro -w /w \
  debian:bookworm bash /s/build-steamlink-debian-uvc.sh                 # podman run works the same
```

It takes about 2 minutes on a 16-thread PC and produces a tarball of about 5.5 MB:

```
boot/zImage
boot/berlin2cd-valve-steamlink.dtb
boot/config-5.10.228-steam-uvc
lib/modules/5.10.228-steam-uvc/...      all modules, including mc, videodev, videobuf2-*, uvcvideo
```

The config changes are exactly the media options plus what they pull in:

```
CONFIG_MEDIA_SUPPORT=m           CONFIG_VIDEO_DEV=m            CONFIG_USB_VIDEO_CLASS=m
CONFIG_MEDIA_SUPPORT_FILTER=y    CONFIG_VIDEO_V4L2=m           CONFIG_USB_VIDEO_CLASS_INPUT_EVDEV=y
CONFIG_MEDIA_CAMERA_SUPPORT=y    CONFIG_VIDEO_V4L2_I2C=y       CONFIG_VIDEOBUF2_{CORE,V4L2,MEMOPS,VMALLOC}=m
CONFIG_MEDIA_USB_SUPPORT=y       CONFIG_MEDIA_CONTROLLER=y     CONFIG_I2C_MUX=m
CONFIG_MEDIA_SUBDRV_AUTOSELECT=y CONFIG_DMA_SHARED_BUFFER=y    CONFIG_FRAME_VECTOR=y
```

What was checked: the release config comes out unchanged under `olddefconfig`, so the toolchain matches. The
modules' vermagic is `5.10.228-steam-uvc preempt mod_unload ARMv7 p2v8`, which has the same format as the
image's own kernel.

#### Install (on the Link, while it still runs the image's kernel)

The new kernel gets its own module folder (`-steam-uvc`), so the original `/lib/modules/5.10.228-steam` is
left untouched.

```sh
scp steamlink-kernel-5.10.228-steam-uvc.tar.gz debian@<link-ip>:
ssh debian@<link-ip>

sudo cp -a /boot /boot.stock                                   # rollback copy
sudo tar xzf steamlink-kernel-5.10.228-steam-uvc.tar.gz -C / --keep-directory-symlink
sudo depmod -a 5.10.228-steam-uvc
sudo mkinitramfs -o /boot/initramfs-linux-steam.img 5.10.228-steam-uvc
sync
```

Then **power-cycle** the Link (`reboot` doesn't work). After it boots, `uname -r` should print
`5.10.228-steam-uvc`. `uvcvideo` loads by itself when a camera is plugged in.

The image's original initramfs holds only six early-boot modules (i2c, a voltage regulator, mmc). The root
filesystem doesn't need any of them, because USB storage, the USB controller and ext4 are built into the kernel.
Regenerating the initramfs just keeps it in step with the new kernel.

**Rollback:** if the Link doesn't show up on the network again, plug the stick into a PC and copy back the
originals:

```sh
S=/path/to/mounted/stick
sudo cp $S/boot.stock/zImage $S/boot.stock/initramfs-linux-steam.img $S/boot.stock/berlin2cd-valve-steamlink.dtb $S/boot/
sync
```

### Option B: modules for the unchanged kernel (what the first tested Link used)

This keeps the image's own kernel and adds the webcam stack as out-of-tree modules under
`/lib/modules/5.10.228-steam/extra/`. A line `uvcvideo` in a file under `/etc/modules-load.d/` loads it at boot.

The catch is that the videobuf2 modules need kernel functions that are only built into the kernel when media
support is switched on. The image's kernel lacks them. These are the **12 missing symbols**, found by building
both kernels and comparing:

| Symbol | Needed by |
|---|---|
| `dma_buf_get`, `dma_buf_put`, `dma_buf_fd` | `videobuf2-common.ko` |
| `dma_buf_export`, `dma_buf_vmap`, `dma_buf_vunmap` | `videobuf2-vmalloc.ko` |
| `frame_vector_to_pages`, `frame_vector_to_pfns` | `videobuf2-vmalloc.ko` |
| `frame_vector_create`, `frame_vector_destroy`, `get_vaddr_frames`, `put_vaddr_frames` | `videobuf2-memops.ko` |

The tested Link solves this with a small extra module (`*_vb2_compat.ko`) that loads first and exports stand-ins
for these 12 symbols: functions that fail, returning an error or `NULL`. The result:
- The **DMABUF and USERPTR** buffer modes stop working.
- Normal **MMAP** capture still works. That's what webcams and Autodarts use, and it gave 3 x 30 fps on the tested Link.

To reproduce option B:
1. Build `mc`, `videodev`, `videobuf2-*` and `uvcvideo` from the 5.10.228 source, with the option A config but
   with `LOCALVERSION=-steam`, so that their vermagic (`5.10.228-steam preempt mod_unload ARMv7 p2v8`) matches the
   image's kernel.
2. Write the stub module.
3. Install all of them to `/lib/modules/5.10.228-steam/extra/`, run `depmod -a`, and load the stub before `videodev`.

Option A avoids all of this. Choose option B only if you can't replace the kernel.

### Check the cameras

```sh
lsmod | grep uvcvideo
v4l2-ctl --list-devices
ls /dev/video*          # two nodes per camera; the capture nodes are usually video0, video2, video4
```

---

## 5. Install Autodarts (headless)

As user `debian`, not root:

```sh
curl -fsSL https://autodarts.sh | bash -s -- --headless          # stable track
# add --beta for the beta track; -V <version> pins a version
```

The installer puts files here:

```
~/.local/share/autodarts/autodarts     the board (3.0.x: a single ~15 MB binary)
~/.local/bin/autodarts, ~/.local/bin/ad  -> ../share/autodarts/autodarts   ("ad" opens the text UI)
~/.config/autodarts/                   config.toml, calibration.json, sign-in token, log
```

The official `linux-armv7l` build runs on the Link as-is, with no patching. Debian 11's glibc 2.31 is newer than
the 2.28 it needs. The current version for each platform is listed at
`https://releases.autodarts.com/headless/downloads/latest.stable.json`.

---

## 6. Run it as a service

Use a **system** unit. A user unit won't work on this image, because Debian here has no working systemd user
manager (no `pam_systemd`). Autodarts can write the unit itself: 2.x has `sudo autodarts service install`, and
3.x has the Service section in the text UI (`ad`). Either way, `/etc/systemd/system/autodarts.service` should end
up like this:

```ini
[Unit]
Description=Autodarts board
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=notify
NotifyAccess=main
ExecStart=/home/debian/.local/share/autodarts/autodarts run
User=debian
SupplementaryGroups=video
Restart=always
RestartSec=5
TimeoutStopSec=15
WatchdogSec=30
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
```

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now autodarts
```

`Type=notify` with `WatchdogSec=30` means the binary must report "ready" and then keep pinging systemd, or
systemd restarts it every 30 s. 3.0.2 does this (`READY=1` at start, `WATCHDOG=1` every 15 s). If you use another
build that doesn't, remove those two lines.

---

## 7. Sign in and set up the board

```sh
ssh debian@<link-ip>
ad
```

`ad` shows a device code to enter at `https://auth.autodarts.com/link`. After you sign in, create or claim the
board, choose the three cameras, and set the resolution. This is the tested configuration in
`~/.config/autodarts/config.toml` (secrets left out):

```toml
[api]
port = 3180

[cam]
devices = [ 'native=/dev/video0&vid=…', 'native=/dev/video2&vid=…', 'native=/dev/video4&vid=…' ]
fps = 30
width = 1600
height = 1200
standby_minutes = 15

[upstream]
api_key = …        # written by the sign-in
board_id = …
```

Notes:
- Calibration comes from the cloud (`Calibration: cloud`), so the board **won't start detecting until it is
  connected** to the Autodarts server.
- Cheap identical cameras often report the **same serial number**. Autodarts then tells them apart by **USB port**
  (e.g. `location=…usb-0:1.2.3:1.0`), so don't move cameras between ports or hub sockets after calibrating.

---

## 8. Updating Autodarts

**Online:** SSH in and run the installer from step 5 again. It stops the service, replaces
`~/.local/share/autodarts` and starts the service again.

**Offline, from a PC:** take the stick out of the Link (see [Taking the stick out](#taking-the-stick-out)), plug
it into the PC, and swap the folder the same way:

```sh
V=3.0.2                                   # version to install
curl -fsSLO https://releases.autodarts.com/headless/downloads/autodarts_${V}_linux-armv7l.tar.gz
# 3.0.2 tarball sha256: 1af4771b9f65daf55d45365c7b734cccc2f6cc65ae77263fa9ea39b9978871b1
mkdir new && tar xzf autodarts_${V}_linux-armv7l.tar.gz -C new --strip-components=1

M=/path/to/mounted/stick; D=$M/home/debian/.local/share
sudo install -d -o 1000 -g 1000 $D/autodarts.new
sudo install -o 1000 -g 1000 -m755 new/autodarts $D/autodarts.new/
sudo install -o 1000 -g 1000 -m644 new/ThirdPartyNotices.txt $D/autodarts.new/
sudo mv $D/autodarts $D/autodarts-old.bak      # keep it for rollback
sudo mv $D/autodarts.new $D/autodarts
sync
```

The `ad` and `autodarts` links point into the folder, so they need no changes. 2.x shipped separate
`libopencv_*.so` files next to the binary. 3.x is a single file, which is why the whole folder gets replaced.

**Rollback:** `sudo systemctl stop autodarts`, swap the two folders back, then `sudo systemctl start autodarts`.

---

## 9. Checking it works

From any PC on the same network:

```sh
L=http://<link-ip>:3180
curl $L/api/version       # e.g. 3.0.2
curl $L/api/host          # model "Valve Steam Link", kernel, the cameras
curl $L/api/cams/stats    # {"fps":[30,30,30],"resolution":{"height":1200,"width":1600}}
curl $L/api/state         # want "connected":true and a status other than "starting"
curl $L/api/devices       # each camera with its formats and USB location
```

On the Link: `sudo journalctl -u autodarts -n 50` and `systemctl status autodarts`.

---

## 10. Troubleshooting

### Can't find the Link on the network
- The Link can show up under more than one address, from Ethernet, Wi-Fi and old leases in the router. Names like
  `steamlink.local` can also point to a stale or link-local (`169.254.x.x`) address. Check each candidate:
  ```sh
  for ip in <candidates>; do curl -s -m 3 -o /dev/null -w "$ip %{http_code}\n" http://$ip:3180/; done
  ```
- Give the Link's **Ethernet** MAC a fixed address in your router.
- There's no HDMI output once Debian starts, so a blank TV is normal. Only the network tells you it's up.

### Board stuck on "starting" / `connected: false`
Usually the board's credentials are missing or were rejected. Look in the journal for:
- `The Autodarts server rejected this board (HTTP 401) — the api key is not this board's`
- `This board's credentials were refused. It may have been claimed on another machine`
- `invalid or expired refresh token` → `stored session could not be refreshed — signing out`

Run `ad` again, sign in, and claim the board. Calibration is cloud-only, so the board can't start without this.
If you see `Could not reach the Autodarts server` instead, check DNS, the gateway and the clock (`timedatectl`).
With no RTC, a Link that hasn't synced its clock yet fails TLS.

### No `/dev/video*`
The kernel has no webcam support. Do step 4, then check `uname -r` and `lsmod | grep uvcvideo`.

### Forgot the password
Shut the Link down and plug the stick into a Linux PC. The stick's `passwd` is an ARM binary, so the chroot needs
`qemu-user-static` (binfmt) installed:

```sh
sudo chroot /path/to/mounted/stick passwd debian
```

### Taking the stick out
The Link can't shut down by itself. Run `sudo systemctl stop autodarts && sync`, then pull the power. When you
mount the stick on a PC later, ext3 may replay its journal. That's normal.

---

## Notes

- This repository contains only instructions and a build script. There are no prebuilt kernels or images:
  you build the kernel yourself (step 4), get the base image from steamlink-debian (step 3), and get Autodarts
  from Autodarts' own installer (step 5).
- Never share an image of a stick that has been used. It contains the board `api_key`, the sign-in token, the
  Wi-Fi password and the SSH keys.

---

## Appendix: why not run on Valve's own firmware?

Running the unmodified Autodarts binary directly on Valve's stock firmware, without kexec'ing Debian, was also
tried. It worked in QEMU but was **never run on a real Link**. The obstacles, for anyone who wants to try:

- Autodarts needs glibc 2.28 or newer, and Valve's firmware has 2.19. Autodarts has to run in a chroot that
  carries a newer glibc (Debian 12's works).
- Kernel 3.8 has no `getrandom()`, and `/dev/random` blocks forever on an idle Link. The chroot's `/dev/random`
  has to be mapped to urandom.
- Valve's 3.8 kernel has no webcam support either. V4L2 + uvcvideo can be built from Valve's SDK kernel source
  if dma-buf is stubbed out, but such modules were never loaded on hardware.
- Valve's watchdog resets the box if a process starves the system for 4 s, so the board must run at low
  priority (`nice -n 10`).

The Debian route in this guide avoids all of these.
