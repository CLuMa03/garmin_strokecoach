import Toybox.Lang;
import Toybox.Graphics;
import Toybox.WatchUi;
import Toybox.Math;

//! Text formatting helpers. Strings are the only per-frame allocations in
//! onUpdate (unavoidable for text); no arrays or objects are created there.
module Fmt {
    function spm(v) {
        return (v + 0.5).toNumber().toString();
    }

    function f1(v) {
        return v.format("%.1f");
    }

    function signed1(v) {
        return (v >= 0.0 ? "+" : "") + v.format("%.1f");
    }

    //! Split as m:ss (speed-coach style), "--:--" if unknown.
    function split(sec) {
        if (sec == null || sec <= 0.0 || sec >= 3600.0) {
            return "--:--";
        }
        var t = (sec + 0.5).toNumber();
        return (t / 60).toString() + ":" + (t % 60).format("%02d");
    }

    function splitValid(sec) {
        return sec != null && sec > 0.0 && sec < 3600.0;
    }

    //! Running timer: mm:ss up to 99:59, then h:mm:ss.
    function timer(ms) {
        var t = 0;
        if (ms != null && ms > 0) {
            t = ms.toNumber() / 1000;
        }
        var m = t / 60;
        var s = t % 60;
        if (m < 100) {
            return m.toString() + ":" + s.format("%02d");
        }
        return (t / 3600).toString() + ":" + ((t % 3600) / 60).format("%02d") + ":" + s.format("%02d");
    }

    //! Summary duration: h:mm:ss or m:ss.
    function duration(ms) {
        var t = 0;
        if (ms != null && ms > 0) {
            t = ms.toNumber() / 1000;
        }
        var h = t / 3600;
        var m = (t % 3600) / 60;
        var s = t % 60;
        if (h > 0) {
            return h.toString() + ":" + m.format("%02d") + ":" + s.format("%02d");
        }
        return m.toString() + ":" + s.format("%02d");
    }

    //! Distance number (metres, or miles with 2 decimals).
    function distValue(m, imperial) {
        if (imperial) {
            return (m / 1609.344).format("%.2f");
        }
        return m.toNumber().toString();
    }

    function distUnit(imperial) {
        return imperial ? "mi" : "m";
    }
}

//! Drawing helpers shared by all views.
module Draw {
    const JC = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
    const JL = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
    const JR = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;

    function text(dc, x, y, font, str, color, just) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, str, just);
    }

    //! Big value with a small unit after it, centred as one block on cx.
    function valueUnit(dc, cx, y, value, vfont, unit, ufont, color) {
        var wv = dc.getTextWidthInPixels(value, vfont);
        var wu = dc.getTextWidthInPixels(unit, ufont);
        var gap = 4;
        var x0 = cx - (wv + gap + wu) / 2;
        text(dc, x0, y, vfont, value, color, JL);
        var dy = (dc.getFontHeight(vfont) - dc.getFontHeight(ufont)) / 4;
        text(dc, x0 + wv + gap, y + dy, ufont, unit, Graphics.COLOR_LT_GRAY, JL);
    }

    //! First font from big -> small whose rendering of str fits maxW.
    function fitFont(dc, str, big, small, maxW) {
        return (dc.getTextWidthInPixels(str, big) <= maxW) ? big : small;
    }

    //! Half the width of the round screen at height y.
    function halfChord(r, dy) {
        var v = r * r - dy * dy;
        return (v > 0) ? Math.sqrt(v).toNumber() : 0;
    }

    //! Garmin-style heart-rate zone colours.
    function zoneColor(z) {
        if (z <= 1) {
            return Graphics.COLOR_LT_GRAY;
        }
        if (z == 2) {
            return Graphics.COLOR_BLUE;
        }
        if (z == 3) {
            return Graphics.COLOR_GREEN;
        }
        if (z == 4) {
            return Graphics.COLOR_ORANGE;
        }
        return Graphics.COLOR_RED;
    }
}

