import Toybox.Lang;
import Toybox.Math;
import Toybox.Test;

//! Unit tests (Toybox.Test). Run with "Monkey C: Run Tests" in VS Code or
//! `monkeydo bin/RowingStroke-test.prg fr265 -t` (see README).
//! (:test) code is stripped from normal debug and release builds.

//! Test harness: synthetic surge signal -> same filters as the engine ->
//! StrokeDetector. Deterministic (fixed PRNG seed).
(:test)
class TestRig {
    var fs;
    var det;
    var drives = 0;
    var timeouts = 0;
    var intervalSum = 0;
    var intervalCount = 0;
    private var _hp;
    private var _lp;
    private var _lut;
    private var _phase = 0.0;
    private var _idx = 0;
    private var _lastPeak = -1;
    private var _primed = false;

    function initialize(rate) {
        fs = rate;
        _hp = new Biquad();
        _lp = new Biquad();
        _hp.setHighPass(fs, Tune.DET_HP_HZ, Tune.BIQUAD_Q);
        _lp.setLowPass(fs, Tune.DET_LP_HZ, Tune.BIQUAD_Q);
        det = new StrokeDetector(fs);
        _lut = new [Tune.SIM_LUT_SIZE];
        SimWave.buildLut(_lut, Tune.SIM_LUT_SIZE);
        Math.srand(4242);
    }

    function run(spm, secs, amp, noise, still) {
        var n = (fs * secs).toNumber();
        var dt = 1.0 / fs;
        for (var i = 0; i < n; i++) {
            _phase += spm / 60.0 * dt;
            if (_phase >= 1.0) {
                _phase -= 1.0;
            }
            var s = still ? 0.0 : SimWave.lutAt(_lut, Tune.SIM_LUT_SIZE, _phase) * amp;
            s += SimWave.noise(noise);
            if (!_primed) {
                _hp.prime(s);
                _lp.prime(0.0);
                _primed = true;
            }
            var ev = det.process(_lp.process(_hp.process(s)), _idx);
            if (ev == Tune.EV_DRIVE) {
                drives++;
                if (_lastPeak >= 0) {
                    intervalSum += det.peakIdx - _lastPeak;
                    intervalCount++;
                }
                _lastPeak = det.peakIdx;
            } else if (ev == Tune.EV_TIMEOUT) {
                timeouts++;
                _lastPeak = -1;
            }
            _idx++;
        }
    }

    function meanIntervalS() {
        return MathUtil.safeDiv(intervalSum, intervalCount * fs, 0.0);
    }
}

// ------------------------------------------------------------------ filters
(:test)
function testBiquadLowPassDcGain(logger) {
    var f = new Biquad();
    f.setLowPass(25, Tune.DET_LP_HZ, Tune.BIQUAD_Q);
    var y = 0.0;
    for (var i = 0; i < 200; i++) {
        y = f.process(1.0);
    }
    logger.debug("LP DC out = " + y);
    Test.assertMessage(MathUtil.absF(y - 1.0) < 0.001, "LP DC gain should be 1");
    return true;
}

(:test)
function testBiquadHighPassBlocksDc(logger) {
    var f = new Biquad();
    f.setHighPass(25, Tune.DET_HP_HZ, Tune.BIQUAD_Q);
    var y = 1.0;
    for (var i = 0; i < 25 * 30; i++) {
        y = f.process(9.81);
    }
    logger.debug("HP DC out = " + y);
    Test.assertMessage(MathUtil.absF(y) < 0.01, "HP must remove gravity offset");
    return true;
}

(:test)
function testBiquadLowPassAttenuatesVibration(logger) {
    var fs = 25.0;
    var f = new Biquad();
    f.setLowPass(fs, Tune.DET_LP_HZ, Tune.BIQUAD_Q);
    var peak = 0.0;
    for (var i = 0; i < 250; i++) {
        var x = Math.sin(2.0 * Math.PI * 10.0 * i / fs).toFloat();
        var y = f.process(x);
        if (i > 100 && MathUtil.absF(y) > peak) {
            peak = MathUtil.absF(y);
        }
    }
    logger.debug("10 Hz residual = " + peak);
    Test.assertMessage(peak < 0.1, "10 Hz vibration should be attenuated > 20 dB");
    return true;
}

