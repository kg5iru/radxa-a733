#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Build and install the SX1255 HAT / MMDVM stack on Radxa OS for the
# Radxa Cubie A7Z (Allwinner A733):
#
#   * SoapySX (SoapySDR driver for SX1255 HATs) and the Cubie A7Z overlays
#     from kg5iru/sxxcvr
#   * MMDVM-Multi, MMDVM-IQ and MMDVM-Host (M17 integration branches) and
#     the seven-channel supervisor from kg5iru/SoapySX-M17-HAT
#   * MMDVM-Display from kg5iru/MMDVM-Display
#
# The same script runs inside the image build (in a chroot of the new
# rootfs) and on a running board:
#
#   sudo ./install-sdr-stack.sh [--hat PROFILE] [--no-apt] [--jobs N]
#
# Sources are cloned into /usr/src unless they are already there, so the
# update steps in the SoapySX-M17-HAT README keep working on the image.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=sources.env
. "$SCRIPT_DIR/sources.env"

SRC_DIR=/usr/src
SHARE_DIR=/usr/local/share/radxa-a733-sdr
HAT=""
RUN_APT=true
JOBS="$(nproc)"

usage() {
	cat <<EOF
Usage: $0 [--hat PROFILE] [--no-apt] [--jobs N] [--src-dir DIR]

  --hat PROFILE   Overlay to enable: sxceiver, sxceiver-v1.0 (also Z32IT
                  LittlePA/BigPA), m17 or none. Default: keep the enabled
                  overlay, or $SX1255_HAT on a first install.
  --no-apt        Do not install packages (the image build installs them).
  --jobs N        Parallel build jobs. Default: $JOBS
  --src-dir DIR   Where sources live. Default: $SRC_DIR
EOF
}

while (($#)); do
	case "$1" in
	--hat) HAT="$2"; shift 2 ;;
	--no-apt) RUN_APT=false; shift ;;
	--jobs) JOBS="$2"; shift 2 ;;
	--src-dir) SRC_DIR="$2"; shift 2 ;;
	-h | --help) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done

if ((EUID != 0)); then
	echo "Run as root (sudo)." >&2
	exit 1
fi

log() { printf '\n==> %s\n' "$*"; }

HAT_TREE="$SRC_DIR/SoapySX-M17-HAT"
DISPLAY_TREE="$SRC_DIR/MMDVM-Display"

if $RUN_APT; then
	log "Installing packages"
	mapfile -t packages < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$SCRIPT_DIR/packages.txt")
	apt-get update
	DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
fi

# Clone a repository at a branch, tag or commit unless it is already there.
fetch() {
	local repo="$1" ref="$2" dest="$3"
	if [[ -d "$dest/.git" ]]; then
		echo "Using existing $dest"
		return
	fi
	log "Cloning $repo ($ref)"
	git clone "$repo" "$dest"
	git -C "$dest" checkout --detach "$ref"
	git -C "$dest" submodule update --init --recursive
}

mkdir -p "$SRC_DIR"
fetch "$SOAPYSX_M17_HAT_REPO" "$SOAPYSX_M17_HAT_REF" "$HAT_TREE"
fetch "$MMDVM_DISPLAY_REPO" "$MMDVM_DISPLAY_REF" "$DISPLAY_TREE"

for sub in sxxcvr MMDVM-Multi MMDVM-IQ MMDVM-Host; do
	if [[ -z "$(ls -A "$HAT_TREE/$sub" 2>/dev/null)" ]]; then
		echo "$HAT_TREE/$sub is empty; run: git -C $HAT_TREE submodule update --init --recursive" >&2
		exit 1
	fi
done

log "Building SoapySX"
cmake -S "$HAT_TREE/sxxcvr/SoapySX" -B "$HAT_TREE/sxxcvr/SoapySX/build" \
	-DCMAKE_BUILD_TYPE=Release -DINSTALL_PIPEWIRE_CONF=OFF
cmake --build "$HAT_TREE/sxxcvr/SoapySX/build" -j"$JOBS"
cmake --install "$HAT_TREE/sxxcvr/SoapySX/build"
ldconfig

