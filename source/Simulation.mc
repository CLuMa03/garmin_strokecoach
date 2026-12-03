import Toybox.Lang;
import Toybox.Math;
import Toybox.Timer;

//! Synthetic rowing signal shared by the debug simulator and the unit tests.
//! Boat surge acceleration over one cycle (phase 0 = catch), in m/s^2:
//!   sharp catch dip, broad drive hump, small finish dip,
//!   positive early recovery, negative late recovery (asymmetric on purpose).
module SimWave {
    const E = 2.718281828;

    function raw(ph) {
        var v = 0.0;
        var d = ph - 0.02;
        if (d > 0.5) {
            d -= 1.0;
        } else if (d < -0.5) {
            d += 1.0;
        }
        var q = d / 0.035;
        v += -7.0 * Math.pow(E, -q * q).toFloat();
        if (ph >= 0.04 && ph < 0.38) {
            v += 4.5 * Math.sin(Math.PI * (ph - 0.04) / 0.34).toFloat();
        }
        var f = (ph - 0.40) / 0.025;
        v += -2.0 * Math.pow(E, -f * f).toFloat();
        if (ph >= 0.42 && ph < 0.75) {
            v += 1.5 * Math.sin(Math.PI * (ph - 0.42) / 0.33).toFloat();
        }
        if (ph >= 0.75 && ph < 1.0) {
            v += -1.2 * Math.sin(Math.PI * (ph - 0.75) / 0.25).toFloat();
        }
        return v;
    }

    //! Fills lut[0..n-1] with the zero-mean waveform.
    function buildLut(lut, n) {
        var mean = 0.0;
        for (var i = 0; i < n; i++) {
            var v = raw(i.toFloat() / n);
            lut[i] = v;
            mean += v;
        }
        mean = mean / n;
        for (var i = 0; i < n; i++) {
            lut[i] = lut[i] - mean;
        }
    }

    function lutAt(lut, n, ph) {
        var pos = ph * n;
        var i0 = pos.toNumber();
        var fr = pos - i0;
        i0 = i0 % n;
        if (i0 < 0) {
            i0 += n;
        }
        var i1 = (i0 + 1) % n;
        return lut[i0] + (lut[i1] - lut[i0]) * fr;
    }

    //! Row-major 3x3 rotation R = Rz(yaw) * Ry(pitch) * Rx(roll) into r[0..8].
    //! sensor = R * boat.
    function rotation(r, yawDeg, pitchDeg, rollDeg) {
        var a = yawDeg * Tune.DEG2RAD;
        var b = pitchDeg * Tune.DEG2RAD;
        var c = rollDeg * Tune.DEG2RAD;
        var ca = Math.cos(a).toFloat();
        var sa = Math.sin(a).toFloat();
        var cb = Math.cos(b).toFloat();
        var sb = Math.sin(b).toFloat();
        var cc = Math.cos(c).toFloat();
        var sc = Math.sin(c).toFloat();
        r[0] = ca * cb;
        r[1] = ca * sb * sc - sa * cc;
        r[2] = ca * sb * cc + sa * sc;
        r[3] = sa * cb;
        r[4] = sa * sb * sc + ca * cc;
        r[5] = sa * sb * cc - ca * sc;
        r[6] = -sb;
        r[7] = cb * sc;
        r[8] = cb * cc;
    }

    //! Uniform noise in [-amp, amp] from the system PRNG.
    function noise(amp) {
        return ((Math.rand() % 2001) - 1000) * 0.001 * amp;
    }
}

//! Debug builds expose the simulator; release builds compile the stubs.
module SimFactory {
    (:debug)
    function isAvailable() {
        return true;
    }

    (:release)
    function isAvailable() {
        return false;
    }

    (:debug)
    function create(engine, fs) {
        return new StrokeSimulator(engine, fs);
    }

    (:release)
    function create(engine, fs) {
        return null;
    }

    // Every access to simulator members goes through these wrappers, so
    // release builds (which strip StrokeSimulator) never reference
    // simulator-only symbols. The release versions are no-ops.
    (:debug)
    function start(sim) {
        sim.start();
    }

    (:release)
    function start(sim) {
    }

    (:debug)
    function stop(sim) {
        sim.stop();
    }

    (:release)
    function stop(sim) {
    }

    (:debug)
    function configure(sim, fs) {
        sim.configure(fs);
    }

    (:release)
    function configure(sim, fs) {
    }

    (:debug)
    function getSpm(sim) {
        return sim.spm;
    }

    (:release)
    function getSpm(sim) {
        return 0.0;
    }

    (:debug)
    function setSpm(sim, v) {
        sim.spm = v;
    }

    (:release)
    function setSpm(sim, v) {
    }

    (:debug)
    function speed(sim) {
        return sim.speedNow();
    }

    (:release)
    function speed(sim) {
        return 0.0;
    }

    (:debug)
    function heartRate(sim, nowMs) {
        return sim.heartRate(nowMs);
    }

    (:release)
    function heartRate(sim, nowMs) {
        return null;
    }
}

