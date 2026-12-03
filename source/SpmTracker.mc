import Toybox.Lang;

//! Stroke-rate bookkeeping.
//!  * instantaneous = 60 / last interval
//!  * rolling       = 60 * k / sum(last k intervals), k = min(N, strokes seen)
//!    (time-weighted mean rate over the window, robust to one odd stroke)
//!  * session / lap = strokes / rowing time since START or LAP, where rowing
//!    time only sums accepted stroke intervals, so rests are excluded.
class SpmTracker {
    var inst = 0.0;
    var instValid = false;
    var rolling = 0.0;
    var rollingValid = false;
    var sessionAvg = 0.0;
    var lapAvg = 0.0;
    var totalStrokes = 0;
    var lapStrokes = 0;
    var lastStrokeMs = 0;
    private var _iv;
    private var _head = 0;
    private var _count = 0;
    private var _window = Tune.AVG_WINDOW_DEFAULT;
    private var _sessTime = 0.0;
    private var _lapTime = 0.0;

    function initialize() {
        _iv = new [Tune.AVG_WINDOW_MAX];
        for (var i = 0; i < Tune.AVG_WINDOW_MAX; i++) {
            _iv[i] = 0.0;
        }
    }

    function setWindow(n) {
        var w = MathUtil.clamp(n, Tune.AVG_WINDOW_MIN, Tune.AVG_WINDOW_MAX);
        if (w != _window) {
            _window = w;
            recomputeRolling();
        }
    }

    function getWindow() {
        return _window;
    }

    //! Returns true if the interval was accepted.
    //! counting = recording is running (session/lap statistics).
    function onStroke(intervalS, nowMs, counting) {
        if (!MathUtil.isFinite(intervalS) || !(intervalS > 0.0)) {
            return false;
        }
        var s = 60.0 / intervalS;
        if (s < Tune.SPM_MIN * 0.9 || s > Tune.SPM_MAX * 1.1) {
            return false;
        }
        inst = s;
        instValid = true;
        lastStrokeMs = nowMs;

        _iv[_head] = intervalS;
        _head = (_head + 1) % Tune.AVG_WINDOW_MAX;
        if (_count < Tune.AVG_WINDOW_MAX) {
            _count++;
        }
        recomputeRolling();

        if (counting) {
            totalStrokes++;
            lapStrokes++;
            _sessTime += intervalS;
            _lapTime += intervalS;
            sessionAvg = MathUtil.safeDiv(60.0 * totalStrokes, _sessTime, 0.0);
            lapAvg = MathUtil.safeDiv(60.0 * lapStrokes, _lapTime, 0.0);
        }
        return true;
    }

    private function recomputeRolling() {
        var k = (_count < _window) ? _count : _window;
        if (k <= 0) {
            rolling = 0.0;
            rollingValid = false;
            return;
        }
        var sum = 0.0;
        var idx = _head;
        for (var i = 0; i < k; i++) {
            idx = (idx - 1 + Tune.AVG_WINDOW_MAX) % Tune.AVG_WINDOW_MAX;
            sum += _iv[idx];
        }
        rolling = MathUtil.safeDiv(60.0 * k, sum, 0.0);
        rollingValid = rolling > 0.0;
    }

    //! Wall-clock timeout (also covers a stalled sensor). Returns true once
    //! when the display goes to "--".
    function checkTimeout(nowMs) {
        if (instValid && (nowMs - lastStrokeMs) > (Tune.NO_STROKE_TIMEOUT_S * 1000.0)) {
            onNoStrokes();
            return true;
        }
        return false;
    }

    //! No strokes: instantaneous and rolling go to "--"; session/lap stay.
    function onNoStrokes() {
        instValid = false;
        _count = 0;
        _head = 0;
        rolling = 0.0;
        rollingValid = false;
    }

    function resetLap() {
        lapStrokes = 0;
        _lapTime = 0.0;
        lapAvg = 0.0;
        onNoStrokes();
    }

    function resetAll() {
        totalStrokes = 0;
        _sessTime = 0.0;
        sessionAvg = 0.0;
        resetLap();
    }
}
