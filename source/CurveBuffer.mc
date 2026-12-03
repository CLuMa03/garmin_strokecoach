import Toybox.Lang;

//! Per-stroke "Stroke acceleration curve (power proxy)".
//!
//! IMPORTANT: the watch is on the foot stretcher, so this is BOAT surge
//! acceleration, not handle force. Its drive phase correlates with
//! propulsive effort, which is why it is shown as a power *proxy* only.
//!
//! For each stroke (catch to next catch) the 6 Hz low-passed surge signal is
//! detrended by subtracting its mean over the cycle (removes gravity leaking
//! in through pitch: over a full cycle the mean boat acceleration is ~0) and
//! linearly resampled to CURVE_POINTS samples (time-normalised 0..1).
//! All arrays are preallocated; addStroke() allocates nothing.
class CurveBuffer {
    var last;               // latest stroke, CURVE_POINTS Floats (m/s^2)
    var avg;                // mean of the last overlayCount strokes
    var speed;              // optional fused boat-speed curve (m/s)
    var count = 0;          // strokes in the overlay average
    var hasStroke = false;
    var hasSpeed = false;
    var peak = 0.0;         // max acceleration of the last stroke (m/s^2)
    var minAcc = 0.0;       // min acceleration (catch dip) of the last stroke
    var driveFrac = Tune.DRIVE_FRAC_DEFAULT; // drive time / cycle time
    var ratio = 0.0;        // drive time / recovery time
    var powerIndex = 0.0;   // mean positive accel during the drive (m/s^2)
    var scale = Tune.CURVE_MIN_SCALE; // half-height for plotting
    var speedMin = 0.0;
    var speedMax = 0.0;
    private var _hist;
    private var _sum;
    private var _head = 0;
    private var _overlay = Tune.OVERLAY_DEFAULT;
    private var _np = Tune.CURVE_POINTS;
    private var _sinceResum = 0;

    function initialize() {
        _np = Tune.CURVE_POINTS;
        last = newZeroArray(_np);
        avg = newZeroArray(_np);
        speed = newZeroArray(_np);
        _sum = newZeroArray(_np);
        _hist = new [Tune.OVERLAY_MAX];
        for (var i = 0; i < Tune.OVERLAY_MAX; i++) {
            _hist[i] = newZeroArray(_np);
        }
    }

    private function newZeroArray(n) {
        var a = new [n];
        for (var i = 0; i < n; i++) {
            a[i] = 0.0;
        }
        return a;
    }

    function setOverlay(n) {
        var v = MathUtil.clamp(n, 1, Tune.OVERLAY_MAX);
        if (v != _overlay) {
            _overlay = v;
            clearHistory();
        }
    }

    function overlay() {
        return _overlay;
    }

    function clearHistory() {
        count = 0;
        _head = 0;
        _sinceResum = 0;
        for (var k = 0; k < _np; k++) {
            _sum[k] = 0.0;
            avg[k] = 0.0;
        }
    }

    //! Linear resample of ring[startAbs, endAbs) into out[0..np-1].
    //! removeMean subtracts the mean of the raw segment. Returns false if the
    //! segment is too short or no longer fully inside the ring.
    function resample(ring, startAbs, endAbs, out, removeMean) {
        var len = endAbs - startAbs;
        if (len < 4 || !ring.contains(startAbs) || !ring.contains(endAbs - 1)) {
            return false;
        }
        var mean = 0.0;
        if (removeMean) {
            for (var i = startAbs; i < endAbs; i++) {
                mean += ring.get(i);
            }
            mean = mean / len;
        }
        var step = (len - 1).toFloat() / (_np - 1);
        for (var k = 0; k < _np; k++) {
            var pos = k * step;
            var i0 = pos.toNumber();
            var fr = pos - i0;
            var i1 = i0 + 1;
            if (i1 > len - 1) {
                i1 = len - 1;
            }
            var v0 = ring.get(startAbs + i0);
            var v1 = ring.get(startAbs + i1);
            out[k] = v0 + (v1 - v0) * fr - mean;
        }
        return true;
    }