//! Single view, four pages (cheaper than four View objects):
//!   0 overview   1 stroke curve   2 tilt   3 essentials
//! Every coordinate is derived from dc.getWidth()/getHeight() in onLayout().
class MainView extends WatchUi.View {
    var page = 0;
    private var _e;
    private var _w = 416;
    private var _h = 416;
    private var _cx = 208;
    private var _cy = 208;
    private var _r = 208;
    // overview grid
    private var _yTop = 0;
    private var _yMid = 0;
    private var _yBot = 0;
    private var _hcTop = 0;
    private var _hcBot = 0;
    private var _hcMid = 0;
    private var _cellL = 0;      // centre x of the left cells
    private var _cellR = 0;      // centre x of the right cell
    private var _cellRW = 0;     // usable width of the right cell
    private var _cellLW = 0;
    // zone gauge + heart
    private var _arcR = 0;
    private var _arcPen = 6;
    private var _arcPenOn = 12;
    private var _heartX = 0;
    private var _heartY = 0;
    private var _heartS = 10;
    private var _heartPts;
    // stroke curve
    private var _plotL = 0;
    private var _plotR = 0;
    private var _plotT = 0;
    private var _plotB = 0;
    private var _curveX;
    // essentials
    private var _bigFont = Graphics.FONT_NUMBER_THAI_HOT;
    // page dots
    private var _dotX;
    private var _dotY;
    private var _dotR = 4;

    function initialize(engine) {
        View.initialize();
        _e = engine;
        _curveX = new [Tune.CURVE_POINTS];
        for (var i = 0; i < Tune.CURVE_POINTS; i++) {
            _curveX[i] = 0;
        }
        _dotX = new [Tune.PAGE_COUNT];
        _dotY = new [Tune.PAGE_COUNT];
        for (var i = 0; i < Tune.PAGE_COUNT; i++) {
            _dotX[i] = 0;
            _dotY[i] = 0;
        }
        _heartPts = [[0, 0], [0, 0], [0, 0]];
    }

    function onLayout(dc) {
        _w = dc.getWidth();
        _h = dc.getHeight();
        _cx = _w / 2;
        _cy = _h / 2;
        var minDim = (_w < _h) ? _w : _h;
        _r = minDim / 2;

        // Overview grid (fractions follow the sketch).
        _yTop = y(0.295);
        _yMid = y(0.505);
        _yBot = y(0.715);
        _hcTop = Draw.halfChord(_r, _yTop - _cy);
        _hcBot = Draw.halfChord(_r, _yBot - _cy);
        _hcMid = Draw.halfChord(_r, _yMid - _cy);
        var leftEdge = _cx - Draw.halfChord(_r, y(0.40) - _cy);
        _cellL = (leftEdge + _cx) / 2 + (_w * 0.02).toNumber();
        _cellLW = _cx - leftEdge - (_w * 0.06).toNumber();
        var rightEdge = _cx + _hcMid;
        _cellR = (_cx + rightEdge) / 2;
        _cellRW = rightEdge - _cx - (_w * 0.05).toNumber();

        // Heart-rate zone gauge along the bottom edge.
        _arcPen = (minDim * 0.018).toNumber();
        _arcPenOn = (minDim * 0.04).toNumber();
        if (_arcPen < 3) {
            _arcPen = 3;
        }
        if (_arcPenOn < _arcPen + 2) {
            _arcPenOn = _arcPen + 2;
        }
        _arcR = _r - _arcPenOn / 2 - 2;

        // Heart icon (two circles + triangle); polygon preallocated.
        _heartS = (minDim * 0.032).toNumber();
        if (_heartS < 4) {
            _heartS = 4;
        }
        _heartX = _cx - (_w * 0.10).toNumber();
        _heartY = y(0.835);
        var s = _heartS;
        _heartPts[0][0] = _heartX - s - s / 12;
        _heartPts[0][1] = _heartY - s / 8;
        _heartPts[1][0] = _heartX + s + s / 12;
        _heartPts[1][1] = _heartY - s / 8;
        _heartPts[2][0] = _heartX;
        _heartPts[2][1] = _heartY + s + s / 4;

        // Stroke curve plot.
        _plotL = (_w * 0.15).toNumber();
        _plotR = (_w * 0.87).toNumber();
        _plotT = y(0.22);
        _plotB = y(0.61);
        var np = Tune.CURVE_POINTS;
        for (var k = 0; k < np; k++) {
            _curveX[k] = _plotL + 2 + ((_plotR - _plotL - 2) * k) / (np - 1);
        }

        // Essentials: biggest number font that fits a 30 %-height row.
        _bigFont = Graphics.FONT_NUMBER_THAI_HOT;
        if (dc.getFontHeight(_bigFont) > (_h * 0.36).toNumber()) {
            _bigFont = Graphics.FONT_NUMBER_HOT;
        }

        // Page dots on the left edge around 9 o'clock.
        var rd = _r - (minDim * 0.035).toNumber();
        _dotR = (minDim * 0.011).toNumber();
        if (_dotR < 2) {
            _dotR = 2;
        }
        var mid = (Tune.PAGE_COUNT - 1) / 2.0;
        for (var i = 0; i < Tune.PAGE_COUNT; i++) {
            var ang = Math.PI - (i - mid) * 0.075;
            _dotX[i] = (_cx + rd * Math.cos(ang)).toNumber();
            _dotY[i] = (_cy - rd * Math.sin(ang)).toNumber();
        }
    }

