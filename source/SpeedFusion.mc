import Toybox.Lang;

//! Optional complementary filter for a within-stroke boat-speed estimate.
//!
//!   v[n] = v[n-1] + a_hp[n] * dt              (high-frequency: accelerometer)
//!   v    = v + K * (v_gps - v)  at each fix   (low-frequency: GPS)
//!
//! a_hp is the surge acceleration high-passed at 0.05 Hz so gravity/pitch
//! bias cannot make the integral drift; GPS supplies the mean speed.
//! Limitation: accelerometer batches arrive ~1 s late relative to GPS fixes,
//! so the absolute level lags slightly; the within-stroke shape is the point.
class SpeedFusion {
    var v = 0.0;
    var valid = false;

    function initialize() {
    }

    function reset() {
        v = 0.0;
        valid = false;
    }

    function onAccel(a, dt) {
        if (!valid) {
            return;
        }
        v += a * dt;
        if (!MathUtil.isFinite(v)) {
            reset();
        }
    }

    function onGps(vGps) {
        if (!valid) {
            v = vGps;
            valid = true;
        } else {
            v += Tune.FUSION_GAIN * (vGps - v);
        }
    }
}
