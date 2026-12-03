import Toybox.Lang;
import Toybox.Math;

//! Small numeric helpers. Everything works in Float (32-bit): Float is a
//! value type in the Monkey C VM, whereas Double/Long are heap objects, so
//! hot paths never use Double.
module MathUtil {
    const BIG = 1000000000.0;

    //! False for null, NaN (x != x) and anything outside +-1e9.
    function isFinite(x) {
        if (x == null) {
            return false;
        }
        return (x == x) && (x < BIG) && (x > -BIG);
    }

    function clamp(x, lo, hi) {
        if (x < lo) {
            return lo;
        }
        if (x > hi) {
            return hi;
        }
        return x;
    }

    function absF(x) {
        return (x < 0) ? -x : x;
    }

    //! Division that never throws, never returns NaN/Inf and never does
    //! integer division (numerator is promoted to Float).
    function safeDiv(a, b, fallback) {
        if (a == null || b == null) {
            return fallback;
        }
        if (b < 0.000001 && b > -0.000001) {
            return fallback;
        }
        var r = a.toFloat() / b;
        return isFinite(r) ? r : fallback;
    }

    function sqrtF(x) {
        if (!(x > 0.0)) {
            return 0.0;
        }
        return Math.sqrt(x).toFloat();
    }

    //! atan2 in degrees, Float, 0 for the undefined (0,0) case.
    function atan2Deg(y, x) {
        if (y == 0.0 && x == 0.0) {
            return 0.0;
        }
        return Math.atan2(y, x).toFloat() * Tune.RAD2DEG;
    }
}

//! Second-order IIR section (RBJ cookbook), transposed direct form II.
//! Coefficients are designed once at configuration time; process() does
//! 5 multiplies and allocates nothing.
class Biquad {
    private var _b0 = 1.0;
    private var _b1 = 0.0;
    private var _b2 = 0.0;
    private var _a1 = 0.0;
    private var _a2 = 0.0;
    private var _z1 = 0.0;
    private var _z2 = 0.0;

    function initialize() {
    }

    //! Normalised angular frequency, with fc clamped below Nyquist.
    private function omega(fs, fc) {
        var f = fs.toFloat();
        if (f < 1.0) {
            f = 1.0;
        }
        var c = fc.toFloat();
        var maxFc = 0.45 * f;
        if (c > maxFc) {
            c = maxFc;
        }
        if (c < 0.001) {
            c = 0.001;
        }
        return (2.0 * Math.PI * c / f).toFloat();
    }

    function setLowPass(fs, fc, q) {
        var w0 = omega(fs, fc);
        var cw = Math.cos(w0).toFloat();
        var sw = Math.sin(w0).toFloat();
        var alpha = sw / (2.0 * q);
        var a0 = 1.0 + alpha;
        _b1 = (1.0 - cw) / a0;
        _b0 = 0.5 * _b1;
        _b2 = _b0;
        _a1 = (-2.0 * cw) / a0;
        _a2 = (1.0 - alpha) / a0;
        reset();
    }

    function setHighPass(fs, fc, q) {
        var w0 = omega(fs, fc);
        var cw = Math.cos(w0).toFloat();
        var sw = Math.sin(w0).toFloat();
        var alpha = sw / (2.0 * q);
        var a0 = 1.0 + alpha;
        _b0 = (0.5 * (1.0 + cw)) / a0;
        _b1 = -(1.0 + cw) / a0;
        _b2 = _b0;
        _a1 = (-2.0 * cw) / a0;
        _a2 = (1.0 - alpha) / a0;
        reset();
    }

    function reset() {
        _z1 = 0.0;
        _z2 = 0.0;
    }

    //! Put the filter in the steady state for a constant input x, so that
    //! the first samples after a (re)start produce no step transient.
    function prime(x) {
        var den = 1.0 + _a1 + _a2;
        var h = 0.0;
        if (den > 0.000001 || den < -0.000001) {
            h = (_b0 + _b1 + _b2) / den;
        }
        var y = h * x;
        _z1 = y - _b0 * x;
        _z2 = _b2 * x - _a2 * y;
    }

    function process(x) {
        var y = _b0 * x + _z1;
        _z1 = _b1 * x - _a1 * y + _z2;
        _z2 = _b2 * x - _a2 * y;
        if (!MathUtil.isFinite(y)) {
            // A NaN/Inf would otherwise poison the state forever.
            reset();
            return 0.0;
        }
        return y;
    }
}

//! Fixed-capacity ring of Floats addressed by absolute sample index.
//! Index i is valid while count - capacity <= i < count.
class FloatRing {
    var count = 0;
    private var _buf;
    private var _cap;

    function initialize(capacity) {
        _cap = (capacity < 4) ? 4 : capacity;
        _buf = new [_cap];
        for (var i = 0; i < _cap; i++) {
            _buf[i] = 0.0;
        }
    }

    function capacity() {
        return _cap;
    }

    function reset() {
        count = 0;
    }

    function push(v) {
        _buf[count % _cap] = v;
        count++;
    }

    function oldest() {
        var o = count - _cap;
        return (o < 0) ? 0 : o;
    }

    function contains(i) {
        return (i >= 0) && (i < count) && (i >= count - _cap);
    }

    //! Caller must check contains(i) first.
    function get(i) {
        return _buf[i % _cap];
    }
}
