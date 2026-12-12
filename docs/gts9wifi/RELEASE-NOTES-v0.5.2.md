# v0.5.2 "GalaxyDeck" — Experimental Galaxy Tab S9 5G (`SM-X716`) support

Same Ubuntu 24.04 image and kernel as [v0.5.1](RELEASE-NOTES-v0.5.1.md), with
the installer, switch zips and Magisk module updated to also accept the
**Galaxy Tab S9 5G (`SM-X716` / `SM-X716B` / `SM-X716N`, codename `gts9`)**
as **experimental**.

> **Already on v0.5.1 on an SM-X710 (Wi-Fi)?** You do not need to reinstall:
> the Ubuntu root filesystem and kernel are unchanged.

## Experimental Galaxy Tab S9 5G (`SM-X716`) support

Comparing Samsung's stock DTBOs for `SM-X710` (`gts9wifi`) and `SM-X716B`
(`gts9`) shows the same `qcom,board-id` (`0x10008 0x04`), `qcom,msm-id`,
display, touch, S Pen, audio, Wi-Fi/BT, GPU, VPU, cameras, charging, USB,
microSD and fingerprint hardware (the 5G DTBO only adds cellular antenna SAR
grip sensors).

- **Not yet tested on real 5G hardware:** please report results (success or
  failure) in GitHub Issues.
- **No 5G / cellular modem in Ubuntu:** the modem remoteproc stays disabled;
  connectivity in Ubuntu is Wi-Fi and Bluetooth only.
- **Safety checks unchanged:** the installer still verifies exact partition
  sizes (`boot`, `init_boot`, `vendor_boot`, `dtbo`), backs up your tablet's
  own Android boot images into `GTS9W_BACK/android-restore.zip` before writing
  anything, rejects `gts9p*` (S9+), `gts9u*` (S9 Ultra) and `gts9fe*` (S9 FE),
  and asks for explicit confirmation when a 5G model is detected.
- **Keep a way back:** keep `GTS9W_BACK/android-restore.zip` and a PC with
  `fastboot` / Odin ready in case it does not boot on your variant.

## What changed from v0.5.1

- `installer/install.sh`: accept `SM-X716*` / `SM-X718*` (`gts9`, `gts95g`,
  `gts9xx`, `gts9eea`, `gts9ks`, `gts9zc`, `gts9zh`) with an experimental 5G
  warning and confirmation prompt; keep rejecting S9+, S9 Ultra and S9 FE.
- `installer/restore.sh` and `dualboot/to-ubuntu.sh`: accept the same 5G
  models (and check `ro.product.vendor.device` first, which also helps ported
  Android ROMs on SM-X710).
- Magisk module title, WebUI subtitle, `README.md` and `INSTALL.md` updated.

## The one file you need

`ubuntu-gts9wifi-v0.5.2-installer.zip` (verify with the `.sha256` next to it),
installed from the Magisk app as a module or from recovery ([INSTALL.md](INSTALL.md)).
