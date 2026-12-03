import Toybox.Lang;
import Toybox.Graphics;
import Toybox.WatchUi;

//! Calibration / sensor / settings status (menu: hold UP > Status).
//! Moved out of the page rotation to keep the rowing screens uncluttered.
class StatusView extends WatchUi.View {
    private var _e;
    private var _w = 416;
    private var _h = 416;
    private var _cx = 208;

    function initialize(engine) {
        View.initialize();
        _e = engine;
    }

    function onLayout(dc) {
        _w = dc.getWidth();
        _h = dc.getHeight();
        _cx = _w / 2;
    }

    private function y(f) {
        return (_h * f).toNumber();
    }

    private function line(dc, f, str, color) {
        Draw.text(dc, _cx, y(f), Graphics.FONT_TINY, str, color, Draw.JC);
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        var e = _e;
        var c = e.cal;
        var white = Graphics.COLOR_WHITE;
        Draw.text(dc, _cx, y(0.14), Graphics.FONT_XTINY, "STATUS", Graphics.COLOR_LT_GRAY, Draw.JC);
        if (e.calibrated) {
            line(dc, 0.235, "Cal OK  axis q " + c.quality.format("%.0f"), Graphics.COLOR_GREEN);
            var weak = MathUtil.absF(c.skew) < Tune.CAL_MIN_SKEW;
            var sk = "Sign skew " + c.skew.format("%.2f");
            line(dc, 0.32, weak ? sk + " CHECK" : sk, weak ? Graphics.COLOR_YELLOW : white);
        } else {
            line(dc, 0.275, "NOT CALIBRATED", Graphics.COLOR_RED);
        }
        line(dc, 0.405, "Surge " + (e.invertSurge ? "INVERTED" : "auto") + "  Roll " + (e.invertRoll ? "inv" : "std"),
            white);
        var acc;
        if (e.simEnabled) {
            acc = "Accel SIM " + e.fs + " Hz";
        } else if (!e.sensors.available) {
            acc = "Accel unavailable";
        } else {
            acc = "Accel " + e.fs + " Hz" + (e.sensors.maxRate > 0 ? " (max " + e.sensors.maxRate + ")" : "")
                + (e.accelOn ? " on" : " off");
        }
        line(dc, 0.49, acc, white);
        line(dc, 0.575, "Avg N " + e.avgWindow + "  Overlay " + e.overlayCount, white);
        line(dc, 0.66, (e.imperial ? "Imperial" : "Metric") + "  GPS " + e.gps.qualityText(), white);
        var z = e.zones.bounds;
        line(dc, 0.745, "HR zones " + z[1] + "/" + z[2] + "/" + z[3] + "/" + z[4]
            + (e.zones.fromProfile ? "" : " (default)"), white);
        if (e.simEnabled) {
            Draw.text(dc, _cx, y(0.83), Graphics.FONT_XTINY, "Sim " + e.simSpmLabel(), Graphics.COLOR_ORANGE, Draw.JC);
        } else if (!e.lastError.equals("")) {
            Draw.text(dc, _cx, y(0.83), Graphics.FONT_XTINY, e.lastError, Graphics.COLOR_ORANGE, Draw.JC);
        }
        Draw.text(dc, _cx, y(0.905), Graphics.FONT_XTINY, "BACK to return", Graphics.COLOR_LT_GRAY, Draw.JC);
    }
}

class StatusDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onBack() {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }

    function onSelect() {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }

    function onTap(clickEvent) {
        return true;
    }
}