    //! A menu or the end screen was closed: redraw immediately.
    function onShow() {
        WatchUi.requestUpdate();
    }

    //! Covered by a menu/end screen. Sensors and recording keep running
    //! (they belong to the app), so nothing is stopped here.
    function onHide() {
    }

    function nextPage() {
        page = (page + 1) % Tune.PAGE_COUNT;
    }

    function prevPage() {
        page = (page + Tune.PAGE_COUNT - 1) % Tune.PAGE_COUNT;
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        try {
            if (page == 0) {
                drawOverview(dc);
            } else if (page == 1) {
                drawCurve(dc);
            } else if (page == 2) {
                drawTilt(dc);
            } else {
                drawEssentials(dc);
            }
            if (page != 0) {
                drawStateLine(dc);
            }
            drawPageDots(dc);
        } catch (e) {
            Draw.text(dc, _cx, _cy, Graphics.FONT_SMALL, "Draw error", Graphics.COLOR_RED, Draw.JC);
        }
    }

    // ---------------------------------------------------------------- helpers
    private function y(f) {
        return (_h * f).toNumber();
    }

    private function hline(dc, yy, hc) {
        dc.drawLine(_cx - hc, yy, _cx + hc, yy);
    }

    //! Only shown when NOT recording, so the rowing screens stay clean.
    private function stateText() {
        var e = _e;
        var st = e.recorder.state;
        if (st == Tune.REC_PAUSED) {
            return "PAUSED";
        }
        if (st == Tune.REC_IDLE) {
            var t = e.gps.hasFix ? "GPS ok - START" : "GPS searching";
            return e.simEnabled ? t + " SIM" : t;
        }
        if (e.accelOn && e.accelStalled) {
            return "NO ACCEL DATA";
        }
        return "";
    }

    private function stateColor() {
        var e = _e;
        if (e.recorder.state == Tune.REC_PAUSED) {
            return Graphics.COLOR_YELLOW;
        }
        if (e.recorder.state == Tune.REC_IDLE) {
            return e.gps.hasFix ? Graphics.COLOR_GREEN : Graphics.COLOR_YELLOW;
        }
        return Graphics.COLOR_ORANGE;
    }

    private function drawStateLine(dc) {
        var t = stateText();
        if (!t.equals("")) {
            Draw.text(dc, _cx, y(0.06), Graphics.FONT_XTINY, t, stateColor(), Draw.JC);
        }
    }

