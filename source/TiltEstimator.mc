import Toybox.Lang;

//! Boat tilt relative to the calibrated level pose.
//!
//! The accelerometer measures gravity + boat acceleration. Averaging the
//! boat-frame vector over exactly one stroke cycle cancels most of the boat
//! acceleration (the net speed change over a steady cycle is ~0), leaving
//! gravity -> roll and pitch per stroke, then an EMA smooths across strokes.
//!
//! Sign conventions (boat frame X = bow, Z = up, Y = Z x X = port):
//!   pitch > 0 : bow up          pitch = atan2(mx, sqrt(my^2 + mz^2))
//!   roll  > 0 : starboard down  roll  = atan2(my, mz)
//! The accelerometer's own sign convention can mirror roll, hence the
//! "Invert roll" setting (applied by the engine to the Y axis).
//!
//! Min/max roll within each stroke uses a 1.5 Hz low-passed instantaneous
//! roll: roll only depends on Y/Z, so surge does not leak into it.
class TiltEstimator {
    var roll = 0.0;
    var pitch = 0.0;
    var rollMin = 0.0;
    var rollMax = 0.0;
    var rollInst = 0.0;
    var valid = false;
    var rhythm = false;     // set by the engine: true while strokes are detected
    private var _sx = 0.0;
    private var _sy = 0.0;
    private var _sz = 0.0;
    private var _n = 0;
    private var _curMin = 1000.0;
    private var _curMax = -1000.0;
    private var _lpY;
    private var _lpZ;
    private var _primed = false;
    private var _fallbackN = 75;
    private var _maxN = 175;

    function initialize(fs) {
        _lpY = new Biquad();
        _lpZ = new Biquad();
        configure(fs);
    }

    function configure(fs) {
        var f = fs.toFloat();
        _lpY.setLowPass(f, Tune.ROLL_LP_HZ, Tune.BIQUAD_Q);
        _lpZ.setLowPass(f, Tune.ROLL_LP_HZ, Tune.BIQUAD_Q);
        _fallbackN = (f * Tune.TILT_FALLBACK_S).toNumber();
        _maxN = (f * Tune.TILT_RHYTHM_MAX_S).toNumber();
        reset();
    }

    function reset() {
        roll = 0.0;
        pitch = 0.0;
        rollMin = 0.0;
        rollMax = 0.0;
        rollInst = 0.0;
        valid = false;
        resetCycle();
    }

    //! Start a fresh accumulation window (keeps the filtered outputs).
    function resetCycle() {
        _sx = 0.0;
        _sy = 0.0;
        _sz = 0.0;
        _n = 0;
        _curMin = 1000.0;
        _curMax = -1000.0;
        _primed = false;
        _lpY.reset();
        _lpZ.reset();
    }

    //! bx, by, bz: boat-frame acceleration in m/s^2.
    function addSample(bx, by, bz) {
        _sx += bx;
        _sy += by;
        _sz += bz;
        _n++;
        if (!_primed) {
            _lpY.prime(by);
            _lpZ.prime(bz);
            _primed = true;
        }
        var fy = _lpY.process(by);
        var fz = _lpZ.process(bz);
        var r = MathUtil.atan2Deg(fy, fz);
        rollInst = r;
        if (r < _curMin) {
            _curMin = r;
        }
        if (r > _curMax) {
            _curMax = r;
        }
        // Not rowing: update on a fixed window. Rowing: catches close the
        // cycle; the long limit is only a safety net.
        if ((!rhythm && _n >= _fallbackN) || _n >= _maxN) {
            closeCycle();
        }
    }

    //! Called at each stroke boundary (and by the fallback window).
    function closeCycle() {
        if (_n > 0) {
            var n = _n.toFloat();
            var mx = _sx / n;
            var my = _sy / n;
            var mz = _sz / n;
            var p = MathUtil.atan2Deg(mx, MathUtil.sqrtF(my * my + mz * mz));
            var r = MathUtil.atan2Deg(my, mz);
            if (MathUtil.isFinite(p) && MathUtil.isFinite(r)) {
                if (!valid) {
                    roll = r;
                    pitch = p;
                    valid = true;
                } else {
                    roll += Tune.TILT_STROKE_ALPHA * (r - roll);
                    pitch += Tune.TILT_STROKE_ALPHA * (p - pitch);
                }
            }
            if (_curMax >= _curMin) {
                rollMin = _curMin;
                rollMax = _curMax;
            }
        }
        _sx = 0.0;
        _sy = 0.0;
        _sz = 0.0;
        _n = 0;
        _curMin = 1000.0;
        _curMax = -1000.0;
    }
}
