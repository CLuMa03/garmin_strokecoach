import Toybox.Lang;
import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.FitContributor;

//! ActivityRecording session (sport = rowing) plus FIT developer fields.
//!
//! Note: Garmin Connect only renders developer fields for apps installed
//! from the Connect IQ Store (a private beta listing is enough). Sideloaded
//! builds still write the fields into the FIT file.
class SessionRecorder {
    var state = Tune.REC_IDLE;
    var lastError = "";
    private var _session = null;
    private var _fSpm = null;
    private var _fRoll = null;
    private var _fPitch = null;
    private var _fPeak = null;
    private var _fAvgSpm = null;
    private var _fLapSpm = null;
    private var _fStrokes = null;

    function initialize() {
    }

    function isActive() {
        return state == Tune.REC_ON;
    }

    function hasSession() {
        return _session != null;
    }

    function start() {
        if (_session == null) {
            if (!(Toybox has :ActivityRecording)) {
                lastError = "No recording API";
                return false;
            }
            try {
                _session = ActivityRecording.createSession({
                    :name => "Rowing",
                    :sport => Activity.SPORT_ROWING,
                    :subSport => Activity.SUB_SPORT_GENERIC
                });
            } catch (e) {
                _session = null;
                lastError = "Session error";
                return false;
            }
            createFields();
        }
        try {
            _session.start();
            state = Tune.REC_ON;
            return true;
        } catch (e) {
            lastError = "Start failed";
            return false;
        }
    }

    private function createFields() {
        _fSpm = makeField("stroke_rate", Tune.FIT_ID_SPM, FitContributor.MESG_TYPE_RECORD, "spm");
        _fRoll = makeField("roll", Tune.FIT_ID_ROLL, FitContributor.MESG_TYPE_RECORD, "deg");
        _fPitch = makeField("pitch", Tune.FIT_ID_PITCH, FitContributor.MESG_TYPE_RECORD, "deg");
        _fPeak = makeField("peak_accel", Tune.FIT_ID_PEAK, FitContributor.MESG_TYPE_RECORD, "m/s2");
        _fAvgSpm = makeField("avg_stroke_rate", Tune.FIT_ID_AVG_SPM, FitContributor.MESG_TYPE_SESSION, "spm");
        _fLapSpm = makeField("lap_stroke_rate", Tune.FIT_ID_LAP_SPM, FitContributor.MESG_TYPE_LAP, "spm");
        _fStrokes = makeField("strokes", Tune.FIT_ID_STROKES, FitContributor.MESG_TYPE_SESSION, "strokes");
    }

    private function makeField(name, id, mesgType, units) {
        try {
            return _session.createField(name, id, FitContributor.DATA_TYPE_FLOAT,
                { :mesgType => mesgType, :units => units });
        } catch (e) {
            lastError = "FIT field " + id;
            return null;
        }
    }

    function pause() {
        if (_session == null || state != Tune.REC_ON) {
            return;
        }
        try {
            _session.stop();
            state = Tune.REC_PAUSED;
        } catch (e) {
            lastError = "Pause failed";
        }
    }

    function resume() {
        if (_session == null || state != Tune.REC_PAUSED) {
            return;
        }
        try {
            _session.start();
            state = Tune.REC_ON;
        } catch (e) {
            lastError = "Resume failed";
        }
    }

    function lap() {
        if (_session == null || state != Tune.REC_ON) {
            return;
        }
        try {
            _session.addLap();
        } catch (e) {
            lastError = "Lap failed";
        }
    }

    //! Per-second record values (the firmware writes the latest value).
    function update(spm, roll, pitch, peak) {
        if (state != Tune.REC_ON) {
            return;
        }
        setF(_fSpm, spm);
        setF(_fRoll, roll);
        setF(_fPitch, pitch);
        setF(_fPeak, peak);
    }

    //! Session / lap summary values (written whenever they change).
    function updateSummary(sessionAvg, lapAvg, strokes) {
        if (_session == null) {
            return;
        }
        setF(_fAvgSpm, sessionAvg);
        setF(_fLapSpm, lapAvg);
        setF(_fStrokes, strokes);
    }

    private function setF(field, value) {
        if (field == null) {
            return;
        }
        var v = 0.0;
        if (value != null) {
            v = value.toFloat();
        }
        if (!MathUtil.isFinite(v)) {
            v = 0.0;
        }
        try {
            field.setData(v);
        } catch (e) {
            lastError = "FIT write";
        }
    }

    function save() {
        if (_session == null) {
            return false;
        }
        var ok = true;
        try {
            if (_session.isRecording()) {
                _session.stop();
            }
            ok = _session.save();
        } catch (e) {
            ok = false;
            lastError = "Save failed";
        }
        clear();
        return ok;
    }

    function discard() {
        if (_session == null) {
            return;
        }
        try {
            if (_session.isRecording()) {
                _session.stop();
            }
            _session.discard();
        } catch (e) {
            lastError = "Discard failed";
        }
        clear();
    }

    private function clear() {
        _session = null;
        _fSpm = null;
        _fRoll = null;
        _fPitch = null;
        _fPeak = null;
        _fAvgSpm = null;
        _fLapSpm = null;
        _fStrokes = null;
        state = Tune.REC_IDLE;
    }

    //! Timer time of the activity in ms (excludes pauses), 0 if none.
    function timerMs() {
        if (_session == null) {
            return 0;
        }
        var info = Activity.getActivityInfo();
        if (info == null || info.timerTime == null) {
            return 0;
        }
        return info.timerTime;
    }

    //! App is being closed without the user choosing save/discard.
    function autoSaveOnExit() {
        if (_session == null) {
            return;
        }
        if (timerMs() >= Tune.AUTOSAVE_MIN_S * 1000) {
            save();
        } else {
            discard();
        }
    }
}