    private function drawPageDots(dc) {
        for (var i = 0; i < Tune.PAGE_COUNT; i++) {
            if (i == page) {
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(_dotX[i], _dotY[i], _dotR + 1);
            } else {
                dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(_dotX[i], _dotY[i], _dotR);
            }
        }
    }

    //! Current split value + whether it is valid.
    private function splitSec() {
        return _e.gps.splitSeconds();
    }

    // ------------------------------------------------------ page 1: overview
    //! Lap time | stroke rate + lap distance | split | heart rate + zones.
    private function drawOverview(dc) {
        var e = _e;
        var white = Graphics.COLOR_WHITE;
        var gray = Graphics.COLOR_LT_GRAY;

        // Top: lap timer (resets on LAP); label doubles as state line.
        var st = stateText();
        if (st.equals("")) {
            Draw.text(dc, _cx, y(0.105), Graphics.FONT_XTINY, "Timer", gray, Draw.JC);
        } else {
            Draw.text(dc, _cx, y(0.105), Graphics.FONT_XTINY, st, stateColor(), Draw.JC);
        }
        Draw.text(dc, _cx, y(0.20), Graphics.FONT_NUMBER_MILD, Fmt.timer(e.lapTimeMs()), white, Draw.JC);

        // Grid lines.
        dc.setPenWidth(2);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        hline(dc, _yTop, _hcTop);
        hline(dc, _yBot, _hcBot);
        dc.drawLine(_cx, _yTop, _cx, _yBot);
        dc.drawLine(_cx - _hcMid, _yMid, _cx, _yMid);
        dc.setPenWidth(1);

        // Left top: current stroke rate.
        var yR = y(0.40);
        if (!e.calibrated) {
            Draw.text(dc, _cellL, yR, Graphics.FONT_MEDIUM, "CAL", Graphics.COLOR_ORANGE, Draw.JC);
        } else if (e.accelOn && e.accelStalled) {
            Draw.text(dc, _cellL, yR, Graphics.FONT_MEDIUM, "ACC", Graphics.COLOR_ORANGE, Draw.JC);
        } else if (e.spm.instValid) {
            Draw.valueUnit(dc, _cellL, yR, Fmt.spm(e.spm.inst), Graphics.FONT_NUMBER_MEDIUM,
                "spm", Graphics.FONT_XTINY, white);
        } else {
            Draw.valueUnit(dc, _cellL, yR, "--", Graphics.FONT_LARGE, "spm", Graphics.FONT_XTINY, white);
        }

        // Left bottom: lap distance (resets on LAP).
        var dv = Fmt.distValue(e.lapDistance(), e.imperial);
        var df = Draw.fitFont(dc, dv, Graphics.FONT_NUMBER_MILD, Graphics.FONT_MEDIUM, _cellLW - 30);
        Draw.valueUnit(dc, _cellL, y(0.61), dv, df, Fmt.distUnit(e.imperial), Graphics.FONT_XTINY, white);

        // Right: split per 500 m.
        Draw.text(dc, _cellR, y(0.365), Graphics.FONT_XTINY, "Split", gray, Draw.JC);
        var sp = splitSec();
        if (Fmt.splitValid(sp)) {
            var s = Fmt.split(sp);
            var f = Draw.fitFont(dc, s, Graphics.FONT_NUMBER_HOT, Graphics.FONT_NUMBER_MEDIUM, _cellRW);
            Draw.text(dc, _cellR, y(0.505), f, s, white, Draw.JC);
        } else {
            Draw.text(dc, _cellR, y(0.505), Graphics.FONT_LARGE, e.gps.hasFix ? "--:--" : "GPS --",
                e.gps.hasFix ? white : Graphics.COLOR_RED, Draw.JC);
        }
        Draw.text(dc, _cellR + (_w * 0.09).toNumber(), y(0.645), Graphics.FONT_XTINY, "/500", gray, Draw.JC);

        // Bottom: heart rate with zone colour + zone gauge.
        drawHeartRate(dc);
    }

