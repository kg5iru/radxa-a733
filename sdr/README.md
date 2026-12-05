# Radxa Cubie A7Z SDR image

Radxa OS (Debian trixie) for the Radxa Cubie A7Z with the SX1255 HAT and
MMDVM stack built and installed:

| Component | Source | Installed as |
| --- | --- | --- |
| SoapySX (SoapySDR driver) and Cubie A7Z overlays | [kg5iru/sxxcvr](https://github.com/kg5iru/sxxcvr), pinned by SoapySX-M17-HAT | SoapySDR module, overlays in `/boot/dtbo` |
| MMDVM-Multi, MMDVM-IQ, MMDVM-Host (M17 integration) | [kg5iru/MMDVM-Multi](https://github.com/kg5iru/MMDVM-Multi), [kg5iru/MMDVM-IQ](https://github.com/kg5iru/MMDVM-IQ), [kg5iru/MMDVM-Host](https://github.com/kg5iru/MMDVM-Host), pinned by SoapySX-M17-HAT | built in `/usr/src/SoapySX-M17-HAT`, linked into `/usr/local/bin` |
| Seven-channel supervisor, templates, diagnostics | [kg5iru/SoapySX-M17-HAT](https://github.com/kg5iru/SoapySX-M17-HAT) | `/usr/src/SoapySX-M17-HAT`, `mmdvm-seven-channel.service` (not enabled) |
| MMDVM-Display | [kg5iru/MMDVM-Display](https://github.com/kg5iru/MMDVM-Display) `m17-integration` | `/usr/local/bin/MMDVM-Display`, `/etc/MMDVM-Display.ini` |
| HAT hardware | [kg5iru/SX1255-Tetra-TMO-HS-HAT](https://github.com/kg5iru/SX1255-Tetra-TMO-HS-HAT) | `sxceiver-v1.0` overlay profile |

The Mosquitto MQTT broker runs on localhost for the MMDVM programs.

## Build the image

Run **Actions → Build SDR image → Run workflow** and choose the HAT overlay
to enable. The image is attached to the run as an artifact (and as a
pre-release when *Publish pre-release* is ticked). Flash the `.img.xz` to a
microSD card as with any Radxa image.

The workflow is the normal rsdk build plus
[`rsdk-customize.py`](rsdk-customize.py), which adds the packages from
[`packages.txt`](packages.txt) and runs
[`install-sdr-stack.sh`](install-sdr-stack.sh) inside the new rootfs.
Default source revisions are in [`sources.env`](sources.env).

## Install on an existing Radxa OS

```sh
git clone https://github.com/kg5iru/radxa-a733.git
sudo radxa-a733/sdr/install-sdr-stack.sh --hat sxceiver-v1.0
sudo reboot
```

## Choose the HAT

| Profile | HAT |
| --- | --- |
| `sxceiver-v1.0` | Original SXceiver 1.0, Z32IT LittlePA/BigPA (SX1255-Tetra-TMO-HS-HAT) |
| `sxceiver` | Original SXceiver, hardware 1.1 or later |
| `m17` | M17 Project SX1255 HAT |
| `none` | No HAT overlay |

```sh
sudo sx1255-hat-select m17
sudo reboot
sx1255-hat-select status
```

Pin mapping and verification steps are in
[Radxa Cubie A7Z](https://github.com/kg5iru/SoapySX-M17-HAT/blob/main/docs/RADXA_CUBIE_A7Z.md).

## First boot

```sh
aplay -l | grep SX1255
sudo SoapySDRUtil --probe="driver=sx"

cd /usr/src/SoapySX-M17-HAT
sudo cp config/site.example.ini config/site.ini
sudoedit config/site.ini
./tools/run-seven-channel.py --check
sudo systemctl enable --now mmdvm-seven-channel
```

The service only starts once `config/site.ini` exists. Confirm band plan,
licence, filtering and duplex isolation before transmitting.

## Logs

The image limits how much the station logs to the microSD card:

| What | Limit | File |
| --- | --- | --- |
| systemd journal (stdout of every MMDVM program run as a unit) | 256 MB on disk, files up to 32 MB, kept 1 month, 1 GB always left free; flushed to the card every 5 minutes | `/etc/systemd/journald.conf.d/60-radxa-a733-sdr.conf` |
| Supervisor logs, `/tmp/mmdvm-seven-channel/*.log` (RAM) | rotated at 8 MB, 4 kept, compressed | `/etc/logrotate.d/radxa-a733-sdr` |
| Fixed-name log files in `/var/log/mmdvm` (`FileRotate=0`) | rotated daily or at 20 MB, 7 kept, compressed | `/etc/logrotate.d/radxa-a733-sdr` |
| Dated log files in `/var/log/mmdvm` (`FileRotate=1`) | deleted after 14 days | `/etc/tmpfiles.d/radxa-a733-sdr.conf` |

logrotate runs hourly (`/etc/systemd/system/logrotate.timer.d/radxa-a733-sdr.conf`)
so the size limits apply within the hour. Mosquitto and other Debian
packages keep their own logrotate rules.

```sh
journalctl --disk-usage
journalctl -u mmdvm-seven-channel -f
sudo logrotate --debug /etc/logrotate.d/radxa-a733-sdr   # dry run
```

Change a limit with your own drop-in, for example
`/etc/systemd/journald.conf.d/90-local.conf` with `SystemMaxUse=1G`, then
`sudo systemctl restart systemd-journald`.

## Update

Follow *Update an existing installation* in the SoapySX-M17-HAT README, or
pull the sources and run the installer again:

```sh
sudo git -C /usr/src/SoapySX-M17-HAT pull --ff-only
sudo git -C /usr/src/SoapySX-M17-HAT submodule update --init --recursive
sudo /usr/local/share/radxa-a733-sdr/install-sdr-stack.sh --no-apt
```

Re-running the installer keeps the enabled overlay unless `--hat` is given.