//! Synthetic accelerometer: feeds the engine exactly like the real sensor
//! (one batch of fs samples per second, milli-g, arbitrary mount rotation),
//! so calibration, detection, tilt and recording can be tested in the
//! simulator without a boat. While calibration step 1 runs it outputs a
//! level, still boat; otherwise it rows with the configured SPM, noise and
//! a roll/pitch offset (the app should show ~+1.5 deg roll, ~-0.6 deg pitch).
(:debug)
class StrokeSimulator {
    var spm = Tune.SIM_SPM_DEFAULT;
    var noiseAmp = Tune.SIM_NOISE_MS2;
    var running = false;
    private var _engine;
    private var _fs = 25;
    private var _n = 25;
    private var _timer = null;
    private var _xs = null;
    private var _ys = null;
    private var _zs = null;
    private var _lut;
    private var _r;
    private var _phase = 0.0;
    private var _curSpm = Tune.SIM_SPM_DEFAULT;
    private var _curAmp = 1.0;

    function initialize(engine, fs) {
        _engine = engine;
        _lut = new [Tune.SIM_LUT_SIZE];
        SimWave.buildLut(_lut, Tune.SIM_LUT_SIZE);
        _r = new [9];
        SimWave.rotation(_r, Tune.SIM_MOUNT_YAW_DEG, Tune.SIM_MOUNT_PITCH_DEG, Tune.SIM_MOUNT_ROLL_DEG);
        Math.srand(12345);
        configure(fs);
    }

    function configure(fs) {
        _fs = fs;
        var n = fs * Tune.SENSOR_PERIOD_S;
        if (_xs == null || _n != n) {
            _n = n;
            _xs = new [n];
            _ys = new [n];
            _zs = new [n];
            for (var i = 0; i < n; i++) {
                _xs[i] = 0;
                _ys[i] = 0;
                _zs[i] = 1000;
            }
        }
    }

    //! Simulated boat speed (m/s) for the GPS fields: faster at higher rates.
    function speedNow() {
        var v = 2.6 + (spm - 18.0) * 0.07;
        return MathUtil.clamp(v + SimWave.noise(0.05), 1.5, 6.0);
    }

    //! Simulated heart rate: sweeps through all five zones every
    //! SIM_HR_PERIOD_S so the zone colours can be checked.
    function heartRate(nowMs) {
        var t = (nowMs % (Tune.SIM_HR_PERIOD_S * 1000.0).toNumber()) / 1000.0;
        var w = 0.5 - 0.5 * Math.cos(2.0 * Math.PI * t / Tune.SIM_HR_PERIOD_S).toFloat();
        return (Tune.SIM_HR_MIN + (Tune.SIM_HR_MAX - Tune.SIM_HR_MIN) * w).toNumber();
    }

    function start() {
        if (running) {
            return;
        }
        if (_timer == null) {
            _timer = new Timer.Timer();
        }
        _timer.start(method(:onTimer), 1000 * Tune.SENSOR_PERIOD_S, true);
        running = true;
    }

    function stop() {
        if (_timer != null) {
            _timer.stop();
        }
        running = false;
    }

    function onTimer() as Void {
        try {
            var still = (_engine.cal.phase == Tune.CAL_LEVEL);
            for (var i = 0; i < _n; i++) {
                generate(i, still);
            }
            _engine.onAccelBatch(_xs, _ys, _zs, _n);
        } catch (e) {
            stop();
        }
    }

    private function generate(i, still) {
        var dt = 1.0 / _fs;
        _phase += _curSpm / 60.0 * dt;
        if (_phase >= 1.0) {
            _phase -= 1.0;
            _curSpm = spm + SimWave.noise(0.8);
            _curAmp = 1.0 + SimWave.noise(0.08);
        }
        var surge = 0.0;
        var heave = 0.0;
        var rollD = 0.0;
        var pitchD = 0.0;
        if (!still) {
            var w = 2.0 * Math.PI * _phase;
            surge = SimWave.lutAt(_lut, Tune.SIM_LUT_SIZE, _phase) * _curAmp;
            heave = 0.6 * Math.sin(2.0 * w).toFloat();
            rollD = Tune.SIM_ROLL_OFFSET_DEG + Tune.SIM_ROLL_SWING_DEG * Math.sin(w + 0.7).toFloat();
            pitchD = Tune.SIM_PITCH_OFFSET_DEG + 0.3 * Math.sin(w).toFloat();
        }
        var rr = rollD * Tune.DEG2RAD;
        var pp = pitchD * Tune.DEG2RAD;
        var cp = Math.cos(pp).toFloat();
        // Specific force in the boat frame: g * up + boat acceleration.
        var fx = Tune.G_MS2 * Math.sin(pp).toFloat() + surge + SimWave.noise(noiseAmp);
        var fy = Tune.G_MS2 * cp * Math.sin(rr).toFloat() + SimWave.noise(noiseAmp);
        var fz = Tune.G_MS2 * cp * Math.cos(rr).toFloat() + heave + SimWave.noise(noiseAmp);
        var k = 1000.0 / Tune.G_MS2;
        _xs[i] = ((_r[0] * fx + _r[1] * fy + _r[2] * fz) * k).toNumber();
        _ys[i] = ((_r[3] * fx + _r[4] * fy + _r[5] * fz) * k).toNumber();
        _zs[i] = ((_r[6] * fx + _r[7] * fy + _r[8] * fz) * k).toNumber();
    }
}
