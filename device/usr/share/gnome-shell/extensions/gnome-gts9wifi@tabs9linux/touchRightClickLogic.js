// SPDX-License-Identifier: MIT
// Pure state machine for touchscreen right-click gestures (two-finger tap
// and/or one-finger long press). Kept free of GI/Shell imports so it can be
// unit-tested directly under GJS or Node.

export const MODES = ['off', 'two-finger-tap', 'long-press', 'both'];
export const DEFAULT_MODE = 'two-finger-tap';
export const DEFAULT_LONG_PRESS_MS = 550;

const TWO_FINGER_MOVE_SLOP_PX = 24;
const LONG_PRESS_MOVE_SLOP_PX = 18;
const ARMED_CANCEL_SLOP_PX = 40;
const TWO_FINGER_PAIR_WINDOW_MS = 300;
const TWO_FINGER_MAX_DURATION_MS = 380;
const TWO_FINGER_SECOND_TAP_MAX_MS = 260;
const SIMULTANEOUS_DELTA_MS = 45;

export function normalizeMode(mode) {
    return MODES.includes(mode) ? mode : DEFAULT_MODE;
}

export function normalizeDelayMs(ms) {
    const n = Number(ms);
    if (!Number.isFinite(n))
        return DEFAULT_LONG_PRESS_MS;
    return Math.max(300, Math.min(1200, Math.round(n)));
}

export class TouchRightClickRecognizer {
    constructor(mode = DEFAULT_MODE, longPressDelayMs = DEFAULT_LONG_PRESS_MS) {
        this._mode = normalizeMode(mode);
        this._longPressDelayMs = normalizeDelayMs(longPressDelayMs);
        this._touches = new Map();
        this.reset();
    }

    get mode() {
        return this._mode;
    }

    get longPressDelayMs() {
        return this._longPressDelayMs;
    }

    setConfig(mode, longPressDelayMs) {
        this._mode = normalizeMode(mode);
        this._longPressDelayMs = normalizeDelayMs(longPressDelayMs);
        this.reset();
    }

    reset() {
        this._touches.clear();
        this._maxFingers = 0;
        this._moved = false;
        this._firstTouch = null;
        this._secondTouch = null;
        this._longPressArmed = false;
        this._armedSlot = null;
    }

    _twoFingerEnabled() {
        return this._mode === 'two-finger-tap' || this._mode === 'both';
    }

    _longPressEnabled() {
        return this._mode === 'long-press' || this._mode === 'both';
    }

    onTouchBegin(slot, x, y, nowMs) {
        if (this._mode === 'off')
            return {action: 'none'};

        const touch = {slot, startX: x, startY: y, x, y, downMs: nowMs};
        this._touches.set(slot, touch);
        const count = this._touches.size;

        if (count === 1) {
            this._maxFingers = 1;
            this._moved = false;
            this._firstTouch = touch;
            this._secondTouch = null;
            this._longPressArmed = false;
            this._armedSlot = null;

            if (this._longPressEnabled()) {
                return {
                    action: 'schedule-long-press',
                    delayMs: this._longPressDelayMs,
                    slot,
                    x,
                    y,
                };
            }
            return {action: 'none'};
        }

        if (count === 2) {
            this._maxFingers = Math.max(this._maxFingers, 2);
            if (this._longPressArmed) {
                this._moved = true;
                this._longPressArmed = false;
                this._armedSlot = null;
                return {action: 'cancel-long-press'};
            }
            if (this._maxFingers === 2 && !this._moved && this._firstTouch) {
                const pairDelta = nowMs - this._firstTouch.downMs;
                if (pairDelta <= TWO_FINGER_PAIR_WINDOW_MS)
                    this._secondTouch = touch;
                else
                    this._moved = true;
            }
            return {action: 'cancel-long-press'};
        }

        // Three or more fingers: reserved for GNOME multi-finger gestures.
        this._maxFingers = Math.max(this._maxFingers, count);
        this._moved = true;
        this._longPressArmed = false;
        this._armedSlot = null;
        return {action: 'cancel-long-press'};
    }

