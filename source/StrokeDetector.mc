import Toybox.Lang;
import Toybox.Math;

//! Stroke detector on the band-passed surge signal d[n] (m/s^2).
//!
//! Choice of fiducial: a stretcher-mounted accelerometer sees, per cycle,
//! a short deep negative spike at the catch, a broad positive hump during the
//! drive, a smaller dip at the finish and low-level recovery motion. The
//! catch spike is the best *timing* mark but it is narrow (~50-100 ms), so a
//! threshold on it is fragile, and naive "trough after a positive phase"
//! logic locks onto the finish dip instead. The drive hump is the largest,
//! broadest feature, so it is what we *detect*:
//!
//!   1. hysteresis: enter DRIVE when d > hi = DRIVE_HI_FRAC * amp (floored),
//!      leave when d < DRIVE_EXIT_RATIO * hi; the peak inside is the event;
//!   2. refractory: a new drive may not start before
//!      max(60/SPM_MAX s, REFRACTORY_FRAC * last interval);
//!   3. adaptive amplitude: amp tracks drive peaks (EMA, per-stroke step
//!      clamped) and decays during pauses so light paddling is re-acquired;
//!   4. the engine then places the stroke boundary (catch) at the minimum of
//!      the 6 Hz curve signal within lookbackSamples() before the drive peak.
//!
//! process() returns Tune.EV_DRIVE, Tune.EV_TIMEOUT or Tune.EV_NONE.
class StrokeDetector {
    var amp = Tune.AMP_POS_DEFAULT; // adaptive drive amplitude (m/s^2)
    var peakIdx = -1;               // sample index of the latest drive peak
    var lastInterval = 0;           // samples between the last two drive peaks
    private var _fs = 25.0;
    private var _seed = Tune.AMP_POS_DEFAULT;
    private var _state = 0;         // 0 = waiting, 1 = inside drive hump
    private var _pv = 0.0;
    private var _pi = -1;
    private var _last = -1;
    private var _quiet = -1;
    private var _minInt = 25;
    private var _maxInt = 150;
    private var _resetN = 165;
    private var _decayStart = 75;
    private var _decay = 0.99;
    private var _lookback = 22;

    function initialize(fs) {
        configure(fs);
    }

    function configure(fs) {
        _fs = fs.toFloat();
        _minInt = (_fs * 60.0 / Tune.SPM_MAX).toNumber();
        _maxInt = (_fs * 60.0 / Tune.SPM_MIN + 0.5).toNumber();
        _resetN = (_fs * Tune.DETECTOR_RESET_S).toNumber();
        _decayStart = (_fs * Tune.AMP_DECAY_START_S).toNumber();
        _decay = Math.pow(0.5, 1.0 / (_fs * Tune.AMP_HALF_LIFE_S)).toFloat();
        _lookback = (_fs * Tune.CATCH_LOOKBACK_S).toNumber();
        amp = _seed;
        resetState(-1);
    }

    //! Seed the amplitude (from calibration) and reset everything.
    function seed(a) {
        if (MathUtil.isFinite(a) && a >= Tune.AMP_FLOOR) {
            _seed = a.toFloat();
        } else {
            _seed = Tune.AMP_POS_DEFAULT;
        }
        amp = _seed;
        resetState(-1);
    }

    //! Reset the state machine but keep the learned amplitude.
    function resetState(idx) {
        _state = 0;
        _pv = 0.0;
        _pi = -1;
        _last = -1;
        lastInterval = 0;
        _quiet = idx;
    }

    function minIntervalSamples() {
        return _minInt;
    }

    function maxIntervalSamples() {
        return _maxInt;
    }

    function inRhythm() {
        return _last >= 0;
    }

    function hiLevel() {
        var h = Tune.DRIVE_HI_FRAC * amp;
        return (h < Tune.AMP_FLOOR) ? Tune.AMP_FLOOR : h;
    }

    function refractory() {
        var r = (Tune.REFRACTORY_FRAC * lastInterval).toNumber();
        return (r > _minInt) ? r : _minInt;
    }

    function lookbackSamples() {
        var lb = _lookback;
        if (lastInterval > 0) {
            var m = (Tune.LOOKBACK_MAX_FRAC * lastInterval).toNumber();
            if (m < lb) {
                lb = m;
            }
        }
        return (lb < 2) ? 2 : lb;
    }

    function process(d, idx) {
        if (!MathUtil.isFinite(d)) {
            return Tune.EV_NONE;
        }
        if (_quiet < 0 && _last < 0) {
            _quiet = idx;
        }
        if (_state == 0) {
            var ref = (_last >= 0) ? _last : _quiet;
            if (idx - ref > _decayStart) {
                decayAmp();
            }
            if (_last >= 0 && idx - _last > _resetN) {
                resetState(idx);
                return Tune.EV_TIMEOUT;
            }
            if (d > hiLevel() && (_last < 0 || idx - _last >= refractory())) {
                _state = 1;
                _pv = d;
                _pi = idx;
            }
            return Tune.EV_NONE;
        }
        // Inside the drive hump: track its peak.
        if (d > _pv) {
            _pv = d;
            _pi = idx;
        }
        if (d < hiLevel() * Tune.DRIVE_EXIT_RATIO || idx - _pi > _minInt) {
            return confirm();
        }
        return Tune.EV_NONE;
    }

    private function confirm() {
        if (_last >= 0) {
            var iv = _pi - _last;
            lastInterval = (iv <= _maxInt) ? iv : 0;
        }
        var m = MathUtil.clamp(_pv, amp * Tune.AMP_STEP_DOWN, amp * Tune.AMP_STEP_UP);
        amp = amp + Tune.AMP_EMA * (m - amp);
        if (amp < Tune.AMP_FLOOR) {
            amp = Tune.AMP_FLOOR;
        }
        _last = _pi;
        peakIdx = _pi;
        _state = 0;
        return Tune.EV_DRIVE;
    }

    private function decayAmp() {
        var fl = Tune.DECAY_FLOOR_FRAC * _seed;
        if (fl < Tune.AMP_FLOOR) {
            fl = Tune.AMP_FLOOR;
        }
        if (amp > fl) {
            amp = amp * _decay;
            if (amp < fl) {
                amp = fl;
            }
        }
    }
}
