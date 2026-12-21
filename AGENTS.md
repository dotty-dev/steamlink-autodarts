# Instructions for AI agents

This file is for coding agents (Claude Code, Codex, Cursor and others) that set up a Steam Link for Autodarts
on someone's behalf. **[README.md](README.md) is the single source for every command.** This file only adds the
order of the work, what a person has to do, the safety rules, the pitfalls, and how to check each step. When the
two seem to disagree, follow the README and report the conflict.

## Who does what

| Step | Agent | Person |
|---|---|---|
| Build the option A kernel (README step 4, *Build*) | ✅ on a Linux PC with Docker or Podman | |
| Download and verify the image, flash the stick (README step 3) | ✅ after the person confirms which disk | plugs the stick into the PC |
| First boot | | moves the stick to the Link, connects Ethernet, powers it on |
| Everything on the Link over SSH (steps 3–6, Wi-Fi) | ✅ | gives the Link's IP address or lets you find it |
| Reboot after the kernel install or Wi-Fi changes | | pulls the power and plugs it back in (the Link can't reboot itself) |
| Sign in to Autodarts (`ad`, step 7) and set up the board | | ✅ their account, their password |
| Throw test darts | | ✅ |

Tell the person exactly when a physical step is needed and what you expect to happen. Then wait for them to say
it's done.

## Safety rules

- **Flashing destroys everything on the target disk.** Before writing, show the person the disk's model, size,
  serial number and current partitions/labels (`lsblk -o NAME,SIZE,MODEL,SERIAL,LABEL,FSTYPE`). Get an explicit
  confirmation for that exact disk. Never guess from the size alone, because many sticks look the same. Never
  write to a disk that holds an existing Link setup unless the person says so.
- **Never write to the Link's internal flash.** Everything lives on the USB stick. The boot script
  `steamlink/factory_test/run.sh` may *read* Valve's partitions (README, 5 GHz section) but must not write to them.
- **Keep a rollback copy.** Copy `/boot` to `/boot.stock` before installing a kernel (README step 4), and back up a
  file before you edit it.
- **Secrets stay on the Link.** Never print, log, commit or send anywhere:
  - Wi-Fi passwords (`/etc/network/interfaces`)
  - anything in `~/.config/autodarts/` (`api_key`, board ID, `web-tokens.json`)
  - the Link's factory data

  Mask values when you show config files, e.g. `sed -E 's/(wpa-psk[[:space:]]+).*/\1<hidden>/'`.
- **Never share an image of a used stick** (README, Notes).
- **The SSH password** is the image's default (`debian` / `steamlink`) until the person changes it. Use it only on
  the person's own Link, and remind them to change it.

## Pitfalls seen in practice

- **`sudo` with a piped password swallows heredocs.** `echo PASS | sudo -S tee FILE <<EOF` writes the password, not
  the heredoc, and can leave `FILE` empty. Write the content to a temp file as the normal user, then run
  `sudo install -m644 /tmp/x /etc/...`. Better still, ask the person to allow passwordless sudo for the setup:
  `/etc/sudoers.d/`, removed afterwards.
- **Use the bookworm image** (README step 3) unless the person asks for bullseye. With bullseye, follow README
  *Bullseye instead of bookworm*, and watch for two problems that don't occur on bookworm:
  - `apt` fails with 404s on `security.debian.org` until `sources.list` points at `archive.debian.org`.
  - DNS empties itself after boot until the `eth0` lines in `/etc/network/interfaces` are commented out. Symptom:
    `/etc/resolv.conf` is 0 bytes, `curl` can't resolve hosts, and Autodarts can't reach its server.
- **Don't cut off your own connection.** Running `wifi-setup`, `ifdown mlan0` or a Wi-Fi driver reload while you're
  connected over Wi-Fi drops your SSH session. Do Wi-Fi work while the Link is also on Ethernet, and test
  Wi-Fi-only with a power-cycle after the person unplugs the cable.
- **New IP, same host key.** Over Wi-Fi the Link gets a different address. With `BatchMode`, SSH fails with "Host key
  verification failed" for the new address. Use `-o HostKeyAlias=<old-ip>` rather than turning off host key
  checking.
- **A Wi-Fi driver reload doesn't restart the chip.** dmesg says "FW already running! Skip FW dnld". Firmware or
  calibration changes need a power-cycle. Band changes from the `force_5ghz` option apply on a module reload.
- **`iw`, `modinfo` and `depmod` are in `/sbin`** (not on the normal user's `PATH`). Use full paths or
  `sudo`.
- **No screen output after boot.** HDMI stays dark once Debian runs. "Did it boot?" means "does it answer on the
  network?" Wait up to 3 minutes before assuming failure. If it fails, the person brings the stick to the PC and you
  restore `/boot.stock` (README step 4, rollback).
- **`localhost` may not reach the Autodarts API on the Link.** Use `127.0.0.1:3180` or the Link's IP.

## Checks after each step

Run these and compare them with what's expected before moving on. Report anything different.

| After | Command (on the Link unless noted) | Expected |
|---|---|---|
| Flashing (PC) | `cmp -n <image size> image.img /dev/sdX` | no output |
| Step 3 basics | `df -h /`; `dpkg -l curl wpasupplicant iw v4l-utils \| grep -c ^ii` | the stick's full size; `4` |
| Any reboot (bullseye: after the DNS fix) | `head -1 /etc/resolv.conf`; `getent hosts github.com` | "Generated by dhcpcd ..."; an address |
| Kernel install + reboot | `uname -r` | `6.1.115-steam-uvc` (bullseye: `5.10.228-steam-uvc`) |
| Cameras | `ls /dev/video*`; `lsmod \| grep uvcvideo` | two nodes per camera; module loaded |
| Wi-Fi | `ip -4 -br addr show mlan0`; `sudo iw dev mlan0 link` | an address; the network's name and frequency |
| 5 GHz + reboot | `sudo dmesg \| grep force_5ghz`; `sudo iw reg get \| head -2`; `sudo iw list \| grep 'Band '` | "enabling 5 GHz"; the country, not `00`; Band 1 and Band 2 |
| Service | `systemctl is-active autodarts` | `active`, also after a reboot |
| After sign-in (person) | `curl -s 127.0.0.1:3180/api/state` | `"connected":true` and status `throw` |
| Detection | `curl -s 127.0.0.1:3180/api/cams/stats`; `sudo journalctl -u autodarts -n 30` | 30 fps per camera; "Calibration OK", "Throw detected" during play |

## Reporting back

At the end, give the person:
- a short summary of what works, what was changed on the stick, and where the backups are
- what still needs them, such as the sign-in

If something behaved differently from the README, offer to fix the README. Keep personal details out of anything
that goes into the repo or an issue: names, addresses, network names, keys, serial numbers.
