import Toybox.Lang;
import Toybox.WatchUi;
import Toybox.System;

//! Button map on the Forerunner 265 (5 buttons + touch), same feel as a
//! native activity:
//!   UP / DOWN (or swipe)  previous / next data screen
//!   START/STOP            idle: start recording
//!                         recording: stop (pause) and open the end screen
//!                         paused: open the end screen (Resume/Save/Discard)
//!   BACK/LAP              recording: LAP (lap time + lap distance restart)
//!                         paused: open the end screen
//!                         idle: exit the app
//!   hold UP (MENU)        setup menu (calibrate, status, invert, units...)
//! Screen taps are swallowed so a wet finger cannot stop the recording.
//! Tells physical button presses apart from touch.
//!
//! On the FR265 a tap on the screen also produces the "select" behaviour
//! (= START) and a sideways swipe the "back" behaviour (= LAP), and which
//! key code the START button reports differs between devices. So instead
//! of matching key codes, every physical key press is time-stamped in
//! onKeyPressed(), and a select/back only counts if a button was pressed
//! just before it. If the device never reports key presses at all, it
//! falls back to ignoring select/back that directly follow a touch.
class KeyFilter {
    var keyEventsWork = false;
    private var _keyMs = -100000;
    private var _touchMs = -100000;

    function initialize() {
    }

    function keyPressed() {
        keyEventsWork = true;
        _keyMs = System.getTimer();
    }

    function touched() {
        _touchMs = System.getTimer();
    }

    //! True if the current select/back behaviour came from a button.
    function fromButton() {
        var now = System.getTimer();
        if (now - _keyMs <= Tune.KEY_WINDOW_MS) {
            _keyMs = -100000; // one press = one action
            return true;
        }
        if (keyEventsWork) {
            return false; // keys are reported, none was pressed: it was touch
        }
        return (now - _touchMs) > Tune.KEY_WINDOW_MS;
    }
}

class MainDelegate extends WatchUi.BehaviorDelegate {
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
        return false; // let the normal behaviours run
    }

    function onTap(clickEvent) {
        _keys.touched();
        return true;
    }

    function onSwipe(swipeEvent) {
        _keys.touched();
        return false; // swipe up/down still changes the screen
    }

    function onNextPage() {
        _view.nextPage();
        WatchUi.requestUpdate();
        return true;
    }

    function onPreviousPage() {
        _view.prevPage();
        WatchUi.requestUpdate();
        return true;
    }

    //! START/STOP (ignored when it came from a screen tap).
    function onSelect() {
        if (!_keys.fromButton()) {
            return true;
        }
        var st = _e.recorder.state;
        if (st == Tune.REC_IDLE) {
            _e.startRecording();
        } else if (st == Tune.REC_ON) {
            _e.pauseRecording();
            Menus.pushEnd(_e);
        } else {
            Menus.pushEnd(_e);
        }
        WatchUi.requestUpdate();
        return true;
    }

    //! BACK/LAP (ignored when it came from a swipe).
    function onBack() {
        if (!_keys.fromButton()) {
            return true;
        }
        var st = _e.recorder.state;
        if (st == Tune.REC_ON) {
            _e.lap();
            WatchUi.requestUpdate();
            return true;
        }
        if (st == Tune.REC_PAUSED) {
            Menus.pushEnd(_e);
            return true;
        }
        return false; // idle: let the system close the app
    }

    function onMenu() {
        Menus.pushSettings(_e);
        return true;
    }
}

//! View/menu builders and small shared actions.
module Menus {

    function pushEnd(engine) {
        var v = new EndView(engine);
        WatchUi.pushView(v, new EndDelegate(v, engine), WatchUi.SLIDE_UP);
    }

    function pushSettings(engine) {
        var m = new WatchUi.Menu2({ :title => "Rowing setup" });
        m.addItem(new WatchUi.MenuItem("Calibrate", engine.calibrated ? "Calibrated" : "Required",
            :calibrate, null));
        m.addItem(new WatchUi.MenuItem("Status", "sensors, calibration", :status, null));
        m.addItem(new WatchUi.ToggleMenuItem("Invert surge", null, :invertSurge, engine.invertSurge, null));
        m.addItem(new WatchUi.ToggleMenuItem("Invert roll", null, :invertRoll, engine.invertRoll, null));
        m.addItem(new WatchUi.MenuItem("SPM avg window", engine.avgWindow.toString() + " strokes",
            :avgWindow, null));
        m.addItem(new WatchUi.MenuItem("Curve overlay", engine.overlayCount.toString() + " strokes",
            :overlay, null));
        m.addItem(new WatchUi.ToggleMenuItem("Imperial units", null, :units, engine.imperial, null));
        m.addItem(new WatchUi.ToggleMenuItem("Speed curve", null, :speedCurve, engine.showSpeedCurve, null));
        m.addItem(new WatchUi.MenuItem("Reset calibration", null, :resetCal, null));
        if (SimFactory.isAvailable()) {
            m.addItem(new WatchUi.ToggleMenuItem("Simulation", "debug build", :sim, engine.simEnabled, null));
            m.addItem(new WatchUi.MenuItem("Sim SPM", engine.simSpmLabel(), :simSpm, null));
        }
        WatchUi.pushView(m, new SettingsMenuDelegate(engine), WatchUi.SLIDE_UP);
    }

