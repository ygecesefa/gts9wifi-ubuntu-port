# v0.5.1 "GalaxyDeck" — Ubuntu 24.04 for the Galaxy Tab S9 Wi-Fi (SM-X710)

A fix-up of [v0.5.0](RELEASE-NOTES-v0.5.0.md): the book cover, Wi-Fi that
kept asking for its password, and new controller features for Remote Play
and games.

**Testing status:** every change below was used on the tablet (the author's
own card). The v0.5.1 image as a whole has not been installed on a real
tablet before release: reports are welcome (issues on GitHub).
`GTS9W_BACK/android-restore.zip` takes the tablet back to Android, as before.

## The one file you need

`ubuntu-gts9wifi-v0.5.1-installer.zip` (check it with the `.sha256` next to
it), installed like v0.5.0: from the Magisk app as a module, or as a
recovery zip ([INSTALL.md](INSTALL.md)).

## Fixes

- **Closing the book cover no longer turns the screen on.** The cover's
  magnet switch woke the tablet on both edges, so closing it over a tablet
  that was already asleep woke it again (screen on, then asleep ~9 s later).
  Now only opening the cover wakes it. One property in the device tree
  (kernel patch `0018`); the kernel itself is unchanged.
  For about 10 seconds after the cover is opened or the screen rotates,
  GNOME holds back the cover's sleep (it waits for the display to settle);
  a cover closed in that window puts the tablet to sleep once it ends.
- **Wi-Fi remembers its password.** The Wi-Fi chip makes up a new hardware
  address at every boot (the real one is set on top of it from EFS). A
  network added in GNOME Settings was tied to that made-up address, so after
  the next boot it no longer matched: the password was asked again and
  "GCSFS 1", "GCSFS 2"… copies piled up. `gts9wifi-wifi-unbind` releases
  such networks at every boot. Already-made copies can be removed in
  Settings > Wi-Fi.

## New

- **Tablet motion as controller gyro** (Game Manager > Controllers, off by
  default): the connected controller and the tablet's gyroscope and
  accelerometer become one virtual DualSense with motion sensors, about
  200 updates per second. For a controller without gyro (Razer Kishi and
  similar) in PS5 Remote Play and games with motion aiming. While it is on,
  the real controller is taken over by the bridge. Details:
  [packaging/gyropad](../../packaging/gyropad/README.md).
- **chiaki-ng (PS5/PS4 Remote Play):**
  - *Fullscreen* switch in the stream menu (a touch screen has no F11).
  - **L2 + R2 + L3 + R3** on the controller toggles full screen.
  - Bundle from the `chiaki-ng-gts9wifi-3` release (`8b2202e3…`).
  - The zero-copy video path is built in but off: it crashes on this
    tablet's decoder output for now (`CHIAKI_V4L2M2M_COPY=1` is set for the
    app, the same path as before).

## Already in the image (from v0.5.0)

- **Steam (ARM64)** with Windows games through **Proton (ARM64)**, opening
  in **Big Picture** at login inside **gamescope** (1920×1200 by default);
  *Switch to Desktop* in the Steam menu goes to GNOME and back.
- **Turnip 26.3** Vulkan driver for games (the desktop keeps Mesa 25.2).
- **Galaxy Game Manager**: fps cap, Big Picture resolution, keep the screen
  on and lock rotation while a game runs, heat protection (closes a game
  that runs too hot, with a notice), emulators, controller tools.
- **Emulators** with one tap (*InstAll Emulators* on the desktop):
  RetroArch, DuckStation, Play!, RPCS3, PPSSPP, Dolphin, Ryujinx, Eden,
  xemu, melonDS, Flycast, MAME, plus AntiMicroX and jstest-gtk.
- **PS5/PS4 Remote Play** (chiaki-ng) with hardware video decoding.
- Console-style start: automatic login, no lock screen, a reminder to
  change the default password.

## Known issues

As in [v0.5.0](RELEASE-NOTES-v0.5.0.md#known-issues).
