import Toybox.Lang;
import Toybox.System;
import Toybox.Attention;
import Toybox.Sensor;
import Toybox.Activity;

//! Central model: owns the sensor pipeline, the DSP blocks, GPS and the
//! recorder, and exposes read-only state to the views.
//!
//! Per accelerometer sample (m/s^2, sensor frame):
//!   calibration accumulators (while calibrating)
//!   -> rotate into boat frame  bx = surge, by = lateral (port +), bz = up
//!   -> d = LP2.5(HP0.12(bx))   detection signal  -> StrokeDetector
//!   -> c = LP6(bx)             curve / catch-timing signal -> ring buffer
//!   -> v = fused speed         (optional)                  -> ring buffer
//!   -> TiltEstimator(bx, by, bz)
//! On a drive event the catch is the minimum of c in the look-back window;
//! catch-to-catch is one stroke -> CurveBuffer, SpmTracker, tilt cycle.
//!
//! Nothing here allocates per sample: rings and filters are created in
//! configureDsp(), which only runs at start-up or if the sample rate changes.
class RowingEngine {
    var fs = Tune.FS_BASELINE;
    var sensors;
    var cal;
    var detector;
    var spm;
    var curves;
    var tilt;
    var gps;
    var fusion;
    var recorder;
    var sim = null;

    var calibrated = false;
    var accelOn = false;
    var accelStalled = false;
    var simEnabled = false;
    var invertSurge = false;
    var invertRoll = false;
    var imperial = false;
    var showSpeedCurve = false;
    var avgWindow = Tune.AVG_WINDOW_DEFAULT;
    var overlayCount = Tune.OVERLAY_DEFAULT;
    var strokeSerial = 0;
    var lastBatchMs = 0;
    var sampleIdx = -1;
    var rhythm = false;
    var lastError = "";
    var zones;
    var hr = 0;
    var hrValid = false;

    private var _detHp;
    private var _detLp;
    private var _curveLp;
    private var _fusionHp;
    private var _curveRing = null;
    private var _speedRing = null;
    private var _prevCatch = -1;
    private var _lapStartMs = 0;
    private var _lapStartDist = 0.0;
    private var _hrSum = 0;
    private var _hrN = 0;
    private var _hrLastMs = 0;
    private var _dt = 0.04;
    private var _needPrime = true;
    private var _minLen = 25;
    private var _maxLen = 150;
    // Effective boat axes in the sensor frame (after invert settings).
    private var _xx = 1.0;
    private var _xy = 0.0;
    private var _xz = 0.0;
    private var _yx = 0.0;
    private var _yy = 1.0;
    private var _yz = 0.0;
    private var _zx = 0.0;
    private var _zy = 0.0;
    private var _zz = 1.0;

    function initialize(rec) {
        recorder = rec;
        _detHp = new Biquad();
        _detLp = new Biquad();
        _curveLp = new Biquad();
        _fusionHp = new Biquad();
        fusion = new SpeedFusion();
        gps = new GpsTracker(fusion);
        spm = new SpmTracker();
        curves = new CurveBuffer();
        zones = new HrZones();
        sensors = new SensorManager(self);
        cal = new Calibration(sensors.sampleRate);
        detector = new StrokeDetector(sensors.sampleRate);
        tilt = new TiltEstimator(sensors.sampleRate);
        configureDsp(sensors.sampleRate);
        cal.load();
        loadSettings();
        applyCalibration();
        enableHrSensor(true);

        sim = SimFactory.create(self, fs);
        if (sim != null) {
            var flag = Settings.getStored(Tune.STORAGE_SIM_KEY, false);
            simEnabled = (flag instanceof Lang.Boolean) ? flag : false;
            var s = Settings.getStored(Tune.STORAGE_SIM_SPM_KEY, Tune.SIM_SPM_DEFAULT);
            if (s instanceof Lang.Float || s instanceof Lang.Number) {
                SimFactory.setSpm(sim, s.toFloat());
            }
        }
    }