# Built in place, as the SoapySX-M17-HAT README does, because the
# seven-channel supervisor runs the binaries from the source tree.
for prog in MMDVM-Multi MMDVM-IQ MMDVM-Host; do
	log "Building $prog"
	make -C "$HAT_TREE/$prog" -j"$JOBS"
	ln -sf "$HAT_TREE/$prog/$prog" "/usr/local/bin/$prog"
done

log "Building MMDVM-Display"
make -C "$DISPLAY_TREE" -j"$JOBS"
install -m 0755 "$DISPLAY_TREE/MMDVM-Display" "$DISPLAY_TREE/NextionUpdater" /usr/local/bin/
if [[ ! -e /etc/MMDVM-Display.ini ]]; then
	install -m 0644 "$DISPLAY_TREE/MMDVM-Display.ini" /etc/MMDVM-Display.ini
fi

log "Building Cubie A7Z overlays"
make -C "$HAT_TREE/sxxcvr/dts" cubie-a7z-overlays

log "Installing helpers"
install -d "$SHARE_DIR"
install -m 0755 "$SCRIPT_DIR/install-sdr-stack.sh" "$SHARE_DIR/"
install -m 0644 "$SCRIPT_DIR/sources.env" "$SCRIPT_DIR/packages.txt" "$SHARE_DIR/"
install -m 0755 "$SCRIPT_DIR/files/usr/local/sbin/sx1255-hat-select" /usr/local/sbin/
install -m 0644 "$SCRIPT_DIR/files/etc/systemd/system/mmdvm-seven-channel.service" /etc/systemd/system/

# Install the overlays disabled, then enable the selected one.
sx1255-hat-select --install-overlays "$HAT_TREE/sxxcvr/dts/build"
if [[ -z "$HAT" ]]; then
	if sx1255-hat-select status | grep -q '^enabled at next boot: none$'; then
		HAT="$SX1255_HAT"
	fi
fi
if [[ -n "$HAT" ]]; then
	sx1255-hat-select "$HAT"
elif command -v u-boot-update >/dev/null; then
	u-boot-update
fi

log "Installing log limits and rotation"
# journald caps, logrotate rules for MMDVM log files, an hourly logrotate
# run, and age-based cleanup of dated MMDVM logs. See README.md.
install -D -m 0644 "$SCRIPT_DIR/files/etc/systemd/journald.conf.d/60-radxa-a733-sdr.conf" \
	/etc/systemd/journald.conf.d/60-radxa-a733-sdr.conf
install -D -m 0644 "$SCRIPT_DIR/files/etc/logrotate.d/radxa-a733-sdr" /etc/logrotate.d/radxa-a733-sdr
install -D -m 0644 "$SCRIPT_DIR/files/etc/systemd/system/logrotate.timer.d/radxa-a733-sdr.conf" \
	/etc/systemd/system/logrotate.timer.d/radxa-a733-sdr.conf
install -D -m 0644 "$SCRIPT_DIR/files/etc/tmpfiles.d/radxa-a733-sdr.conf" /etc/tmpfiles.d/radxa-a733-sdr.conf
install -d -m 2755 /var/log/journal
# On a running board apply them now; in the image build they apply at first boot.
if [[ -d /run/systemd/system ]] && ! systemd-detect-virt --quiet --chroot; then
	systemctl daemon-reload
	systemctl restart systemd-journald
	systemctl enable --now logrotate.timer systemd-tmpfiles-clean.timer
else
	systemctl enable logrotate.timer systemd-tmpfiles-clean.timer || true
fi
if command -v logrotate >/dev/null; then
	logrotate --debug /etc/logrotate.d/radxa-a733-sdr >/dev/null
fi

log "Done"
cat <<EOF
SoapySX:        $(SoapySDRUtil --info 2>/dev/null | grep -o 'SXSupport[^ ]*' | head -1 || echo installed)
Sources:        $HAT_TREE, $DISPLAY_TREE
HAT overlay:    $(sx1255-hat-select status | head -1 | sed 's/.*: //') (change with: sudo sx1255-hat-select <profile>)
Logs:           journal capped at 256 MB (journalctl --disk-usage), MMDVM log files rotated hourly

Next: create $HAT_TREE/config/site.ini from site.example.ini, check it with
  $HAT_TREE/tools/run-seven-channel.py --check
and start the seven channels with
  sudo systemctl enable --now mmdvm-seven-channel
EOF