(:test)
function testBiquadPrimeHasNoTransient(logger) {
    var f = new Biquad();
    f.setLowPass(25, Tune.CURVE_LP_HZ, Tune.BIQUAD_Q);
    f.prime(5.0);
    var y = f.process(5.0);
    Test.assertMessage(MathUtil.absF(y - 5.0) < 0.001, "primed LP should output its input");
    var h = new Biquad();
    h.setHighPass(25, Tune.DET_HP_HZ, Tune.BIQUAD_Q);
    h.prime(9.81);
    var z = h.process(9.81);
    Test.assertMessage(MathUtil.absF(z) < 0.001, "primed HP should output 0 for DC");
    return true;
}

(:test)
function testRingBuffer(logger) {
    var r = new FloatRing(4);
    for (var i = 0; i < 10; i++) {
        r.push(i.toFloat());
    }
    Test.assertMessage(!r.contains(5), "overwritten index must be invalid");
    Test.assertMessage(r.contains(6) && r.contains(9), "last 4 indices valid");
    Test.assertMessage(!r.contains(10), "future index invalid");
    Test.assertEqualMessage(r.get(9), 9.0, "value at 9");
    Test.assertEqualMessage(r.oldest(), 6, "oldest index");
    return true;
}

// ---------------------------------------------------------- stroke detector
(:test)
function testDetectorCounts24spm(logger) {
    var rig = new TestRig(25);
    rig.run(24.0, 40.0, 1.0, 0.35, false);
    var mi = rig.meanIntervalS();
    logger.debug("drives=" + rig.drives + " meanInterval=" + mi);
    Test.assertMessage(rig.drives >= 15 && rig.drives <= 17, "expected ~16 strokes in 40 s");
    Test.assertMessage(MathUtil.absF(mi - 2.5) < 0.08, "interval should be 2.5 s");
    Test.assertEqualMessage(rig.timeouts, 0, "no timeouts while rowing");
    return true;
}

(:test)
function testDetectorHighRate48spm(logger) {
    var rig = new TestRig(25);
    rig.run(48.0, 30.0, 1.0, 0.35, false);
    var mi = rig.meanIntervalS();
    logger.debug("drives=" + rig.drives + " meanInterval=" + mi);
    Test.assertMessage(rig.drives >= 23 && rig.drives <= 25, "expected ~24 strokes in 30 s");
    Test.assertMessage(MathUtil.absF(mi - 1.25) < 0.05, "interval should be 1.25 s");
    return true;
}

(:test)
function testDetectorLowRate16spmAt50Hz(logger) {
    var rig = new TestRig(50);
    rig.run(16.0, 45.0, 1.0, 0.35, false);
    var mi = rig.meanIntervalS();
    logger.debug("drives=" + rig.drives + " meanInterval=" + mi);
    Test.assertMessage(rig.drives >= 11 && rig.drives <= 13, "expected ~12 strokes in 45 s");
    Test.assertMessage(MathUtil.absF(mi - 3.75) < 0.1, "interval should be 3.75 s");
    return true;
}

(:test)
function testDetectorRejectsNoise(logger) {
    var rig = new TestRig(25);
    rig.run(24.0, 60.0, 1.0, 0.4, true);
    Test.assertEqualMessage(rig.drives, 0, "noise must not produce strokes");
    return true;
}

(:test)
function testDetectorTimeoutAfterRowing(logger) {
    var rig = new TestRig(25);
    rig.run(24.0, 20.0, 1.0, 0.3, false);
    Test.assertMessage(rig.det.inRhythm(), "in rhythm after rowing");
    rig.run(24.0, 10.0, 1.0, 0.3, true);
    Test.assertMessage(rig.timeouts >= 1, "timeout expected after 10 s of rest");
    Test.assertMessage(!rig.det.inRhythm(), "state reset after timeout");
    var before = rig.drives;
    rig.run(24.0, 20.0, 1.0, 0.3, false);
    Test.assertMessage(rig.drives - before >= 6, "detection must resume after rest");
    return true;
}