    private function drawHeartRate(dc) {
        var e = _e;
        var valid = e.hrValid;
        var zone = valid ? e.hrZone() : 0;
        var col = valid ? Draw.zoneColor(zone) : Graphics.COLOR_DK_GRAY;

        // Heart icon.
        var s = _heartS;
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_heartX - s / 2, _heartY - s / 4, s / 2 + s / 8);
        dc.fillCircle(_heartX + s / 2, _heartY - s / 4, s / 2 + s / 8);
        dc.fillPolygon(_heartPts);

        var hrTxt = valid ? e.hr.toString() : "--";
        var f = valid ? Graphics.FONT_NUMBER_MILD : Graphics.FONT_MEDIUM;
        Draw.text(dc, _heartX + s + (_w * 0.025).toNumber(), _heartY, f, hrTxt, Graphics.COLOR_WHITE, Draw.JL);

        // Zone gauge: 5 segments from 220 deg (lower left) to 320 deg (lower
        // right), counter-clockwise. The current zone is drawn thicker and a
        // white dot marks the position inside that zone.
        var span = 20;
        var gap = 2;
        for (var z = 1; z <= 5; z++) {
            var a0 = 220 + (z - 1) * span + gap / 2;
            var a1 = a0 + span - gap;
            var on = valid && (z == zone);
            dc.setPenWidth(on ? _arcPenOn : _arcPen);
            dc.setColor(valid ? Draw.zoneColor(z) : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(_cx, _cy, _arcR, Graphics.ARC_COUNTER_CLOCKWISE, a0, a1);
            if (on) {
                var frac = e.zones.fractionInZone(e.hr);
                var ang = (a0 + frac * (a1 - a0)) * Tune.DEG2RAD;
                var rr = _arcR - _arcPenOn;
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle((_cx + rr * Math.cos(ang)).toNumber(), (_cy - rr * Math.sin(ang)).toNumber(),
                    _arcPen / 2 + 2);
            }
        }
        dc.setPenWidth(1);
    }

    // --------------------------------------------------- page 2: stroke curve
    //! Boat acceleration per stroke (power proxy): orange = last stroke,
    //! grey = mean of the last N, blue = estimated end of the drive.
    private function drawCurve(dc) {
        var e = _e;
        var c = e.curves;
        Draw.text(dc, _cx, y(0.155), Graphics.FONT_TINY, "Stroke Curve", Graphics.COLOR_WHITE, Draw.JC);
        var mid = (_plotT + _plotB) / 2;
        var half = (_plotB - _plotT) / 2;

        // Axes and separator.
        dc.setPenWidth(2);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(_plotL, _plotT, _plotL, _plotB);
        dc.drawLine(_plotL, mid, _plotR, mid);
        var ySep = y(0.665);
        hline(dc, ySep, Draw.halfChord(_r, ySep - _cy) - (_w * 0.06).toNumber());
        dc.setPenWidth(1);

        var dr = "--";
        if (!c.hasStroke) {
            Draw.text(dc, _cx, mid - half / 2, Graphics.FONT_XTINY,
                e.calibrated ? "Row to see the curve" : "Calibrate first", Graphics.COLOR_LT_GRAY, Draw.JC);
        } else {
            var k = half / c.scale;
            var xd = _plotL + ((_plotR - _plotL) * c.driveFrac).toNumber();
            dc.setPenWidth(2);
            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(xd, _plotT, xd, _plotB);
            if (c.count > 1) {
                dc.setPenWidth(5);
                dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
                plot(dc, c.avg, mid, half, k);
            }
            dc.setPenWidth(3);
            dc.setColor(Graphics.COLOR_ORANGE, Graphics.COLOR_TRANSPARENT);
            plot(dc, c.last, mid, half, k);
            if (e.showSpeedCurve && c.hasSpeed) {
                drawSpeedTrace(dc, c, half);
            }
            dc.setPenWidth(1);
            // Drive : recovery as one number, 1 : x
            dr = "1:" + MathUtil.safeDiv(1.0, c.ratio, 0.0).format("%.1f");
        }

        var xl = _cx - (_w * 0.03).toNumber();
        var xv = _cx + (_w * 0.05).toNumber();
        Draw.text(dc, xl, y(0.745), Graphics.FONT_SMALL, "D/R", Graphics.COLOR_LT_GRAY, Draw.JR);
        Draw.text(dc, xv, y(0.745), Graphics.FONT_MEDIUM, dr, Graphics.COLOR_WHITE, Draw.JL);
        Draw.text(dc, xl, y(0.845), Graphics.FONT_SMALL, "Split", Graphics.COLOR_LT_GRAY, Draw.JR);
        Draw.text(dc, xv, y(0.845), Graphics.FONT_MEDIUM, Fmt.split(splitSec()), Graphics.COLOR_WHITE, Draw.JL);
    }

