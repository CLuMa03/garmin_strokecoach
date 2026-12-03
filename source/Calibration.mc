import Toybox.Lang;
import Toybox.Math;
import Toybox.Application;

//! Two-step mounting calibration, persisted in Application.Storage.
//!
//! Step 1 "hold boat level": mean of ~3 s of samples = gravity in the sensor
//!   frame -> Z (up) axis and the tilt zero. Rejected if the boat moves.
//! Step 2 "row ~10 strokes": samples are projected on the plane normal to Z
//!   (basis E1, E2) and lightly low-passed. Running raw moments up to third
//!   order are accumulated, so no sample buffer is needed:
//!     * PCA of the 2x2 covariance -> surge axis (major eigenvector)
//!     * sign from the third central moment along that axis: the catch is a
//!       short, deep deceleration, so with "forward = +" the surge signal has
//!       NEGATIVE skewness. If it comes out positive the axis is flipped.
//! The user can still override the sign with the "Invert surge" setting.
class Calibration {
    var phase = Tune.CAL_IDLE;
    var message = "";
    var valid = false;

    // Committed calibration (sensor-frame unit vectors).
    var zx = 0.0;
    var zy = 0.0;
    var zz = 1.0;
    var xx = 1.0;
    var xy = 0.0;
    var xz = 0.0;
    var posSeed = Tune.AMP_POS_DEFAULT; // drive amplitude seed for the detector
    var quality = 0.0;                  // PCA eigenvalue ratio
    var skew = 0.0;                     // skewness along +X (negative when correct)
    var rms = 0.0;                      // surge RMS during the rowing step

    // Pending result (only committed on user confirmation).
    var pQuality = 0.0;
    var pSkew = 0.0;
    var pRms = 0.0;
    var pLowConfidence = false;
    var pzx = 0.0;
    var pzy = 0.0;
    var pzz = 1.0;
    var pxx = 1.0;
    var pxy = 0.0;
    var pxz = 0.0;

    // Horizontal-plane basis for step 2.
    private var _e1x = 1.0;
    private var _e1y = 0.0;
    private var _e1z = 0.0;
    private var _e2x = 0.0;
    private var _e2y = 1.0;
    private var _e2z = 0.0;

    // Accumulators.
    private var _fs = 25.0;
    private var _n = 0;
    private var _target = 75;
    private var _rowMin = 300;
    private var _rowMax = 750;
    private var _skip = 12;
    private var _seen = 0;
    private var _sx = 0.0;
    private var _sy = 0.0;
    private var _sz = 0.0;
    private var _s2 = 0.0;
    // Step 1 block averaging (sensor noise must not count as movement).
    private var _blkN = 5;          // samples per block
    private var _blk = 0;
    private var _bx = 0.0;
    private var _by = 0.0;
    private var _bz = 0.0;
    private var _nb = 0;            // blocks in the current window
    private var _targetBlocks = 15;
    private var _levelSeen = 0;     // all samples since step 1 started
    private var _levelSkip = 25;
    private var _levelMax = 375;
    var lastStillSd = 0.0;          // movement measured in the last window
    private var _bestSd = 1000.0;    private var _s1 = 0.0;
    private var _s2b = 0.0;
    private var _s11 = 0.0;
    private var _s12 = 0.0;
    private var _s22 = 0.0;
    private var _s111 = 0.0;
    private var _s112 = 0.0;
    private var _s122 = 0.0;
    private var _s222 = 0.0;
    private var _lp1;
    private var _lp2;

    function initialize(fs) {
        _lp1 = new Biquad();
        _lp2 = new Biquad();
        configure(fs);
    }

    function configure(fs) {
        _fs = fs.toFloat();
        _target = (_fs * Tune.CAL_LEVEL_S).toNumber();
        _blkN = (_fs * Tune.CAL_BLOCK_S).toNumber();
        if (_blkN < 1) {
            _blkN = 1;
        }
        _targetBlocks = (Tune.CAL_LEVEL_S / Tune.CAL_BLOCK_S + 0.5).toNumber();
        _levelSkip = (_fs * Tune.CAL_LEVEL_SETTLE_S).toNumber();
        _levelMax = (_fs * Tune.CAL_LEVEL_TIMEOUT_S).toNumber();        _rowMin = (_fs * Tune.CAL_ROW_MIN_S).toNumber();
        _rowMax = (_fs * Tune.CAL_ROW_MAX_S).toNumber();
        _skip = (_fs * Tune.CAL_SETTLE_S).toNumber();
        _lp1.setLowPass(_fs, Tune.CAL_PRE_LP_HZ, Tune.BIQUAD_Q);
        _lp2.setLowPass(_fs, Tune.CAL_PRE_LP_HZ, Tune.BIQUAD_Q);
    }

