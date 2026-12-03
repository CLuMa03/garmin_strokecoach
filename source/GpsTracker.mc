import Toybox.Lang;
import Toybox.Position;
import Toybox.System;

//! GPS speed, 500 m split and distance, gated on fix quality.
//!
//! Distance integrates GPS (Doppler) speed over time instead of differencing
//! lat/lon: on water the Doppler speed is the cleaner signal, and it avoids
//! Double maths (Location.toRadians() returns Doubles, which are heap
//! objects). The FIT file still gets Garmin's own distance from the session.
class GpsTracker {
    var speed = 0.0;        // smoothed m/s
    var hasFix = false;     // usable fix within GPS_LOST_MS
    var quality = 0;        // last Position.QUALITY_* value
    var distance = 0.0;     // m, accumulated while recording
    var enabled = false;
    private var _lastFixMs = 0;
    private var _lastRaw = 0.0;
    private var _accumulate = false;
    private var _fusion;

    function initialize(fusion) {
        _fusion = fusion;
    }

    function enable() {
        if (enabled) {
            return;
        }
        if (!(Toybox has :Position)) {
            return;
        }
        try {
            Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPosition));
            enabled = true;
        } catch (e) {
            enabled = false;
        }
    }

    function disable() {
        if (!enabled) {
            return;
        }
        try {
            Position.enableLocationEvents(Position.LOCATION_DISABLE, method(:onPosition));
        } catch (e) {
            // ignore: we are turning it off
        }
        enabled = false;
        hasFix = false;
    }

    function setAccumulate(on) {
        _accumulate = on;
    }

    function resetDistance() {
        distance = 0.0;
    }

    function onPosition(info as Position.Info) as Void {
        try {
            if (info == null) {
                return;
            }
            var q = info.accuracy;
            quality = (q == null) ? 0 : q;
            if (q == null || q < Position.QUALITY_USABLE) {
                return; // hasFix will expire in tick()
            }
            var sp = info.speed;
            if (sp == null) {
                return;
            }
            acceptSpeed(sp.toFloat(), System.getTimer());
        } catch (e) {
            hasFix = false;
        }
    }

    //! Debug simulator: behave as if a good fix with this speed arrived.
    function injectSim(v, nowMs) {
        quality = Position.QUALITY_GOOD;
        acceptSpeed(v, nowMs);
    }

    private function acceptSpeed(v, now) {
        if (!MathUtil.isFinite(v) || v < 0.0 || v > Tune.GPS_MAX_SPEED) {
            return;
        }
        if (hasFix) {
            var dt = (now - _lastFixMs) / 1000.0;
            if (_accumulate && dt > 0.0 && dt <= Tune.GPS_MAX_DT_S) {
                distance += 0.5 * (v + _lastRaw) * dt; // trapezoid
            }
            speed += Tune.GPS_SPEED_ALPHA * (v - speed);
        } else {
            speed = v;
        }
        _lastRaw = v;
        _lastFixMs = now;
        hasFix = true;
        if (_fusion != null) {
            _fusion.onGps(v);
        }
    }

    //! Periodic check from the app timer: expire a stale fix.
    function tick(nowMs) {
        if (hasFix && (nowMs - _lastFixMs) > Tune.GPS_LOST_MS) {
            hasFix = false;
            if (_fusion != null) {
                _fusion.reset();
            }
        }
    }

    //! Seconds per 500 m, or -1 if unknown.
    function splitSeconds() {
        if (!hasFix || speed < Tune.GPS_MIN_SPEED) {
            return -1.0;
        }
        return 500.0 / speed;
    }

    function qualityText() {
        if (!enabled) {
            return "off";
        }
        if (quality >= Position.QUALITY_GOOD) {
            return "good";
        }
        if (quality >= Position.QUALITY_USABLE) {
            return "ok";
        }
        if (quality >= Position.QUALITY_POOR) {
            return "poor";
        }
        return "none";
    }
}