// ----------------------------------------------------------------- SPM
(:test)
function testSpmInstantAndRolling(logger) {
    var s = new SpmTracker();
    s.setWindow(10);
    for (var i = 0; i < 12; i++) {
        s.onStroke(2.5, 1000 * i, false);
    }
    Test.assertMessage(MathUtil.absF(s.inst - 24.0) < 0.001, "inst 24");
    Test.assertMessage(MathUtil.absF(s.rolling - 24.0) < 0.001, "rolling 24");
    s.onStroke(2.0, 20000, false);
    var expected = 60.0 * 10 / (9 * 2.5 + 2.0);
    logger.debug("rolling=" + s.rolling + " expected=" + expected);
    Test.assertMessage(MathUtil.absF(s.inst - 30.0) < 0.001, "inst 30");
    Test.assertMessage(MathUtil.absF(s.rolling - expected) < 0.01, "time-weighted rolling mean");
    Test.assertEqualMessage(s.totalStrokes, 0, "not counting when not recording");
    return true;
}

(:test)
function testSpmRejectsBadIntervals(logger) {
    var s = new SpmTracker();
    Test.assertMessage(!s.onStroke(0.0, 0, true), "zero interval rejected");
    Test.assertMessage(!s.onStroke(-1.0, 0, true), "negative interval rejected");
    Test.assertMessage(!s.onStroke(100.0, 0, true), "0.6 spm rejected");
    Test.assertMessage(!s.onStroke(0.5, 0, true), "120 spm rejected");
    Test.assertMessage(!s.onStroke(null, 0, true), "null rejected");
    Test.assertMessage(!s.instValid && !s.rollingValid, "nothing valid");
    Test.assertEqualMessage(s.totalStrokes, 0, "no strokes counted");
    return true;
}

(:test)
function testSpmSessionAverageAndTimeout(logger) {
    var s = new SpmTracker();
    for (var i = 0; i < 10; i++) {
        s.onStroke(3.0, 3000 * i, true);
    }
    Test.assertMessage(MathUtil.absF(s.sessionAvg - 20.0) < 0.001, "session avg 20");
    Test.assertEqualMessage(s.totalStrokes, 10, "10 strokes");
    var timedOut = s.checkTimeout(27000 + 6000);
    Test.assertMessage(timedOut, "timeout after 5 s");
    Test.assertMessage(!s.instValid && !s.rollingValid, "inst/rolling go to --");
    Test.assertMessage(MathUtil.absF(s.sessionAvg - 20.0) < 0.001, "session avg kept");
    s.resetLap();
    Test.assertEqualMessage(s.lapStrokes, 0, "lap reset");
    Test.assertEqualMessage(s.totalStrokes, 10, "total kept on lap");
    return true;
}

// ----------------------------------------------------------------- tilt
(:test)
function testTiltRecoversRollAndPitch(logger) {
    var fs = 25;
    var t = new TiltEstimator(fs);
    var lut = new [Tune.SIM_LUT_SIZE];
    SimWave.buildLut(lut, Tune.SIM_LUT_SIZE);
    var rollDeg = 2.0;
    var pitchDeg = -1.0;
    var r = rollDeg * Tune.DEG2RAD;
    var p = pitchDeg * Tune.DEG2RAD;
    var g = Tune.G_MS2;
    var gx = g * Math.sin(p).toFloat();
    var gy = g * Math.cos(p).toFloat() * Math.sin(r).toFloat();
    var gz = g * Math.cos(p).toFloat() * Math.cos(r).toFloat();
    t.rhythm = true;
    var n = 60; // exactly one cycle at 25 spm
    for (var cyc = 0; cyc < 3; cyc++) {
        for (var i = 0; i < n; i++) {
            var ph = i.toFloat() / n;
            t.addSample(gx + SimWave.lutAt(lut, Tune.SIM_LUT_SIZE, ph), gy, gz);
        }
        t.closeCycle();
    }
    logger.debug("roll=" + t.roll + " pitch=" + t.pitch + " min=" + t.rollMin + " max=" + t.rollMax);
    Test.assertMessage(t.valid, "tilt valid");
    Test.assertMessage(MathUtil.absF(t.roll - rollDeg) < 0.1, "roll within 0.1 deg");
    Test.assertMessage(MathUtil.absF(t.pitch - pitchDeg) < 0.15, "surge cancels over a cycle");
    Test.assertMessage(t.rollMin <= t.rollMax, "roll range ordered");
    Test.assertMessage(MathUtil.absF(t.rollMax - rollDeg) < 0.3, "constant roll -> narrow range");
    return true;
}