    onTouchUpdate(slot, x, y) {
        const touch = this._touches.get(slot);
        if (!touch)
            return {action: 'none'};

        touch.x = x;
        touch.y = y;
        const dist = Math.hypot(x - touch.startX, y - touch.startY);

        if (this._longPressArmed && slot === this._armedSlot) {
            if (dist > ARMED_CANCEL_SLOP_PX) {
                this._longPressArmed = false;
                this._armedSlot = null;
                this._moved = true;
            }
            return {action: 'none'};
        }

        if (this._maxFingers === 1 && dist > LONG_PRESS_MOVE_SLOP_PX) {
            this._moved = true;
            return {action: 'cancel-long-press'};
        }

        if (this._maxFingers === 2 && dist > TWO_FINGER_MOVE_SLOP_PX)
            this._moved = true;

        return {action: 'none'};
    }

    onLongPressTimeout(slot) {
        if (!this._longPressEnabled() || this._moved || this._longPressArmed)
            return {action: 'none'};
        if (this._maxFingers !== 1 || this._touches.size !== 1)
            return {action: 'none'};
        const touch = this._touches.get(slot);
        if (!touch)
            return {action: 'none'};
        if (Math.hypot(touch.x - touch.startX, touch.y - touch.startY) > LONG_PRESS_MOVE_SLOP_PX) {
            this._moved = true;
            return {action: 'none'};
        }
        this._longPressArmed = true;
        this._armedSlot = slot;
        return {
            action: 'long-press-armed',
            slot,
            x: touch.startX,
            y: touch.startY,
        };
    }

    onTouchEnd(slot, x, y, nowMs) {
        const touch = this._touches.get(slot);
        if (!touch)
            return {action: 'none'};

        touch.x = x;
        touch.y = y;
        const dist = Math.hypot(x - touch.startX, y - touch.startY);
        this._touches.delete(slot);

        if (this._maxFingers === 2 && dist > TWO_FINGER_MOVE_SLOP_PX)
            this._moved = true;

        if (this._touches.size > 0)
            return {action: 'none'};

        if (this._longPressArmed && slot === this._armedSlot && dist <= ARMED_CANCEL_SLOP_PX) {
            const tx = touch.startX;
            const ty = touch.startY;
            this.reset();
            return {action: 'right-click', reason: 'long-press', x: tx, y: ty};
        }

        if (this._twoFingerEnabled() && this._maxFingers === 2 && !this._moved &&
            this._firstTouch && this._secondTouch) {
            const totalMs = nowMs - this._firstTouch.downMs;
            const secondMs = nowMs - this._secondTouch.downMs;
            const pairDelta = this._secondTouch.downMs - this._firstTouch.downMs;
            const validSimultaneous = pairDelta <= SIMULTANEOUS_DELTA_MS &&
                totalMs <= TWO_FINGER_MAX_DURATION_MS;
            const validHoldAndTap = pairDelta > SIMULTANEOUS_DELTA_MS &&
                pairDelta <= TWO_FINGER_PAIR_WINDOW_MS &&
                secondMs <= TWO_FINGER_SECOND_TAP_MAX_MS;

            if (validSimultaneous || validHoldAndTap) {
                const tx = validSimultaneous
                    ? (this._firstTouch.startX + this._secondTouch.startX) / 2
                    : this._firstTouch.startX;
                const ty = validSimultaneous
                    ? (this._firstTouch.startY + this._secondTouch.startY) / 2
                    : this._firstTouch.startY;
                this.reset();
                return {action: 'right-click', reason: 'two-finger-tap', x: tx, y: ty};
            }
        }

        this.reset();
        return {action: 'cancel-long-press'};
    }

    onTouchCancel(slot) {
        this._touches.delete(slot);
        this._moved = true;
        this._longPressArmed = false;
        this._armedSlot = null;
        if (this._touches.size === 0)
            this.reset();
        return {action: 'cancel-long-press'};
    }
}