    function isCollecting() {
        return phase == Tune.CAL_LEVEL || phase == Tune.CAL_ROW;
    }

    function progress() {
        if (phase == Tune.CAL_LEVEL) {
            return MathUtil.clamp(MathUtil.safeDiv(_nb, _targetBlocks, 0.0), 0.0, 1.0);        }
        if (phase == Tune.CAL_ROW) {
            return MathUtil.clamp(MathUtil.safeDiv(_nb, _targetBlocks, 0.0), 0.0, 1.0);         }
        return 0.0;
    }

    function rowSeconds() {
        return MathUtil.safeDiv(_n, _fs, 0.0);
    }

    function canFinishRow() {
        return phase == Tune.CAL_ROW && _n >= _rowMin;
    }

    // ------------------------------------------------------------- step 1
        //! Step 1 waits CAL_LEVEL_SETTLE_S (the START press shakes the watch),
    //! then needs CAL_LEVEL_S of stillness. A window with movement is simply
    //! restarted; it only fails after CAL_LEVEL_TIMEOUT_S without a still one.
    function beginLevel() {
        _levelSeen = 0;
        _bestSd = 1000.0;
        lastStillSd = 0.0;
        resetLevelWindow();
        message = "Hold still";
        phase = Tune.CAL_LEVEL;
    }

    private function resetLevelWindow() {
        _n = 0;
        _nb = 0;
        _blk = 0;
        _bx = 0.0;
        _by = 0.0;
        _bz = 0.0;
        _sx = 0.0;
        _sy = 0.0;
        _sz = 0.0;
        _s2 = 0.0;
    }

    // ------------------------------------------------------------- step 2
    function beginRow() {
        if (phase != Tune.CAL_LEVEL_OK) {
            return;
        }
        // Reference axis least aligned with Z -> numerically safe basis.
        var ax = MathUtil.absF(pzx);
        var ay = MathUtil.absF(pzy);
        var az = MathUtil.absF(pzz);
        var rx = 0.0;
        var ry = 0.0;
        var rz = 0.0;
        if (ax <= ay && ax <= az) {
            rx = 1.0;
        } else if (ay <= ax && ay <= az) {
            ry = 1.0;
        } else {
            rz = 1.0;
        }
        var d = rx * pzx + ry * pzy + rz * pzz;
        var ex = rx - d * pzx;
        var ey = ry - d * pzy;
        var ez = rz - d * pzz;
        var en = MathUtil.sqrtF(ex * ex + ey * ey + ez * ez);
        if (en < 0.001) {
            fail("Basis error");
            return;
        }
        _e1x = ex / en;
        _e1y = ey / en;
        _e1z = ez / en;
        // E2 = Z x E1
        _e2x = pzy * _e1z - pzz * _e1y;
        _e2y = pzz * _e1x - pzx * _e1z;
        _e2z = pzx * _e1y - pzy * _e1x;

        _n = 0;
        _seen = 0;
        _s1 = 0.0;
        _s2b = 0.0;
        _s11 = 0.0;
        _s12 = 0.0;
        _s22 = 0.0;
        _s111 = 0.0;
        _s112 = 0.0;
        _s122 = 0.0;
        _s222 = 0.0;
        _lp1.reset();
        _lp2.reset();
        message = "Row steadily";
        phase = Tune.CAL_ROW;
    }

    //! Called for every accelerometer sample (m/s^2) while collecting.
    function addSample(ax, ay, az) {
        if (phase == Tune.CAL_LEVEL) {
            addLevelSample(ax, ay, az);
        } else if (phase == Tune.CAL_ROW) {
            var dz = ax * pzx + ay * pzy + az * pzz;
            var hx = ax - dz * pzx;
            var hy = ay - dz * pzy;
            var hz = az - dz * pzz;
            var h1 = _lp1.process(hx * _e1x + hy * _e1y + hz * _e1z);
            var h2 = _lp2.process(hx * _e2x + hy * _e2y + hz * _e2z);
            _seen++;
            if (_seen <= _skip) {
                return; // let the pre-filter settle
            }
            _s1 += h1;
            _s2b += h2;
            _s11 += h1 * h1;
            _s12 += h1 * h2;
            _s22 += h2 * h2;
            _s111 += h1 * h1 * h1;
            _s112 += h1 * h1 * h2;
            _s122 += h1 * h2 * h2;
            _s222 += h2 * h2 * h2;
            _n++;
            if (_n >= _rowMax) {
                finishRow();
            }
        }
    }

