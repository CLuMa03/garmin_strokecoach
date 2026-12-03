import Toybox.Lang;
import Toybox.Graphics;
import Toybox.WatchUi;

//! Guided two-step calibration screen. The Calibration object owns the state;
//! this view only renders it (redrawn by the app timer).
class CalibrationView extends WatchUi.View {
    private var _e;
    private var _w = 416;
    private var _h = 416;
    private var _cx = 208;
    private var _cy = 208;
    private var _arcR = 200;

    function initialize(engine) {
        View.initialize();
        _e = engine;
    }

    function onLayout(dc) {
        _w = dc.getWidth();
        _h = dc.getHeight();
        _cx = _w / 2;
        _cy = _h / 2;
        var minDim = (_w < _h) ? _w : _h;
        _arcR = minDim / 2 - (minDim * 0.03).toNumber();
    }

    private function y(f) {
        return (_h * f).toNumber();
    }

    private function text(dc, yy, font, str, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_cx, yy, font, str, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        var c = _e.cal;
        var ph = c.phase;
        var white = Graphics.COLOR_WHITE;
        var gray = Graphics.COLOR_LT_GRAY;
        text(dc, y(0.16), Graphics.FONT_XTINY, "CALIBRATION", gray);

        if (ph == Tune.CAL_IDLE) {
            text(dc, y(0.32), Graphics.FONT_SMALL, "Step 1 of 2", Graphics.COLOR_ORANGE);
            text(dc, y(0.45), Graphics.FONT_SMALL, "Hold the boat", white);
            text(dc, y(0.55), Graphics.FONT_SMALL, "level and still", white);
            text(dc, y(0.72), Graphics.FONT_XTINY, "START begin  BACK skip", gray);
        } else if (ph == Tune.CAL_LEVEL) {
            text(dc, y(0.40), Graphics.FONT_MEDIUM, "Hold still...", white);
            text(dc, y(0.55), Graphics.FONT_SMALL, (c.progress() * 100).toNumber().toString() + " %", gray);
            if (!c.message.equals("Hold still")) {
                text(dc, y(0.66), Graphics.FONT_XTINY, c.message, Graphics.COLOR_YELLOW);
            }            drawProgress(dc, c.progress(), Graphics.COLOR_ORANGE);
        } else if (ph == Tune.CAL_LEVEL_OK) {
            text(dc, y(0.30), Graphics.FONT_SMALL, "Level OK", Graphics.COLOR_GREEN);
            text(dc, y(0.42), Graphics.FONT_SMALL, "Step 2: row ~10", Graphics.COLOR_ORANGE);
            text(dc, y(0.52), Graphics.FONT_SMALL, "steady strokes", white);
            text(dc, y(0.62), Graphics.FONT_XTINY, "straight line, 18-26 spm", gray);
            text(dc, y(0.74), Graphics.FONT_XTINY, "START begin", gray);
        } else if (ph == Tune.CAL_ROW) {
            text(dc, y(0.38), Graphics.FONT_MEDIUM, "Rowing...", white);
            text(dc, y(0.50), Graphics.FONT_SMALL, c.rowSeconds().toNumber().toString() + " s", gray);
            text(dc, y(0.64), Graphics.FONT_XTINY,
                c.canFinishRow() ? "START to finish" : "keep rowing", gray);
            drawProgress(dc, c.progress(), Graphics.COLOR_BLUE);
        } else if (ph == Tune.CAL_RESULT) {
            var col = c.pLowConfidence ? Graphics.COLOR_YELLOW : Graphics.COLOR_GREEN;
            text(dc, y(0.30), Graphics.FONT_SMALL, c.message, col);
            text(dc, y(0.42), Graphics.FONT_TINY, "Axis quality " + c.pQuality.format("%.1f"), white);
            text(dc, y(0.51), Graphics.FONT_TINY, "Skew " + c.pSkew.format("%.2f"), white);
            text(dc, y(0.60), Graphics.FONT_TINY, "Surge RMS " + c.pRms.format("%.1f"), white);
            text(dc, y(0.74), Graphics.FONT_XTINY, "START save  BACK cancel", gray);
        } else {
            text(dc, y(0.36), Graphics.FONT_SMALL, "Failed", Graphics.COLOR_RED);
            text(dc, y(0.48), Graphics.FONT_TINY, c.message, white);
            text(dc, y(0.66), Graphics.FONT_XTINY, "START retry  BACK cancel", gray);
        }
        if (_e.accelOn && _e.accelStalled) {
            text(dc, y(0.86), Graphics.FONT_XTINY, "No accel data", Graphics.COLOR_RED);
        } else if (!_e.sensors.available && !_e.simEnabled) {
            text(dc, y(0.86), Graphics.FONT_XTINY, "Accel unavailable", Graphics.COLOR_RED);
        }
    }

    private function drawProgress(dc, p, color) {
        if (p <= 0.0) {
            return;
        }
        dc.setPenWidth(6);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        if (p >= 0.999) {
            dc.drawCircle(_cx, _cy, _arcR);
        } else {
            // 0 deg = 3 o'clock, counter-clockwise positive; start at 12.
            var endDeg = 90 - (360.0 * p).toNumber();
            if (endDeg < 0) {
                endDeg += 360;
            }
            dc.drawArc(_cx, _cy, _arcR, Graphics.ARC_CLOCKWISE, 90, endDeg);
        }
        dc.setPenWidth(1);
    }
}