    private function plot(dc, arr, mid, half, k) {
        var top = mid - half;
        var bot = mid + half;
        var px = _curveX[0];
        var py = clampY((mid - arr[0] * k).toNumber(), top, bot);
        for (var i = 1; i < Tune.CURVE_POINTS; i++) {
            var x = _curveX[i];
            var yy = clampY((mid - arr[i] * k).toNumber(), top, bot);
            dc.drawLine(px, py, x, yy);
            px = x;
            py = yy;
        }
    }

    private function drawSpeedTrace(dc, c, half) {
        var span = c.speedMax - c.speedMin;
        if (span <= 0.05) {
            return;
        }
        dc.setPenWidth(1);
        dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
        var ks = (2.0 * half) / span;
        var px = _curveX[0];
        var py = (_plotB - (c.speed[0] - c.speedMin) * ks).toNumber();
        for (var i = 1; i < Tune.CURVE_POINTS; i++) {
            var x = _curveX[i];
            var yy = (_plotB - (c.speed[i] - c.speedMin) * ks).toNumber();
            dc.drawLine(px, py, x, yy);
            px = x;
            py = yy;
        }
    }

    private function clampY(v, lo, hi) {
        if (v < lo) {
            return lo;
        }
        if (v > hi) {
            return hi;
        }
        return v;
    }

    // ------------------------------------------------------------ page 3: tilt
    //! Bubble level as the rower sees it (facing the stern): top = stern,
    //! bottom = bow, left = starboard, right = port. The bubble floats to
    //! the HIGH side. Bar = roll range during the last stroke.
    private function drawTilt(dc) {
        var e = _e;
        var t = e.tilt;
        var minDim = (_w < _h) ? _w : _h;
        var R = (minDim * 0.29).toNumber();
        var cy = y(0.455);
        dc.setPenWidth(2);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(_cx, cy, R);
        dc.drawCircle(_cx, cy, (R * 0.42).toNumber());
        dc.drawLine(_cx - R, cy, _cx + R, cy);
        dc.drawLine(_cx, cy - R, _cx, cy + R);
        dc.setPenWidth(1);
        var lbl = Graphics.COLOR_LT_GRAY;
        Draw.text(dc, _cx, cy - R - (_h * 0.03).toNumber(), Graphics.FONT_XTINY, "Stern", lbl, Draw.JC);
        Draw.text(dc, _cx, cy + R + (_h * 0.03).toNumber(), Graphics.FONT_XTINY, "Bow", lbl, Draw.JC);

        if (!e.calibrated || !t.valid) {
            Draw.text(dc, _cx, cy + R / 2, Graphics.FONT_XTINY,
                e.calibrated ? "Waiting for data" : "Not calibrated", lbl, Draw.JC);
            return;
        }
        // roll > 0 = starboard down -> port high -> bubble right (+x)
        // pitch > 0 = bow up -> bow high -> bubble down (+y)
        var k = R.toFloat() / Tune.TILT_FULL_SCALE_DEG;
        var bx = t.roll * k;
        var by = t.pitch * k;
        var d = MathUtil.sqrtF(bx * bx + by * by);
        var br = (minDim * 0.045).toNumber();
        var lim = (R - br).toFloat();
        if (d > lim && d > 0.0) {
            bx = bx * lim / d;
            by = by * lim / d;
        }
        var mag = MathUtil.absF(t.roll);
        var col = Graphics.COLOR_GREEN;
        if (mag > Tune.TILT_YELLOW_DEG) {
            col = Graphics.COLOR_RED;
        } else if (mag > Tune.TILT_GREEN_DEG) {
            col = Graphics.COLOR_ORANGE;
        }
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_cx + bx.toNumber(), cy + by.toNumber(), br);