        //! Stillness is judged on 0.2 s block means: white sensor noise averages
    //! out, while real motion (handling, a rocking boat) does not.
    private function addLevelSample(ax, ay, az) {
        _levelSeen++;
        if (_levelSeen <= _levelSkip) {
            return; // ignore the jolt of pressing START
        }
        var m2 = ax * ax + ay * ay + az * az;
        if (m2 < Tune.CAL_MIN_VALID_MS2 * Tune.CAL_MIN_VALID_MS2) {
            return; // all-zero / start-up samples from the sensor
        }
        _bx += ax;
        _by += ay;
        _bz += az;
        _blk++;
        _n++;
        if (_blk >= _blkN) {
            var k = _blk.toFloat();
            var mx = _bx / k;
            var my = _by / k;
            var mz = _bz / k;
            _sx += mx;
            _sy += my;
            _sz += mz;
            _s2 += mx * mx + my * my + mz * mz;
            _nb++;
            _blk = 0;
            _bx = 0.0;
            _by = 0.0;
            _bz = 0.0;
            if (_nb >= _targetBlocks) {
                evaluateLevel();
                return;
            }
        }
        if (phase == Tune.CAL_LEVEL && _levelSeen > _levelMax) {
            fail("Moving (" + _bestSd.format("%.2f") + " m/s2)");
        }
    }

    private function evaluateLevel() {
        var n = _nb.toFloat();
        var mx = _sx / n;
        var my = _sy / n;
        var mz = _sz / n;
        var mag = MathUtil.sqrtF(mx * mx + my * my + mz * mz);
        // Total variance of the block means = E|b|^2 - |E b|^2 (catches
        // rotation as well as shaking).
        var sd = MathUtil.sqrtF(_s2 / n - mag * mag);
        lastStillSd = sd;
        if (sd < _bestSd) {
            _bestSd = sd;
        }
        if (sd > Tune.CAL_STILL_STD) {
            if (_levelSeen > _levelMax) {
                fail("Moving (" + _bestSd.format("%.2f") + " m/s2)");
            } else {
                message = "Movement " + sd.format("%.2f") + ", retrying";
                resetLevelWindow();
            }
            return;
        }
        if (mag < Tune.G_MS2 - Tune.CAL_G_TOL || mag > Tune.G_MS2 + Tune.CAL_G_TOL) {
            fail("Gravity " + mag.format("%.1f") + " m/s2?");
            return;
        }
        pzx = mx / mag;
        pzy = my / mag;
        pzz = mz / mag;
        message = "Level OK";
        phase = Tune.CAL_LEVEL_OK;
    }
    