    //! (Re)build every rate-dependent block. Allocates; never call per sample.
    function configureDsp(rate) {
        fs = rate;
        var f = fs.toFloat();
        _dt = 1.0 / f;
        _detHp.setHighPass(f, Tune.DET_HP_HZ, Tune.BIQUAD_Q);
        _detLp.setLowPass(f, Tune.DET_LP_HZ, Tune.BIQUAD_Q);
        _curveLp.setLowPass(f, Tune.CURVE_LP_HZ, Tune.BIQUAD_Q);
        _fusionHp.setHighPass(f, Tune.FUSION_HP_HZ, Tune.BIQUAD_Q);
        // Longest stroke (60/SPM_MIN s) + look-back + batch latency margin.
        var cap = (f * (60.0 / Tune.SPM_MIN + 2.0)).toNumber();
        if (_curveRing == null || _curveRing.capacity() != cap) {
            _curveRing = new FloatRing(cap);
            _speedRing = new FloatRing(cap);
        }
        cal.configure(f);
        detector.configure(f);
        tilt.configure(f);
        _minLen = detector.minIntervalSamples();
        _maxLen = detector.maxIntervalSamples();
        if (sim != null) {
            SimFactory.configure(sim, fs);
        }
        resetPipeline();
    }

    // ------------------------------------------------------------- settings
    function loadSettings() {
        avgWindow = Settings.getNumber("avgWindow", Tune.AVG_WINDOW_DEFAULT,
            Tune.AVG_WINDOW_MIN, Tune.AVG_WINDOW_MAX);
        overlayCount = Settings.getNumber("overlayCount", Tune.OVERLAY_DEFAULT, 1, Tune.OVERLAY_MAX);
        imperial = Settings.getNumber("units", 0, 0, 1) == 1;
        invertSurge = Settings.getBool("invertSurge", false);
        invertRoll = Settings.getBool("invertRoll", false);
        showSpeedCurve = Settings.getBool("speedCurve", false);
        spm.setWindow(avgWindow);
        curves.setOverlay(overlayCount);
    }

    //! Called on phone-side settings change and after on-watch menu edits.
    function applySettings() {
        var oldSurge = invertSurge;
        var oldRoll = invertRoll;
        loadSettings();
        zones.load(); // HR zones may have been edited in Garmin Connect
        if (oldSurge != invertSurge || oldRoll != invertRoll) {
            applyCalibration();
        }
    }

    //! Build effective axes from the stored calibration and invert flags.
    function applyCalibration() {
        calibrated = cal.valid;
        if (calibrated) {
            var s = invertSurge ? -1.0 : 1.0;
            _zx = cal.zx;
            _zy = cal.zy;
            _zz = cal.zz;
            _xx = cal.xx * s;
            _xy = cal.xy * s;
            _xz = cal.xz * s;
            // Y = Z x X  (port, for a right-handed sensor frame)
            _yx = _zy * _xz - _zz * _xy;
            _yy = _zz * _xx - _zx * _xz;
            _yz = _zx * _xy - _zy * _xx;
            if (invertRoll) {
                _yx = -_yx;
                _yy = -_yy;
                _yz = -_yz;
            }
            detector.seed(cal.posSeed);
        }
        tilt.reset();
        curves.clearHistory();
        resetPipeline();
    }

    function resetCalibration() {
        cal.clearStored();
        applyCalibration();
    }

    //! Clears filter state and buffers (start, resume, recalibration).
    function resetPipeline() {
        if (_curveRing != null) {
            _curveRing.reset();
            _speedRing.reset();
        }
        sampleIdx = -1;
        _detHp.reset();
        _detLp.reset();
        _curveLp.reset();
        _fusionHp.reset();
        _needPrime = true;
        detector.resetState(-1);
        tilt.resetCycle();
        tilt.rhythm = false;
        fusion.reset();
        _prevCatch = -1;
        rhythm = false;
    }

    // ------------------------------------------------------- sample pipeline
    //! Entry point for a batch of samples in milli-g (real sensor or sim).
    function onAccelBatch(xs, ys, zs, n) {
        lastBatchMs = System.getTimer();
        accelStalled = false;
        for (var i = 0; i < n; i++) {
            var x = xs[i];
            var y = ys[i];
            var z = zs[i];
            if (x == null || y == null || z == null) {
                continue;
            }
            processSample(x.toFloat() * Tune.MILLIG_TO_MS2,
                          y.toFloat() * Tune.MILLIG_TO_MS2,
                          z.toFloat() * Tune.MILLIG_TO_MS2);
        }
    }