    function pushCalibration(engine) {
        engine.cal.cancel();
        WatchUi.pushView(new CalibrationView(engine), new CalibrationDelegate(engine, false),
            WatchUi.SLIDE_LEFT);
    }

    function pushStatus(engine) {
        WatchUi.pushView(new StatusView(engine), new StatusDelegate(), WatchUi.SLIDE_LEFT);
    }

    function nextAvgWindow(n) {
        if (n < 5) {
            return 5;
        }
        if (n < 10) {
            return 10;
        }
        if (n < 15) {
            return 15;
        }
        if (n < 20) {
            return 20;
        }
        if (n < 30) {
            return 30;
        }
        return 5;
    }

    function nextOverlay(n) {
        if (n < 3) {
            return 3;
        }
        if (n < 5) {
            return 5;
        }
        if (n < 10) {
            return 10;
        }
        return 1;
    }

    function toast(msg) {
        if (WatchUi has :showToast) {
            WatchUi.showToast(msg, null);
        }
    }

    //! After Save/Discard the app closes, like a native activity returning
    //! to the watch face. onStop() then has nothing left to save.
    function exitApp() {
        System.exit();
    }
}

class SettingsMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _e;

    function initialize(engine) {
        Menu2InputDelegate.initialize();
        _e = engine;
    }

    //! Menu2 hands every item over as a plain MenuItem; only ToggleMenuItem
    //! has isEnabled(), so check the type and cast before calling it.
    private function toggleEnabled(item) as Boolean {
        if (item instanceof WatchUi.ToggleMenuItem) {
            return (item as WatchUi.ToggleMenuItem).isEnabled();
        }
        return false;
    }

    function onSelect(item) {
        var id = item.getId();
        if (id == :calibrate) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            Menus.pushCalibration(_e);
            return;
        } else if (id == :status) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            Menus.pushStatus(_e);
            return;
        } else if (id == :invertSurge) {
            Settings.setValue("invertSurge", toggleEnabled(item));
        } else if (id == :invertRoll) {
            Settings.setValue("invertRoll", toggleEnabled(item));
        } else if (id == :avgWindow) {
            var v = Menus.nextAvgWindow(_e.avgWindow);
            Settings.setValue("avgWindow", v);
            item.setSubLabel(v.toString() + " strokes");
        } else if (id == :overlay) {
            var v = Menus.nextOverlay(_e.overlayCount);
            Settings.setValue("overlayCount", v);
            item.setSubLabel(v.toString() + " strokes");
        } else if (id == :units) {
            Settings.setValue("units", toggleEnabled(item) ? 1 : 0);
        } else if (id == :speedCurve) {
            Settings.setValue("speedCurve", toggleEnabled(item));
        } else if (id == :resetCal) {
            _e.resetCalibration();
            item.setSubLabel("Cleared");
        } else if (id == :sim) {
            _e.setSimulation(toggleEnabled(item));
        } else if (id == :simSpm) {
            _e.cycleSimSpm();
            item.setSubLabel(_e.simSpmLabel());
        }
        _e.applySettings();
        WatchUi.requestUpdate();
    }
}

class DiscardConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var _e;

    function initialize(engine) {
        ConfirmationDelegate.initialize();
        _e = engine;
    }

    function onResponse(response) {
        if (response == WatchUi.CONFIRM_YES) {
            _e.discardSession();
            Menus.toast("Discarded");
            Menus.exitApp();
        }
        return true;
    }
}

//! Calibration screen input: START advances, BACK cancels.
//! isRoot = true when the app opened straight into calibration (first run);
//! then finishing or cancelling switches to the data screens instead of
//! popping (popping the root view would close the app).
class CalibrationDelegate extends WatchUi.BehaviorDelegate {
    private var _e;
    private var _isRoot = false;
    private var _keys;

    function initialize(engine, isRoot) {
        BehaviorDelegate.initialize();
        _e = engine;
        _isRoot = isRoot;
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

    //! START advances (a tap can't skip a calibration step).
    function onSelect() {
        if (!_keys.fromButton()) {
            return true;
        }
        var c = _e.cal;
        var ph = c.phase;
        _e.armSensorRetry();
        if (ph == Tune.CAL_IDLE || ph == Tune.CAL_FAILED) {
            c.beginLevel();
        } else if (ph == Tune.CAL_LEVEL_OK) {
            c.beginRow();
        } else if (ph == Tune.CAL_ROW) {
            if (c.canFinishRow()) {
                c.finishRow();
            }
        } else if (ph == Tune.CAL_RESULT) {
            if (c.commit()) {
                _e.applyCalibration();
                Menus.toast("Calibration saved");
            }
            _e.updateSensorPower();
            leave();
            return true;
        }
        _e.updateSensorPower();
        WatchUi.requestUpdate();
        return true;
    }

    //! BACK cancels.
    function onBack() {
        if (!_keys.fromButton()) {
            return true;
        }
        _e.cal.cancel();
        _e.updateSensorPower();
        leave();
        return true;
    }

    //! Hold UP during first-run calibration still reaches the setup menu
    //! (e.g. to turn on Simulation before calibrating in the simulator).
    function onMenu() {
        Menus.pushSettings(_e);
        return true;
    }

    private function leave() {
        if (_isRoot) {
            var v = new MainView(_e);
            WatchUi.switchToView(v, new MainDelegate(v, _e), WatchUi.SLIDE_LEFT);
        } else {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
    }
}
