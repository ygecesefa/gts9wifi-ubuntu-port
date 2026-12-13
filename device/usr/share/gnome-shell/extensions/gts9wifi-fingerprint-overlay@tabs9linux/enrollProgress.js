// SPDX-License-Identifier: MIT
// Pure state machine and geometry for the optical fingerprint enrollment
// progress ring. GNOME Control Center 46's GTK4 port drops the cairo progress
// arc in fingerprint_icon_new(), so the on-screen optical target renders a
// One UI-style animated progress ring from fprintd's EnrollStatus signals.

export const DEFAULT_ENROLL_STAGES = 17;

export function ringGeometry(target) {
    if (!target || ![target.x, target.y, target.width, target.height].every(Number.isFinite) ||
        target.width <= 0 || target.height <= 0)
        return null;
    const diameter = Math.min(target.width, target.height);
    const pad = Math.max(14, Math.round(diameter * 0.24));
    const strokeWidth = Math.max(5, Math.round(diameter * 0.065));
    const width = target.width + pad * 2;
    const height = target.height + pad * 2;
    // Keep the ring strictly outside target's radius so it never encroaches on
    // the white optical sensor illumination circle during HBM capture.
    const radius = Math.min(width, height) / 2 - strokeWidth / 2 - 2;
    return {
        x: Math.round(target.x - pad),
        y: Math.round(target.y - pad),
        width,
        height,
        strokeWidth,
        radius,
    };
}

export class EnrollProgress {
    constructor(stagesTotal = DEFAULT_ENROLL_STAGES) {
        this._stagesTotal = this._validStages(stagesTotal);
        this.reset();
    }

    _validStages(value) {
        return Number.isInteger(value) && value >= 1 && value <= 100
            ? value : DEFAULT_ENROLL_STAGES;
    }

    reset() {
        this.active = false;
        this.stagesPassed = 0;
        this.targetProgress = 0;
        this.displayProgress = 0;
        this.status = 'idle';
        this.pulse = 0;
        this.holdUntil = 0;
        this.lastResult = '';
    }

    get stagesTotal() {
        return this._stagesTotal;
    }

    setStagesTotal(total) {
        const next = this._validStages(total);
        if (next === this._stagesTotal)
            return false;
        this._stagesTotal = next;
        if (this.active && this.status !== 'completed') {
            this.stagesPassed = Math.min(this.stagesPassed, next);
            this.targetProgress = this.stagesPassed >= next
                ? 0.98
                : Math.min(0.98, this.stagesPassed / next);
        }
        return true;
    }

    onSignal(result, done, nowUs) {
        const name = String(result ?? '');
        const isDone = Boolean(done);
        if (this.status === 'completed' || this.status === 'failed')
            this.reset();

        this.active = true;
        this.lastResult = name;

        if (name === 'enroll-completed') {
            this.stagesPassed = this._stagesTotal;
            this.targetProgress = 1.0;
            this.status = 'completed';
            this.pulse = 1.0;
            this.holdUntil = nowUs + 900_000;
            return;
        }

        if (name === 'enroll-stage-passed') {
            this.stagesPassed = Math.min(this._stagesTotal, this.stagesPassed + 1);
            this.targetProgress = Math.min(0.98, this.stagesPassed / this._stagesTotal);
            this.status = 'progress';
            this.pulse = 1.0;
            this.holdUntil = 0;
            return;
        }

        if (!isDone) {
            this.status = 'retry';
            this.pulse = 1.0;
            this.holdUntil = 0;
            return;
        }

        this.status = 'failed';
        this.pulse = 1.0;
        this.holdUntil = nowUs + 900_000;
    }

    step(dtMs, nowUs) {
        if (!this.active)
            return {changed: false, needsFrame: false};

        if (this.holdUntil > 0 && nowUs >= this.holdUntil) {
            this.reset();
            return {changed: true, needsFrame: false};
        }

        const clampedDt = Math.max(0, Math.min(100, Number.isFinite(dtMs) ? dtMs : 16));
        let changed = false;

        const diff = this.targetProgress - this.displayProgress;
        if (Math.abs(diff) <= 0.002) {
            if (this.displayProgress !== this.targetProgress) {
                this.displayProgress = this.targetProgress;
                changed = true;
            }
        } else {
            const alpha = 1 - Math.exp(-clampedDt / 75);
            this.displayProgress += diff * alpha;
            changed = true;
        }

        if (this.pulse > 0) {
            this.pulse = Math.max(0, this.pulse - clampedDt / 320);
            changed = true;
        }

        const needsFrame = this.displayProgress !== this.targetProgress || this.pulse > 0;
        return {changed, needsFrame};
    }

    isHolding(nowUs) {
        return this.active && this.holdUntil > 0 && nowUs < this.holdUntil;
    }

    badgeText() {
        if (!this.active)
            return '';
        const pct = Math.round(this.targetProgress * 100);
        if (this.status === 'completed')
            return '100% ✓';
        if (this.status === 'retry')
            return `${pct}% · ↻`;
        if (this.status === 'progress')
            return `${pct}% · ${this.stagesPassed}/${this._stagesTotal}`;
        return '';
    }

    ringColors() {
        switch (this.status) {
        case 'completed':
            return {
                backdrop: [0, 0, 0, 0.42],
                track: [1, 1, 1, 0.25],
                arc: [0.133, 0.773, 0.369, 0.98],
                glow: [0.290, 0.871, 0.502, 0.45],
            };
        case 'retry':
            return {
                backdrop: [0, 0, 0, 0.42],
                track: [1, 1, 1, 0.22],
                arc: [0.961, 0.620, 0.043, 0.96],
                glow: [0.984, 0.749, 0.141, 0.48],
            };
        case 'failed':
            return {
                backdrop: [0, 0, 0, 0.42],
                track: [1, 1, 1, 0.22],
                arc: [0.937, 0.267, 0.267, 0.95],
                glow: [0.973, 0.443, 0.443, 0.45],
            };
        default:
            return {
                backdrop: [0, 0, 0, 0.42],
                track: [1, 1, 1, 0.24],
                arc: [0.220, 0.741, 0.973, 0.97],
                glow: [0.490, 0.827, 0.988, 0.45],
            };
        }
    }
}