    function processSample(ax, ay, az) {
        if (cal.isCollecting()) {
            cal.addSample(ax, ay, az);
        }
        if (!calibrated) {
            return;
        }
        var bx = ax * _xx + ay * _xy + az * _xz;
        var by = ax * _yx + ay * _yy + az * _yz;
        var bz = ax * _zx + ay * _zy + az * _zz;
        if (!MathUtil.isFinite(bx) || !MathUtil.isFinite(by) || !MathUtil.isFinite(bz)) {
            return;
        }
        if (_needPrime) {
            _detHp.prime(bx);   // HP of a constant -> 0
            _detLp.prime(0.0);
            _curveLp.prime(bx);
            _fusionHp.prime(bx);
            _needPrime = false;
        }
        sampleIdx++;
        var d = _detLp.process(_detHp.process(bx));
        var c = _curveLp.process(bx);
        _curveRing.push(c);
        if (showSpeedCurve) {
            fusion.onAccel(_fusionHp.process(bx), _dt);
        }
        _speedRing.push(fusion.valid ? fusion.v : 0.0);
        tilt.addSample(bx, by, bz);

        var ev = detector.process(d, sampleIdx);
        if (ev == Tune.EV_DRIVE) {
            onDrive(detector.peakIdx);
        } else if (ev == Tune.EV_TIMEOUT) {
            onDetectorTimeout();
        }
    }

    //! Place the catch at the curve-signal minimum before the drive peak.
    private function onDrive(peakIdx) {
        var lo = peakIdx - detector.lookbackSamples();
        var oldest = _curveRing.oldest();
        if (lo < oldest) {
            lo = oldest;
        }
        if (_prevCatch >= 0 && lo <= _prevCatch) {
            lo = _prevCatch + 1;
        }
        var hi = (peakIdx > sampleIdx) ? sampleIdx : peakIdx;
        if (hi < lo || !_curveRing.contains(lo) || !_curveRing.contains(hi)) {
            return;
        }
        var c = lo;
        var cv = _curveRing.get(lo);
        for (var i = lo + 1; i <= hi; i++) {
            var v = _curveRing.get(i);
            if (v < cv) {
                cv = v;
                c = i;
            }
        }
        if (_prevCatch >= 0) {
            var len = c - _prevCatch;
            if (len >= _minLen && len <= _maxLen) {
                completeStroke(_prevCatch, c, len);
            }
        }
        _prevCatch = c;
        tilt.closeCycle();
        rhythm = true;
        tilt.rhythm = true;
    }

    private function completeStroke(startIdx, endIdx, len) {
        curves.addStroke(_curveRing, startIdx, endIdx);
        if (showSpeedCurve) {
            curves.addSpeedCurve(_speedRing, startIdx, endIdx);
        }
        spm.onStroke(len.toFloat() / fs, System.getTimer(), recorder.isActive());
        strokeSerial++;
    }

    private function onDetectorTimeout() {
        _prevCatch = -1;
        rhythm = false;
        tilt.rhythm = false;
        spm.onNoStrokes();
    }

    // ------------------------------------------------------- power control
    //! Accelerometer runs only while recording or calibrating (battery).
    function updateSensorPower() {
        var need = recorder.isActive() || cal.isCollecting();
        if (need && !accelOn) {
            startAccel();
        } else if (!need && accelOn) {
            stopAccel();
        }
        if (Tune.GPS_ON_WHEN_IDLE || recorder.state != Tune.REC_IDLE) {
            gps.enable();
        } else {
            gps.disable();
        }
    }