        // Roll range in the last stroke: blue segment from min to max.
        var yb = y(0.885);
        var half = (_w * 0.19).toNumber();
        var fs = Tune.TILT_FULL_SCALE_DEG;
        var ks = half.toFloat() / fs;
        dc.setPenWidth(2);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(_cx - half, yb, _cx + half, yb);
        dc.drawLine(_cx, yb - 5, _cx, yb + 5);
        var x0 = _cx + (MathUtil.clamp(t.rollMin, -fs, fs) * ks).toNumber();
        var x1 = _cx + (MathUtil.clamp(t.rollMax, -fs, fs) * ks).toNumber();
        dc.setPenWidth(6);
        dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x0, yb, (x1 > x0) ? x1 : x0 + 1, yb);
        dc.setPenWidth(1);
        var yl = yb + (_h * 0.035).toNumber();
        Draw.text(dc, _cx - half, yl, Graphics.FONT_XTINY, Fmt.signed1(t.rollMin), lbl, Draw.JC);
        Draw.text(dc, _cx + half, yl, Graphics.FONT_XTINY, Fmt.signed1(t.rollMax), lbl, Draw.JC);
    }

    // ------------------------------------------------------ page 4: essentials
    private function drawEssentials(dc) {
        var e = _e;
        var white = Graphics.COLOR_WHITE;
        var gray = Graphics.COLOR_LT_GRAY;

        Draw.text(dc, _cx, y(0.14), Graphics.FONT_SMALL, "Split", gray, Draw.JC);
        var sp = splitSec();
        if (Fmt.splitValid(sp)) {
            Draw.text(dc, _cx, y(0.315), _bigFont, Fmt.split(sp), white, Draw.JC);
        } else {
            Draw.text(dc, _cx, y(0.315), Graphics.FONT_LARGE, e.gps.hasFix ? "--:--" : "GPS --",
                e.gps.hasFix ? white : Graphics.COLOR_RED, Draw.JC);
        }
        Draw.text(dc, _cx + (_w * 0.25).toNumber(), y(0.445), Graphics.FONT_XTINY, "/500", gray, Draw.JC);

        dc.setPenWidth(2);
        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        var yd = y(0.50);
        hline(dc, yd, Draw.halfChord(_r, 0) - (_w * 0.08).toNumber());
        dc.setPenWidth(1);

        Draw.text(dc, _cx, y(0.575), Graphics.FONT_SMALL, "Rate", gray, Draw.JC);
        if (!e.calibrated) {
            Draw.text(dc, _cx, y(0.735), Graphics.FONT_LARGE, "CAL", Graphics.COLOR_ORANGE, Draw.JC);
        } else if (e.spm.instValid) {
            Draw.text(dc, _cx, y(0.735), _bigFont, Fmt.spm(e.spm.inst), white, Draw.JC);
        } else {
            Draw.text(dc, _cx, y(0.735), Graphics.FONT_LARGE, "--", white, Draw.JC);
        }
        Draw.text(dc, _cx + (_w * 0.20).toNumber(), y(0.865), Graphics.FONT_XTINY, "spm", gray, Draw.JC);
    }
}
