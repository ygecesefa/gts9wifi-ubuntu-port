// SPDX-License-Identifier: MIT
//
// All of this extension's UI is its settings page (prefs.js), which is where
// the device-specific controls live.  There is deliberately no panel or Quick
// Settings presence: these are set-once controls rather than something worth
// toggling from the top bar, and on a tablet a stray panel toggle is easy to
// hit by accident.
//
// The extension also has to be enabled for its settings page to be reachable
// from the Extensions app.  At runtime it helps the on-screen keyboard:
// oskFocus.js opens it for touch-focused text fields of Chromium-based apps,
// keyboardButton.js adds a floating button for apps that never ask for it.
// sleepWarning.js keeps gsd-power's "Automatic suspend" warning from
// lighting the dark screen (which kept the tablet from ever suspending).

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

import {KeyboardButton} from './keyboardButton.js';
import {OskFocus} from './oskFocus.js';
import {SleepWarning} from './sleepWarning.js';
import {TouchRightClick} from './touchRightClick.js';

export default class Gts9wifiExtension extends Extension {
    enable() {
        const settings = this.getSettings();
        this._oskFocus = new OskFocus();
        this._oskFocus.enable();
        this._keyboardButton = new KeyboardButton(settings);
        this._keyboardButton.enable();
        this._touchRightClick = new TouchRightClick(settings,
            (x, y) => this._keyboardButton?.containsPoint(x, y) ?? false);
        this._touchRightClick.enable();
        this._sleepWarning = new SleepWarning();
        this._sleepWarning.enable();
    }

    disable() {
        this._sleepWarning?.disable();
        this._sleepWarning = null;
        this._touchRightClick?.disable();
        this._touchRightClick = null;
        this._keyboardButton?.disable();
        this._keyboardButton = null;
        this._oskFocus?.disable();
        this._oskFocus = null;
    }
}
