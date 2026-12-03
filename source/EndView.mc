import Toybox.Lang;
import Toybox.Graphics;
import Toybox.WatchUi;
import Toybox.System;

//! Shown when the activity is stopped (START/STOP while recording), like the
//! end-of-run screen of a native activity:
//!   top:    session stats that rotate every END_ROTATE_MS
//!           (avg HR, avg stroke rate, avg split, distance, time)
//!   bottom: Resume / Save / Discard, UP/DOWN to choose, START to confirm.
class EndView extends WatchUi.View {
    var selected = 0;
    private var _e;
    private var _w = 416;
    private var _h = 416;
    private var _cx = 208;
    private var _r = 208;
    private var _itemY;
    private var _playPts;
    private var _savePts;
    private var _iconX = 0;
    private var _textX = 0;
    private var _iconS = 8;
    private var _labels;

    function initialize(engine) {
        View.initialize();
        _e = engine;
        _itemY = new [3];
        for (var i = 0; i < 3; i++) {
            _itemY[i] = 0;
        }
        _playPts = [[0, 0], [0, 0], [0, 0]];
        _savePts = [[0, 0], [0, 0], [0, 0]];
        _labels = ["Resume", "Save", "Discard"];
    }

    function itemCount() {
        return 3;
    }

    function onLayout(dc) {
        _w = dc.getWidth();
        _h = dc.getHeight();
        _cx = _w / 2;
        var minDim = (_w < _h) ? _w : _h;
        _r = minDim / 2;
        _itemY[0] = (_h * 0.47).toNumber();
        _itemY[1] = (_h * 0.62).toNumber();
        _itemY[2] = (_h * 0.77).toNumber();
        _iconS = (minDim * 0.022).toNumber();
        if (_iconS < 4) {
            _iconS = 4;
        }
        _iconX = (_w * 0.30).toNumber();
        _textX = (_w * 0.37).toNumber();
        var s = _iconS;
        // Play triangle (Resume).
        _playPts[0][0] = _iconX - s;
        _playPts[0][1] = _itemY[0] - s;
        _playPts[1][0] = _iconX - s;
        _playPts[1][1] = _itemY[0] + s;
        _playPts[2][0] = _iconX + s;
        _playPts[2][1] = _itemY[0];
        // Download arrow head (Save).
        _savePts[0][0] = _iconX - s;
        _savePts[0][1] = _itemY[1] - s / 4;
        _savePts[1][0] = _iconX + s;
        _savePts[1][1] = _itemY[1] - s / 4;
        _savePts[2][0] = _iconX;
        _savePts[2][1] = _itemY[1] + s / 2 + s / 4;
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        try {
            drawStats(dc);
            drawItems(dc);
        } catch (e) {
            Draw.text(dc, _cx, _h / 2, Graphics.FONT_SMALL, "Draw error", Graphics.COLOR_RED, Draw.JC);
        }
    }

