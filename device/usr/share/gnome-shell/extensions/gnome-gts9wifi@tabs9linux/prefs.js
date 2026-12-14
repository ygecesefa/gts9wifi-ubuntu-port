// SPDX-License-Identifier: MIT
//
// The extension's own settings page, reachable from the Extensions app or with
//   gnome-extensions prefs gnome-gts9wifi@tabs9linux
//
// The page is built from whatever the helper reports, grouped by the group
// field it carries, so a new control shows up here without touching this file.

import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences, gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

import {helperAvailable, listControls, setControl} from './deviceControls.js';

export default class Gts9wifiPreferences extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const page = new Adw.PreferencesPage({
            title: _('Device controls'),
            icon_name: 'preferences-system-symbolic',
        });

        const controls = helperAvailable() ? listControls() : [];
        if (controls.length === 0) {
            const group = new Adw.PreferencesGroup();
            group.add(new Adw.ActionRow({
                title: _('No device controls found'),
                subtitle: _('This extension only does anything on the Galaxy Tab S9 Wi-Fi (SM-X710) Linux ports.'),
            }));
            page.add(group);
            window.add(page);
            return;
        }

        const groups = new Map();
        for (const control of controls) {
            if (!groups.has(control.group)) {
                const group = new Adw.PreferencesGroup({title: control.group});
                groups.set(control.group, group);
                page.add(group);
            }

            const row = new Adw.SwitchRow({
                title: control.label,
                subtitle: control.description,
                active: control.enabled,
            });

            // Reverting `active` after a refusal re-emits this signal, so guard
            // against recursing into it.
            let reverting = false;
            row.connect('notify::active', () => {
                if (reverting)
                    return;
                if (setControl(control.name, row.active))
                    return;

                reverting = true;
                row.active = !row.active;
                reverting = false;
            });

            groups.get(control.group).add(row);
        }

        const boot = this._bootGroup();
        if (boot)
            page.add(boot);
        page.add(this._lockGroup());
        page.add(this._touchscreenGroup());
        page.add(this._keyboardGroup());
        window.add(page);
    }

    // The boot animation gts9wifi-boot-animation plays: one of the videos in
    // animations.list (id|label per line, written by the image build), saved
    // as its id in /var/lib/gts9wifi/boot-animation, which the boot service
    // reads.  The directory belongs to group video, as for the controls above.
    _bootGroup() {
        let lines;
        try {
            const [, bytes] = GLib.file_get_contents('/usr/share/gts9wifi/boot-animation/animations.list');
            lines = new TextDecoder().decode(bytes).split('\n');
        } catch {
            return null;
        }
        const ids = [];
        const labels = new Gtk.StringList();
        for (const line of lines) {
            const [id, label] = line.split('|');
            if (!id)
                continue;
            ids.push(id);
            labels.append(label || id);
        }
        if (ids.length === 0)
            return null;

        const choice = '/var/lib/gts9wifi/boot-animation';
        let current = 'blackhole';
        try {
            current = new TextDecoder().decode(GLib.file_get_contents(choice)[1]).trim();
        } catch {}

        const group = new Adw.PreferencesGroup({title: _('Boot')});
        const row = new Adw.ComboRow({
            title: _('Boot animation'),
            subtitle: _('Shown from the moment the screen comes on until the login screen.'),
            model: labels,
            selected: Math.max(0, ids.indexOf(current)),
        });
        row.connect('notify::selected', () => {
            try {
                GLib.file_set_contents(choice, `${ids[row.selected]}\n`);
            } catch (e) {
                logError(e, 'gts9wifi: cannot save the boot animation');
            }
        });
        group.add(row);
        return group;
    }

    // GNOME's own lock settings: lock-enabled covers the screen blanking after
    // idle, Ubuntu's ubuntu-lock-on-suspend the suspend; gts9wifi-power-key
    // reads lock-enabled and does not lock before suspending when it is off.
    _lockGroup() {
        const group = new Adw.PreferencesGroup({title: _('Screen lock')});
        this._screensaver = new Gio.Settings({schema_id: 'org.gnome.desktop.screensaver'});
        // Off by default (GNOME's default: lock-enabled true).
        const row = new Adw.SwitchRow({
            title: _('Wake without the password'),
            subtitle: _('The password is asked once, at login: after that the power key and the screen timeout only turn the screen off, and waking goes straight back to the desktop.'),
        });
        this._screensaver.bind('lock-enabled', row, 'active',
            Gio.SettingsBindFlags.DEFAULT | Gio.SettingsBindFlags.INVERT_BOOLEAN);
        row.connect('notify::active', () => {
            if (this._screensaver.settings_schema.has_key('ubuntu-lock-on-suspend'))
                this._screensaver.set_boolean('ubuntu-lock-on-suspend', !row.active);
        });
        group.add(row);
        return group;
    }

    _touchscreenGroup() {
        const settings = this.getSettings();
        const group = new Adw.PreferencesGroup({title: _('Touchscreen')});
        const modes = ['off', 'two-finger-tap', 'long-press', 'both'];
        const labels = Gtk.StringList.new([
            _('Off'),
            _('Two-finger tap'),
            _('One-finger long press'),
            _('Both (two-finger tap + long press)'),
        ]);

        const current = settings.get_string('touch-right-click-mode');
        const modeRow = new Adw.ComboRow({
            title: _('Touchscreen right-click'),
            subtitle: _('Trigger a global right-click (including X11/Wayland apps) by finger touch without affecting scroll, pinch-zoom, or the on-screen keyboard.'),
            model: labels,
            selected: Math.max(0, modes.indexOf(current)),
        });

        const delayRow = new Adw.SpinRow({
            title: _('Long-press delay (ms)'),
            subtitle: _('How long to hold one finger still before right-click arms (lift to open menu).'),
            adjustment: new Gtk.Adjustment({
                lower: 300,
                upper: 1200,
                step_increment: 50,
                page_increment: 100,
                value: settings.get_int('touch-right-click-delay'),
            }),
        });
        settings.bind('touch-right-click-delay', delayRow, 'value',
            Gio.SettingsBindFlags.DEFAULT);

        const syncSensitivity = mode => {
            delayRow.sensitive = mode === 'long-press' || mode === 'both';
        };
        syncSensitivity(current);

        let syncing = false;
        modeRow.connect('notify::selected', () => {
            if (syncing)
                return;
            const mode = modes[modeRow.selected] ?? 'two-finger-tap';
            settings.set_string('touch-right-click-mode', mode);
            syncSensitivity(mode);
        });
        settings.connect('changed::touch-right-click-mode', () => {
            const mode = settings.get_string('touch-right-click-mode');
            const idx = modes.indexOf(mode);
            syncSensitivity(mode);
            if (idx >= 0 && modeRow.selected !== idx) {
                syncing = true;
                modeRow.selected = idx;
                syncing = false;
            }
        });

        group.add(modeRow);
        group.add(delayRow);
        return group;
    }

    _keyboardGroup() {
        const group = new Adw.PreferencesGroup({title: _('Keyboard')});
        const row = new Adw.SwitchRow({
            title: _('Floating keyboard button'),
            subtitle: _('A draggable button that opens the on-screen keyboard, for apps that do not open it on their own (X11 apps, Wine).'),
        });
        this.getSettings().bind('keyboard-button', row, 'active',
            Gio.SettingsBindFlags.DEFAULT);
        group.add(row);
        return group;
    }
}