// ---------------------------------------------------------- calibration
(:test)
function testCalibrationRecoversAxesAndSign(logger) {
    var fs = 25;
    var c = new Calibration(fs);
    var r = new [9];
    SimWave.rotation(r, 25.0, 55.0, 10.0);
    var lut = new [Tune.SIM_LUT_SIZE];
    SimWave.buildLut(lut, Tune.SIM_LUT_SIZE);
    Math.srand(99);
    var g = Tune.G_MS2;

    c.beginLevel();
    for (var i = 0; i < fs * 6 && c.phase == Tune.CAL_LEVEL; i++) {
        var fx = SimWave.noise(0.05);
        var fy = SimWave.noise(0.05);
        var fz = g + SimWave.noise(0.05);
        c.addSample(r[0] * fx + r[1] * fy + r[2] * fz, r[3] * fx + r[4] * fy + r[5] * fz,
                    r[6] * fx + r[7] * fy + r[8] * fz);
    }
    Test.assertEqualMessage(c.phase, Tune.CAL_LEVEL_OK, "level step should pass");

    c.beginRow();
    var ph = 0.0;
    for (var i = 0; i < fs * 40 && c.phase == Tune.CAL_ROW; i++) {
        ph += 24.0 / 60.0 / fs;
        if (ph >= 1.0) {
            ph -= 1.0;
        }
        var fx = SimWave.lutAt(lut, Tune.SIM_LUT_SIZE, ph) + SimWave.noise(0.35);
        var fy = SimWave.noise(0.35);
        var fz = g + SimWave.noise(0.35);
        c.addSample(r[0] * fx + r[1] * fy + r[2] * fz, r[3] * fx + r[4] * fy + r[5] * fz,
                    r[6] * fx + r[7] * fy + r[8] * fz);
    }
    Test.assertEqualMessage(c.phase, Tune.CAL_RESULT, "rowing step should produce a result");
    // True boat axes in sensor coordinates are the columns of r.
    var dotX = c.pxx * r[0] + c.pxy * r[3] + c.pxz * r[6];
    var dotZ = c.pzx * r[2] + c.pzy * r[5] + c.pzz * r[8];
    logger.debug("dotX=" + dotX + " dotZ=" + dotZ + " skew=" + c.pSkew + " q=" + c.pQuality);
    Test.assertMessage(dotZ > 0.999, "up axis recovered");
    Test.assertMessage(dotX > 0.99, "surge axis recovered WITH correct sign");
    Test.assertMessage(c.pSkew < 0.0, "skewness negative after sign resolution");
    return true;
}

(:test)
function testCalibrationRejectsMovingBoat(logger) {
    var fs = 25;
    var c = new Calibration(fs);
    Math.srand(7);
    c.beginLevel();
    for (var i = 0; i < fs * 20 && c.phase == Tune.CAL_LEVEL; i++) {
        // slow rocking (0.5 Hz, +-3 m/s^2 sideways): real motion, not noise
        var rock = 3.0 * Math.sin(2.0 * Math.PI * 0.5 * i / fs).toFloat();
        c.addSample(rock, SimWave.noise(0.2), Tune.G_MS2 + SimWave.noise(0.2));
    }
    Test.assertEqualMessage(c.phase, Tune.CAL_FAILED, "moving boat must fail step 1 after the timeout");
    return true;
}

(:test)
function testCalibrationIgnoresNoiseAndStartJolt(logger) {
    var fs = 100;
    var c = new Calibration(fs);
    Math.srand(11);
    c.beginLevel();
    for (var i = 0; i < fs * 6 && c.phase == Tune.CAL_LEVEL; i++) {
        var j = (i < fs / 2) ? 4.0 : 0.0; // button-press jolt in the first 0.5 s
        // per-sample noise of +-0.8 m/s^2 on every axis (noisy sensor, 100 Hz)
        c.addSample(j + SimWave.noise(0.8), SimWave.noise(0.8), Tune.G_MS2 + SimWave.noise(0.8));
    }
    logger.debug("phase=" + c.phase + " sd=" + c.lastStillSd + " msg=" + c.message);
    Test.assertEqualMessage(c.phase, Tune.CAL_LEVEL_OK, "a still but noisy watch must pass step 1");
    return true;
}