    private function startAccel() {
        resetPipeline();
        lastBatchMs = System.getTimer();
        accelStalled = false;
        if (simEnabled && sim != null) {
            SimFactory.start(sim);
            accelOn = true;
            return;
        }
        if (!sensors.available) {
            // Registration failed before: don't hammer it from the timer.
            // startRecording()/resumeRecording() re-arm one retry on user action.
            accelOn = false;
            return;
        }
        accelOn = sensors.start();
        if (accelOn && sensors.sampleRate != fs) {
            configureDsp(sensors.sampleRate); // rate fallback happened
        }
        if (!accelOn) {
            lastError = sensors.lastError;
        }
    }

    private function stopAccel() {
        if (sim != null) {
            SimFactory.stop(sim);
        }
        sensors.stop();
        accelOn = false;
        rhythm = false;
        spm.onNoStrokes();
    }

    //! Debug builds only: swap the real sensor for the synthetic generator.
    function setSimulation(on) {
        if (sim == null) {
            return;
        }
        if (on == simEnabled) {
            return;
        }
        var wasOn = accelOn;
        if (wasOn) {
            stopAccel();
        }
        simEnabled = on;
        Settings.setStored(Tune.STORAGE_SIM_KEY, on);
        updateSensorPower();
    }

    function cycleSimSpm() {
        if (sim == null) {
            return;
        }
        var s = SimFactory.getSpm(sim) + 4.0;
        if (s > 44.0) {
            s = 16.0;
        }
        SimFactory.setSpm(sim, s);
        Settings.setStored(Tune.STORAGE_SIM_SPM_KEY, s);
    }

    function simSpmLabel() {
        return (sim == null) ? "-" : (SimFactory.getSpm(sim).toNumber().toString() + " spm");
    }

    //! A user action (START, calibration step) re-allows one registration
    //! attempt after an earlier failure.
    function armSensorRetry() {
        if (!sensors.running && (Sensor has :registerSensorDataListener)) {
            sensors.available = true;
        }
    }

    // ------------------------------------------------------ recording control
    //! START from idle: new session, all counters from zero.
    function startRecording() {
        if (recorder.state != Tune.REC_IDLE) {
            return false;
        }
        armSensorRetry();
        if (!recorder.start()) {
            lastError = recorder.lastError;
            return false;
        }
        spm.resetAll();
        curves.clearHistory();
        gps.resetDistance();
        gps.setAccumulate(true);
        _lapStartMs = 0;
        _lapStartDist = 0.0;
        _hrSum = 0;
        _hrN = 0;
        alert(Attention.TONE_START);
        updateSensorPower();
        return true;
    }

    function pauseRecording() {
        if (recorder.state != Tune.REC_ON) {
            return;
        }
        recorder.pause();
        gps.setAccumulate(false);
        alert(Attention.TONE_STOP);
        updateSensorPower();
    }

    function resumeRecording() {
        if (recorder.state != Tune.REC_PAUSED) {
            return;
        }
        armSensorRetry();
        recorder.resume();
        gps.setAccumulate(true);
        alert(Attention.TONE_START);
        updateSensorPower();
    }

    //! LAP: closes the FIT lap and restarts the lap time, lap distance and
    //! lap stroke-rate average. Total time/distance keep running and are
    //! stored in the activity (and shown on the end screen).
    function lap() {
        if (recorder.state != Tune.REC_ON) {
            return;
        }
        recorder.updateSummary(spm.sessionAvg, spm.lapAvg, spm.totalStrokes);
        recorder.lap();
        _lapStartMs = elapsedMs();
        _lapStartDist = totalDistance();
        spm.resetLap();
        alert(Attention.TONE_LAP);
    }

    function saveSession() {
        recorder.updateSummary(spm.sessionAvg, spm.lapAvg, spm.totalStrokes);
        var ok = recorder.save();
        afterSession();
        return ok;
    }

    function discardSession() {
        recorder.discard();
        afterSession();
    }

    private function afterSession() {
        gps.setAccumulate(false);
        spm.onNoStrokes();
        updateSensorPower();
    }

    // ------------------------------------------------------ derived values
    //! Total timer time of the activity (pauses excluded), ms.
    function elapsedMs() {
        return recorder.timerMs();
    }

    function lapTimeMs() {
        var t = elapsedMs() - _lapStartMs;
        return (t < 0) ? 0 : t;
    }

