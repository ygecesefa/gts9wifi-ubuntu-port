// SPDX-License-Identifier: MIT
//
// Global touchscreen right-click gestures for GNOME Shell on Wayland.
//
// Observes touchscreen events passively on global.stage (never swallowing
// events or breaking scroll, pinch-zoom, 3-finger overview, OSK typing, or
// optical fingerprint capture) and injects a standard right-click through
// Clutter's virtual pointer once the gesture completes cleanly.
//
// Modes (GSettings org.gnome.shell.extensions.gts9wifi):
//   - off            : disabled
//   - two-finger-tap : two-finger tap (or hold target + tap 2nd finger)
//   - long-press     : stationary one-finger hold with visual ring feedback
//   - both           : both gestures enabled

import Clutter from 'gi://Clutter';
import GLib from 'gi://GLib';
import St from 'gi://St';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {TouchRightClickRecognizer} from './touchRightClickLogic.js';

const FINGERPRINT_ACTIVE_LEASE = '/run/gts9wifi-fingerprint/active';
const CLICK_DELAY_MS = 20;
const CLICK_HOLD_MS = 25;
const RIPPLE_SIZE = 56;

export class TouchRightClick {
    constructor(settings, isIgnoredPoint = null) {
        this._settings = settings;
        this._isIgnoredPoint = isIgnoredPoint;
        this._recognizer = new TouchRightClickRecognizer();
        this._virtualPointer = null;
        this._stageId = 0;
        this._modeChangedId = 0;
        this._delayChangedId = 0;
        this._sessionId = 0;
        this._longPressId = 0;
        this._clickDelayId = 0;
        this._releaseId = 0;
        this._buttonPressed = false;
        this._ripple = null;
    }

    enable() {
        this._modeChangedId = this._settings.connect('changed::touch-right-click-mode',
            () => this._syncSettings());
        this._delayChangedId = this._settings.connect('changed::touch-right-click-delay',
            () => this._syncSettings());
        this._sessionId = Main.sessionMode.connect('updated',
            () => this._onSessionChanged());
        this._syncSettings();
    }

    disable() {
        if (this._modeChangedId)
            this._settings.disconnect(this._modeChangedId);
        this._modeChangedId = 0;
        if (this._delayChangedId)
            this._settings.disconnect(this._delayChangedId);
        this._delayChangedId = 0;
        if (this._sessionId)
            Main.sessionMode.disconnect(this._sessionId);
        this._sessionId = 0;

        this._disconnectStage();
        this._cancelTimers();
        this._releaseButtonIfPressed();
        this._recognizer.reset();
        this._virtualPointer = null;
        if (this._ripple) {
            this._ripple.remove_all_transitions?.();
            Main.layoutManager.removeChrome(this._ripple);
            this._ripple.destroy();
            this._ripple = null;
        }
    }

    _syncSettings() {
        const mode = this._settings.get_string('touch-right-click-mode');
        const delayMs = this._settings.get_int('touch-right-click-delay');
        this._recognizer.setConfig(mode, delayMs);
        this._cancelLongPress();

        if (this._recognizer.mode === 'off') {
            this._disconnectStage();
            return;
        }
        try {
            this._ensureRipple();
        } catch (error) {
            console.error(`GTS9WIFI touch ripple init failed: ${error.message}`);
        }
        this._connectStage();
    }

    _onSessionChanged() {
        if (Main.sessionMode.isLocked || Main.sessionMode.isGreeter) {
            this._cancelLongPress();
            this._recognizer.reset();
            this._ripple?.hide();
        }
    }

    _connectStage() {
        if (this._stageId)
            return;
        this._stageId = global.stage.connect('captured-event::touch',
            (_stage, event) => this._onTouchEvent(event));
    }

    _disconnectStage() {
        if (this._stageId)
            global.stage.disconnect(this._stageId);
        this._stageId = 0;
    }

    _ensureRipple() {
        if (this._ripple)
            return;
        this._ripple = new St.Widget({
            reactive: false,
            visible: false,
            width: RIPPLE_SIZE,
            height: RIPPLE_SIZE,
            style: `border-radius: ${RIPPLE_SIZE / 2}px;` +
                'border: 3px solid rgba(56, 189, 248, 0.92);' +
                'background-color: rgba(56, 189, 248, 0.16);',
        });
        this._ripple.set_pivot_point(0.5, 0.5);
        Main.layoutManager.addTopChrome(this._ripple,
            {trackFullscreen: true, affectsInputRegion: false});
        this._ripple.hide();
    }

    _showRipple(x, y) {
        if (!this._ripple || Main.sessionMode.isLocked || Main.sessionMode.isGreeter)
            return;
        this._ripple.remove_all_transitions?.();
        this._ripple.set_position(
            Math.round(x - RIPPLE_SIZE / 2),
            Math.round(y - RIPPLE_SIZE / 2));
        this._ripple.set_scale(0.55, 0.55);
        this._ripple.opacity = 230;
        this._ripple.show();
        this._ripple.ease({
            scale_x: 1.28,
            scale_y: 1.28,
            opacity: 0,
            duration: 240,
            mode: Clutter.AnimationMode.EASE_OUT_QUAD,
            onComplete: () => this._ripple?.hide(),
        });
    }

    _isTouchscreenEvent(event) {
        const device = event.get_device?.();
        if (!device)
            return true;
        const dtype = device.get_device_type();
        return dtype === Clutter.InputDeviceType.TOUCHSCREEN_DEVICE ||
            dtype === Clutter.InputDeviceType.POINTER_DEVICE;
    }