// ----------------------------------------------------------- curve buffer
(:test)
function testCurveMetrics(logger) {
    var lut = new [Tune.SIM_LUT_SIZE];
    SimWave.buildLut(lut, Tune.SIM_LUT_SIZE);
    var ring = new FloatRing(200);
    var len = 62;
    for (var i = 0; i < len; i++) {
        // constant 0.5 offset (gravity leak) must be removed by detrending
        ring.push(SimWave.lutAt(lut, Tune.SIM_LUT_SIZE, i.toFloat() / len) + 0.5);
    }
    var cb = new CurveBuffer();
    cb.setOverlay(3);
    Test.assertMessage(cb.addStroke(ring, 0, len), "stroke accepted");
    var mean = 0.0;
    for (var k = 0; k < Tune.CURVE_POINTS; k++) {
        mean += cb.last[k];
    }
    mean = mean / Tune.CURVE_POINTS;
    logger.debug("peak=" + cb.peak + " drive=" + cb.driveFrac + " PI=" + cb.powerIndex + " mean=" + mean);
    Test.assertMessage(MathUtil.absF(mean) < 0.2, "curve detrended");
    Test.assertMessage(cb.peak > 3.0, "drive peak found");
    Test.assertMessage(cb.driveFrac > 0.30 && cb.driveFrac < 0.42, "drive ends near the finish");
    Test.assertMessage(MathUtil.absF(cb.ratio - cb.driveFrac / (1.0 - cb.driveFrac)) < 0.001, "ratio");
    Test.assertMessage(cb.powerIndex > 1.0, "power index positive");
    Test.assertMessage(!cb.addStroke(ring, 0, 3), "too-short stroke rejected");
    Test.assertMessage(!cb.addStroke(ring, -5, 40), "out-of-ring stroke rejected");
    cb.addStroke(ring, 0, len);
    Test.assertEqualMessage(cb.count, 2, "two strokes in the overlay");
    return true;
}

// ------------------------------------------------------------- HR zones
(:test)
function testHrZonesFromMax(logger) {
    var z = new HrZones();
    z.setFromMax(200); // 100/120/140/160/180/200
    Test.assertEqualMessage(z.zoneOf(90), 1, "below zone 1 counts as zone 1");
    Test.assertEqualMessage(z.zoneOf(120), 1, "zone 1 upper bound");
    Test.assertEqualMessage(z.zoneOf(121), 2, "zone 2");
    Test.assertEqualMessage(z.zoneOf(150), 3, "zone 3");
    Test.assertEqualMessage(z.zoneOf(170), 4, "zone 4");
    Test.assertEqualMessage(z.zoneOf(195), 5, "zone 5");
    Test.assertEqualMessage(z.zoneOf(230), 5, "above max stays zone 5");
    var f = z.fractionInZone(150);
    Test.assertMessage(MathUtil.absF(f - 0.5) < 0.001, "150 is mid zone 3");
    return true;
}

(:test)
function testHrZonesValidation(logger) {
    Test.assertMessage(HrZones.isValid([100, 120, 140, 160, 180, 200]), "ascending zones valid");
    Test.assertMessage(!HrZones.isValid([100, 120, 110, 160, 180, 200]), "non-ascending rejected");
    Test.assertMessage(!HrZones.isValid([100, 120]), "too short rejected");
    Test.assertMessage(!HrZones.isValid(null), "null rejected");
    return true;
}

// ------------------------------------------------------------- formatting
(:test)
function testFormatting(logger) {
    Test.assertEqualMessage(Fmt.split(131.0), "2:11", "split m:ss");
    Test.assertEqualMessage(Fmt.split(-1.0), "--:--", "unknown split");
    Test.assertEqualMessage(Fmt.timer(5252000), "87:32", "timer keeps minutes below 100");
    Test.assertEqualMessage(Fmt.timer(6000000), "1:40:00", "timer switches to h:mm:ss");
    Test.assertEqualMessage(Fmt.duration(5252000), "1:27:32", "summary duration");
    Test.assertEqualMessage(Fmt.distValue(15450.4, false), "15450", "metres");
    return true;
}