    //! Total distance in m. Uses Garmin's own activity distance (the value
    //! saved in the FIT file) when available, else our GPS-speed integral.
    function totalDistance() {
        if (recorder.state == Tune.REC_IDLE) {
            return 0.0;
        }
        if (!simEnabled) {
            var info = Activity.getActivityInfo();
            if (info != null && info.elapsedDistance != null && info.elapsedDistance > 0.0) {
                return info.elapsedDistance.toFloat();
            }
        }
        return gps.distance;
    }

    function lapDistance() {
        var d = totalDistance() - _lapStartDist;
        return (d < 0.0) ? 0.0 : d;
    }

    //! Average split over the whole activity (s/500 m), -1 if unknown.
    function avgSplitSeconds() {
        var t = elapsedMs() / 1000.0;
        var d = totalDistance();
        if (t < 1.0 || d < 10.0) {
            return -1.0;
        }
        return 500.0 * t / d;
    }

    //! Average heart rate while recording, 0 if none.
    function avgHr() {
        if (_hrN <= 0) {
            return 0;
        }
        return (_hrSum.toFloat() / _hrN + 0.5).toNumber();
    }

    function hrZone() {
        return zones.zoneOf(hr);
    }

    // ------------------------------------------------------------- periodic
    //! Called from the app timer (UI_TICK_MS), independent of any view.
    function tick() {
        var now = System.getTimer();
        if (simEnabled && sim != null) {
            var rowing = accelOn && recorder.isActive();
            gps.injectSim(rowing ? SimFactory.speed(sim) : 0.0, now);
        }
        gps.tick(now);
        readHeartRate(now);
        if (accelOn && (now - lastBatchMs) > Tune.SENSOR_STALL_MS) {
            if (!accelStalled) {
                accelStalled = true;
                _prevCatch = -1;
                rhythm = false;
                tilt.rhythm = false;
            }
        }
        spm.checkTimeout(now);
        // Calibration may have finished inside the sensor callback.
        updateSensorPower();
        if (recorder.state == Tune.REC_ON) {
            if (hrValid) {
                _hrSum += hr;
                _hrN++;
            }
            recorder.update(spm.instValid ? spm.inst : 0.0,
                            tilt.roll, tilt.pitch,
                            curves.hasStroke ? curves.peak : 0.0);
            recorder.updateSummary(spm.sessionAvg, spm.lapAvg, spm.totalStrokes);
        }
    }

    //! Wrist or paired strap HR. The recording session stores HR in the FIT
    //! file by itself; this value is only for the screens and averages.
    private function readHeartRate(now) {
        var v = null;
        if (simEnabled && sim != null) {
            v = SimFactory.heartRate(sim, now);
        } else {
            var info = Activity.getActivityInfo();
            if (info != null) {
                v = info.currentHeartRate;
            }
            if (v == null) {
                var si = Sensor.getInfo();
                if (si != null && (si has :heartRate)) {
                    v = si.heartRate;
                }
            }
        }
        if (v != null && v >= Tune.HR_MIN_VALID && v <= Tune.HR_MAX_VALID) {
            hr = v.toNumber();
            hrValid = true;
            _hrLastMs = now;
        } else if (hrValid && (now - _hrLastMs) > Tune.HR_STALE_MS) {
            hrValid = false;
        }
    }

    function shutdown() {
        stopAccel();
        gps.disable();
        enableHrSensor(false);
        recorder.updateSummary(spm.sessionAvg, spm.lapAvg, spm.totalStrokes);
        recorder.autoSaveOnExit();
    }

    //! Turns on external HR sources (chest strap) in addition to the wrist.
    function enableHrSensor(on) {
        if (!(Sensor has :setEnabledSensors)) {
            return;
        }
        try {
            Sensor.setEnabledSensors(on ? [Sensor.SENSOR_HEARTRATE] : []);
        } catch (e) {
            // Optional: wrist HR still works through Activity.Info.
        }
    }

    private function alert(tone) {
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(60, 250)]);
            }
            if (Attention has :playTone) {
                Attention.playTone(tone);
            }
        } catch (e) {
            // Tones/vibration can be disabled by the user; not an error.
        }
    }
}