    //! Adds one stroke and updates metrics and the overlay average.
    function addStroke(ring, startAbs, endAbs) {
        if (!resample(ring, startAbs, endAbs, last, true)) {
            return false;
        }
        analyse();
        pushHistory();
        hasStroke = true;
        return true;
    }

    function addSpeedCurve(ring, startAbs, endAbs) {
        hasSpeed = resample(ring, startAbs, endAbs, speed, false);
        if (!hasSpeed) {
            return false;
        }
        var lo = speed[0];
        var hi = speed[0];
        for (var k = 1; k < _np; k++) {
            if (speed[k] < lo) {
                lo = speed[k];
            }
            if (speed[k] > hi) {
                hi = speed[k];
            }
        }
        speedMin = lo;
        speedMax = hi;
        return true;
    }

    //! Peak, min, drive/recovery split and power index from `last`.
    //! Drive end = first negative-going zero crossing after the drive peak
    //! (boat stops accelerating at the finish), linearly interpolated.
    private function analyse() {
        var np = _np;
        var mx = last[0];
        var mn = last[0];
        for (var k = 1; k < np; k++) {
            var v = last[k];
            if (v > mx) {
                mx = v;
            }
            if (v < mn) {
                mn = v;
            }
        }
        peak = mx;
        minAcc = mn;

        var searchEnd = (np * Tune.DRIVE_PEAK_SEARCH_FRAC).toNumber();
        var pk = 1;
        var pkV = last[1];
        for (var k = 2; k < searchEnd; k++) {
            if (last[k] > pkV) {
                pkV = last[k];
                pk = k;
            }
        }
        var frac = Tune.DRIVE_FRAC_DEFAULT;
        if (pkV > 0.0) {
            for (var k = pk + 1; k < np; k++) {
                var a = last[k - 1];
                var b = last[k];
                if (a >= 0.0 && b < 0.0) {
                    var t = MathUtil.safeDiv(a, a - b, 0.0);
                    frac = ((k - 1) + t) / (np - 1).toFloat();
                    break;
                }
            }
        }
        driveFrac = MathUtil.clamp(frac, Tune.DRIVE_FRAC_MIN, Tune.DRIVE_FRAC_MAX);
        ratio = MathUtil.safeDiv(driveFrac, 1.0 - driveFrac, 0.0);

        var de = (driveFrac * (np - 1)).toNumber();
        var sumPos = 0.0;
        for (var k = 0; k <= de; k++) {
            if (last[k] > 0.0) {
                sumPos += last[k];
            }
        }
        powerIndex = MathUtil.safeDiv(sumPos, de + 1, 0.0);
    }

    private function pushHistory() {
        var slot = _hist[_head];
        if (count == _overlay) {
            for (var k = 0; k < _np; k++) {
                _sum[k] -= slot[k];
            }
        } else {
            count++;
        }
        for (var k = 0; k < _np; k++) {
            slot[k] = last[k];
            _sum[k] += last[k];
        }
        _head = (_head + 1) % _overlay;

        // Bound floating-point drift of the running sum.
        _sinceResum++;
        if (_sinceResum >= Tune.SUM_RECOMPUTE_EVERY) {
            _sinceResum = 0;
            for (var k = 0; k < _np; k++) {
                var s = 0.0;
                for (var j = 0; j < count; j++) {
                    s += _hist[j][k];
                }
                _sum[k] = s;
            }
        }

        var sc = Tune.CURVE_MIN_SCALE;
        for (var k = 0; k < _np; k++) {
            avg[k] = _sum[k] / count;
            var a = MathUtil.absF(avg[k]);
            var b = MathUtil.absF(last[k]);
            if (a > sc) {
                sc = a;
            }
            if (b > sc) {
                sc = b;
            }
        }
        scale = sc;
    }
}