    _isInKeyboardBox(x, y) {
        if (!Main.keyboard?.visible)
            return false;
        const box = Main.layoutManager.keyboardBox;
        if (!box?.visible)
            return false;
        const [bx, by] = box.get_transformed_position();
        const [bw, bh] = box.get_transformed_size();
        return x >= bx && x <= bx + bw && y >= by && y <= by + bh;
    }

    _isFingerprintActive() {
        return GLib.file_test(FINGERPRINT_ACTIVE_LEASE, GLib.FileTest.EXISTS);
    }

    _onTouchEvent(event) {
        if (this._recognizer.mode === 'off')
            return Clutter.EVENT_PROPAGATE;
        if (Main.sessionMode.isLocked || Main.sessionMode.isGreeter)
            return Clutter.EVENT_PROPAGATE;
        if (!this._isTouchscreenEvent(event))
            return Clutter.EVENT_PROPAGATE;

        const seq = event.get_event_sequence?.();
        const slot = typeof seq?.get_slot === 'function'
            ? seq.get_slot() : String(seq ?? 0);
        const [x, y] = event.get_coords();
        const nowMs = Math.floor(GLib.get_monotonic_time() / 1000);
        const type = event.type();

        let result = {action: 'none'};

        if (type === Clutter.EventType.TOUCH_BEGIN) {
            if (this._isInKeyboardBox(x, y) ||
                this._isFingerprintActive() ||
                this._isIgnoredPoint?.(x, y)) {
                this._cancelLongPress();
                this._recognizer.reset();
                return Clutter.EVENT_PROPAGATE;
            }
            result = this._recognizer.onTouchBegin(slot, x, y, nowMs);
        } else if (type === Clutter.EventType.TOUCH_UPDATE) {
            result = this._recognizer.onTouchUpdate(slot, x, y);
        } else if (type === Clutter.EventType.TOUCH_END) {
            result = this._recognizer.onTouchEnd(slot, x, y, nowMs);
        } else if (type === Clutter.EventType.TOUCH_CANCEL) {
            result = this._recognizer.onTouchCancel(slot);
        }

        this._handleResult(result);
        return Clutter.EVENT_PROPAGATE;
    }

    _handleResult(result) {
        if (!result || result.action === 'none')
            return;

        if (result.action === 'schedule-long-press') {
            this._cancelLongPress();
            const targetSlot = result.slot;
            this._longPressId = GLib.timeout_add(
                GLib.PRIORITY_DEFAULT, result.delayMs, () => {
                    this._longPressId = 0;
                    if (Main.sessionMode.isLocked || Main.sessionMode.isGreeter)
                        return GLib.SOURCE_REMOVE;
                    const armed = this._recognizer.onLongPressTimeout(targetSlot);
                    if (armed.action === 'long-press-armed')
                        this._showRipple(armed.x, armed.y);
                    return GLib.SOURCE_REMOVE;
                });
            return;
        }

        if (result.action === 'cancel-long-press') {
            this._cancelLongPress();
            return;
        }

        if (result.action === 'right-click') {
            this._cancelLongPress();
            if (result.reason === 'two-finger-tap')
                this._showRipple(result.x, result.y);
            this._scheduleRightClick(result.x, result.y);
        }
    }

    _ensureVirtualPointer() {
        if (!this._virtualPointer) {
            const seat = Clutter.get_default_backend().get_default_seat();
            this._virtualPointer = seat.create_virtual_device(
                Clutter.InputDeviceType.POINTER_DEVICE);
        }
        return this._virtualPointer;
    }

    _scheduleRightClick(x, y) {
        if (this._clickDelayId) {
            GLib.source_remove(this._clickDelayId);
            this._clickDelayId = 0;
        }
        const tx = Math.round(x);
        const ty = Math.round(y);
        this._clickDelayId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, CLICK_DELAY_MS, () => {
            this._clickDelayId = 0;
            if (Main.sessionMode.isLocked || Main.sessionMode.isGreeter)
                return GLib.SOURCE_REMOVE;
            try {
                const pointer = this._ensureVirtualPointer();
                this._releaseButtonIfPressed();
                const nowUs = GLib.get_monotonic_time();
                pointer.notify_absolute_motion(nowUs, tx, ty);
                pointer.notify_button(nowUs, Clutter.BUTTON_SECONDARY, Clutter.ButtonState.PRESSED);
                this._buttonPressed = true;
                this._releaseId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, CLICK_HOLD_MS, () => {
                    this._releaseId = 0;
                    this._releaseButtonIfPressed();
                    return GLib.SOURCE_REMOVE;
                });
            } catch (error) {
                console.error(`GTS9WIFI touch right-click failed: ${error.message}`);
            }
            return GLib.SOURCE_REMOVE;
        });
    }

    _releaseButtonIfPressed() {
        if (!this._buttonPressed || !this._virtualPointer) {
            this._buttonPressed = false;
            return;
        }
        this._buttonPressed = false;
        try {
            this._virtualPointer.notify_button(
                GLib.get_monotonic_time(),
                Clutter.BUTTON_SECONDARY,
                Clutter.ButtonState.RELEASED);
        } catch (error) {
            console.error(`GTS9WIFI touch right-click release failed: ${error.message}`);
        }
    }

    _cancelLongPress() {
        if (this._longPressId) {
            GLib.source_remove(this._longPressId);
            this._longPressId = 0;
        }
    }

    _cancelTimers() {
        this._cancelLongPress();
        if (this._clickDelayId) {
            GLib.source_remove(this._clickDelayId);
            this._clickDelayId = 0;
        }
        if (this._releaseId) {
            GLib.source_remove(this._releaseId);
            this._releaseId = 0;
        }
    }
}