    //! Ends step 2 (automatically at CAL_ROW_MAX_S or on user request).
    function finishRow() {
        if (phase != Tune.CAL_ROW) {
            return;
        }
        if (_n < 10) {
            fail("Too few samples");
            return;
        }
        var n = _n.toFloat();
        var m1 = _s1 / n;
        var m2 = _s2b / n;
        var e11 = _s11 / n;
        var e12 = _s12 / n;
        var e22 = _s22 / n;
        var c11 = e11 - m1 * m1;
        var c12 = e12 - m1 * m2;
        var c22 = e22 - m2 * m2;

        // Principal axis of the 2x2 covariance.
        var theta = 0.5 * Math.atan2(2.0 * c12, c11 - c22).toFloat();
        var tr = 0.5 * (c11 + c22);
        var dd = MathUtil.sqrtF(0.25 * (c11 - c22) * (c11 - c22) + c12 * c12);
        var l1 = tr + dd;
        var l2 = tr - dd;
        if (l2 < 0.000001) {
            l2 = 0.000001;
        }
        var r = MathUtil.sqrtF(l1);
        var ratio = l1 / l2;
        if (r < Tune.CAL_MIN_RMS) {
            fail("No rowing detected");
            return;
        }
        if (ratio < Tune.CAL_MIN_PCA_RATIO) {
            fail("Axis unclear: row straight");
            return;
        }

        // Skewness along u = c*h1 + s*h2 from raw moments.
        var c = Math.cos(theta).toFloat();
        var s = Math.sin(theta).toFloat();
        var mu = c * m1 + s * m2;
        var eu2 = c * c * e11 + 2.0 * c * s * e12 + s * s * e22;
        var eu3 = c * c * c * (_s111 / n) + 3.0 * c * c * s * (_s112 / n)
                + 3.0 * c * s * s * (_s122 / n) + s * s * s * (_s222 / n);
        var m3 = eu3 - 3.0 * mu * eu2 + 2.0 * mu * mu * mu;
        var varU = eu2 - mu * mu;
        var sig = MathUtil.sqrtF(varU);
        var g = MathUtil.safeDiv(m3, sig * sig * sig, 0.0);
        if (g > 0.0) {
            c = -c;
            s = -s;
            g = -g;
        }

        pxx = c * _e1x + s * _e2x;
        pxy = c * _e1y + s * _e2y;
        pxz = c * _e1z + s * _e2z;
        pQuality = ratio;
        pSkew = g;
        pRms = r;
        pLowConfidence = (MathUtil.absF(g) < Tune.CAL_MIN_SKEW);
        message = pLowConfidence ? "Sign uncertain: check" : "Axis found";
        phase = Tune.CAL_RESULT;
    }

    private function fail(msg) {
        message = msg;
        phase = Tune.CAL_FAILED;
    }

    function cancel() {
        phase = Tune.CAL_IDLE;
        message = "";
    }

    //! Accept the pending result: make it active and persist it.
    function commit() {
        if (phase != Tune.CAL_RESULT) {
            return false;
        }
        zx = pzx;
        zy = pzy;
        zz = pzz;
        xx = pxx;
        xy = pxy;
        xz = pxz;
        quality = pQuality;
        skew = pSkew;
        rms = pRms;
        posSeed = MathUtil.clamp(Tune.CAL_AMP_FROM_RMS * pRms, Tune.AMP_FLOOR, 20.0);
        valid = true;
        phase = Tune.CAL_IDLE;
        message = "";
        save();
        return true;
    }

    function save() {
        try {
            Application.Storage.setValue(Tune.STORAGE_CAL_KEY,
                [zx, zy, zz, xx, xy, xz, posSeed, quality, skew, rms]);
        } catch (e) {
            message = "Save failed";
        }
    }

    function load() {
        valid = false;
        var v = null;
        try {
            v = Application.Storage.getValue(Tune.STORAGE_CAL_KEY);
        } catch (e) {
            v = null;
        }
        if (!(v instanceof Lang.Array) || v.size() < 10) {
            return false;
        }
        for (var i = 0; i < 10; i++) {
            var e = v[i];
            if (!(e instanceof Lang.Float || e instanceof Lang.Number || e instanceof Lang.Double)) {
                return false;
            }
            if (!MathUtil.isFinite(e.toFloat())) {
                return false;
            }
        }
        var nzx = v[0].toFloat();
        var nzy = v[1].toFloat();
        var nzz = v[2].toFloat();
        var nxx = v[3].toFloat();
        var nxy = v[4].toFloat();
        var nxz = v[5].toFloat();
        var nz = nzx * nzx + nzy * nzy + nzz * nzz;
        var nx = nxx * nxx + nxy * nxy + nxz * nxz;
        var dot = nzx * nxx + nzy * nxy + nzz * nxz;
        if (nz < 0.95 || nz > 1.05 || nx < 0.95 || nx > 1.05 || MathUtil.absF(dot) > 0.1) {
            return false;
        }
        zx = nzx;
        zy = nzy;
        zz = nzz;
        xx = nxx;
        xy = nxy;
        xz = nxz;
        posSeed = v[6].toFloat();
        quality = v[7].toFloat();
        skew = v[8].toFloat();
        rms = v[9].toFloat();
        valid = true;
        return true;
    }

    function clearStored() {
        try {
            Application.Storage.deleteValue(Tune.STORAGE_CAL_KEY);
        } catch (e) {
            message = "Clear failed";
        }
        valid = false;
        phase = Tune.CAL_IDLE;
    }
}
