import Toybox.Lang;
import Toybox.Application;
import Toybox.WatchUi;
import Toybox.Timer;

//! Application entry point (manifest entry="RowingApp").
//!
//! Lifecycle: sensors are owned by the app, not by a view. Views get
//! onHide() whenever a menu is pushed over them, so tying sensors to
//! onShow/onHide would drop data while the user changes a setting. The app
//! timer drives engine.tick() (GPS staleness, timeouts, FIT fields) and the
//! screen refresh.
class RowingApp extends Application.AppBase {
    var engine = null;
    var recorder = null;
    private var _timer = null;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        recorder = new SessionRecorder();
        engine = new RowingEngine(recorder);
        engine.updateSensorPower(); // GPS starts acquiring; accel stays off until START
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), Tune.UI_TICK_MS, true);
    }

    function onStop(state) {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
        if (engine != null) {
            try {
                engine.shutdown(); // sensors off, GPS off, auto-save/discard
            } catch (e) {
                // Nothing more we can do while exiting.
            }
        }
    }

    //! First run (no stored calibration): open straight into calibration;
    //! afterwards the app always opens on the overview screen.
    function getInitialView() {
        if (!engine.calibrated) {
            engine.cal.cancel();
            return [new CalibrationView(engine), new CalibrationDelegate(engine, true)];
        }
        var view = new MainView(engine);
        return [view, new MainDelegate(view, engine)];
    }

    //! Settings changed in Garmin Connect / Express while the app runs.
    function onSettingsChanged() {
        if (engine != null) {
            engine.applySettings();
        }
        WatchUi.requestUpdate();
    }

    function onTick() as Void {
        try {
            engine.tick();
        } catch (e) {
            // Keep the UI alive even if one tick fails.
        }
        WatchUi.requestUpdate();
    }
}