    private function drawStats(dc) {
        var e = _e;
        var idx = (System.getTimer() / Tune.END_ROTATE_MS) % 5;
        var label = "";
        var value = "--";
        var unit = "";
        var valid = false;
        if (idx == 0) {
            label = "Avg HR";
            var a = e.avgHr();
            valid = a > 0;
            value = valid ? a.toString() : "--";
            unit = "bpm";
        } else if (idx == 1) {
            label = "Avg Stroke Rate";
            valid = e.spm.totalStrokes > 0;
            value = valid ? Fmt.f1(e.spm.sessionAvg) : "--";
            unit = "spm";
        } else if (idx == 2) {
            label = "Avg Split";
            var s = e.avgSplitSeconds();
            valid = Fmt.splitValid(s);
            value = Fmt.split(s);
            unit = "/500";
        } else if (idx == 3) {
            label = "Distance";
            var d = e.totalDistance();
            valid = true;
            value = Fmt.distValue(d, e.imperial);
            unit = Fmt.distUnit(e.imperial);
        } else {
            label = "Time";
            valid = true;
            value = Fmt.duration(e.elapsedMs());
            unit = "";
        }
        var yl = (_h * 0.12).toNumber();
        var yv = (_h * 0.235).toNumber();
        Draw.text(dc, _cx, yl, Graphics.FONT_XTINY, label, Graphics.COLOR_LT_GRAY, Draw.JC);
        var f = valid ? Graphics.FONT_NUMBER_MEDIUM : Graphics.FONT_LARGE;
        if (unit.equals("")) {
            Draw.text(dc, _cx, yv, f, value, Graphics.COLOR_WHITE, Draw.JC);
        } else {
            Draw.valueUnit(dc, _cx, yv, value, f, unit, Graphics.FONT_XTINY, Graphics.COLOR_WHITE);
        }

        // Rotation indicator: 5 small dots under the value.
        var yd = (_h * 0.315).toNumber();
        var step = (_w * 0.03).toNumber();
        for (var i = 0; i < 5; i++) {
            dc.setColor(i == idx ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(_cx + (i - 2) * step, yd, 2);
        }

        var ySep = (_h * 0.37).toNumber();
        var hc = Draw.halfChord(_r, ySep - _h / 2);
        dc.setPenWidth(2);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(_cx - hc, ySep, _cx + hc, ySep);
        dc.setPenWidth(1);
    }

    private function drawItems(dc) {
        var rowH = (_h * 0.12).toNumber();
        for (var i = 0; i < 3; i++) {
            var yy = _itemY[i];
            var sel = (i == selected);
            if (sel) {
                dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
                var x0 = (_w * 0.20).toNumber();
                dc.fillRoundedRectangle(x0, yy - rowH / 2, _w - 2 * x0, rowH, rowH / 2);
            }
            var col = sel ? Graphics.COLOR_WHITE : Graphics.COLOR_LT_GRAY;
            drawIcon(dc, i, col);
            Draw.text(dc, _textX, yy, Graphics.FONT_SMALL, _labels[i], col, Draw.JL);
        }
    }

    private function drawIcon(dc, i, col) {
        var s = _iconS;
        var yy = _itemY[i];
        dc.setColor(i == 2 ? Graphics.COLOR_RED : col, Graphics.COLOR_TRANSPARENT);
        if (i == 0) {
            dc.fillPolygon(_playPts);
        } else if (i == 1) {
            dc.setPenWidth(3);
            dc.drawLine(_iconX, yy - s - s / 4, _iconX, yy);
            dc.fillPolygon(_savePts);
            dc.drawLine(_iconX - s, yy + s + s / 4, _iconX + s, yy + s + s / 4);
            dc.setPenWidth(1);
        } else {
            dc.setPenWidth(3);
            dc.drawLine(_iconX - s, yy - s, _iconX + s, yy + s);
            dc.drawLine(_iconX - s, yy + s, _iconX + s, yy - s);
            dc.setPenWidth(1);
        }
    }
}

//! Input for the end screen. UP/DOWN select, START confirms.
//! BACK returns to the (still paused) data screens.
class EndDelegate extends WatchUi.BehaviorDelegate {
    private var _view;
    private var _e;
    private var _keys;

    function initialize(view, engine) {
        BehaviorDelegate.initialize();
        _view = view;
        _e = engine;
        _keys = new KeyFilter();
    }

    function onKeyPressed(keyEvent) {
        _keys.keyPressed();
        return false;
    }

    function onTap(clickEvent) {
        _keys.touched();
        return true;
    }

    function onSwipe(swipeEvent) {
        _keys.touched();
        return false;
    }

    function onNextPage() {
        _view.selected = (_view.selected + 1) % _view.itemCount();
        WatchUi.requestUpdate();
        return true;
    }

    function onPreviousPage() {
        _view.selected = (_view.selected + _view.itemCount() - 1) % _view.itemCount();
        WatchUi.requestUpdate();
        return true;
    }

    //! START runs the selected item (a tap must never save or discard).
    function onSelect() {
        if (!_keys.fromButton()) {
            return true;
        }
        var s = _view.selected;
        if (s == 0) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _e.resumeRecording();
        } else if (s == 1) {
            var ok = _e.saveSession();
            Menus.toast(ok ? "Activity saved" : "Save failed");
            Menus.exitApp();
        } else {
            WatchUi.pushView(new WatchUi.Confirmation("Discard activity?"),
                new DiscardConfirmDelegate(_e), WatchUi.SLIDE_IMMEDIATE);
        }
        return true;
    }

    //! BACK returns to the (still paused) data screens.
    function onBack() {
        if (!_keys.fromButton()) {
            return true;
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}
