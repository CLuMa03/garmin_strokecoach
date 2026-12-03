import Toybox.Lang;
import Toybox.Sensor;

//! Owns the high-rate accelerometer listener.
//!
//! Delivery is batched: with :period = 1 the system calls onData() once per
//! second with ~fs samples per axis, so every derived value lags real time by
//! up to ~1 s (+ processing). All timing inside the DSP therefore uses the
//! sample index, never the wall clock.
class SensorManager {
    var sampleRate = Tune.FS_BASELINE;
    var maxRate = 0;            // what getMaxSampleRate() reported (0 = unknown)
    var available = true;       // false if the API is missing or registration failed
    var running = false;
    var lastError = "";
    private var _engine;

    function initialize(engine) {
        _engine = engine;
        available = (Sensor has :registerSensorDataListener);
        sampleRate = chooseRate();
    }

    //! Highest supported rate, clamped to [FS_MIN, FS_CAP].
    function chooseRate() {
        var r = Tune.FS_BASELINE;
        if (Sensor has :getMaxSampleRate) {
            try {
                var m = Sensor.getMaxSampleRate();
                if (m != null && m > 0) {
                    maxRate = m;
                    r = m;
                }
            } catch (e) {
                maxRate = 0;
            }
        }
        if (r > Tune.FS_CAP) {
            r = Tune.FS_CAP;
        }
        if (r < Tune.FS_MIN) {
            r = Tune.FS_MIN;
        }
        return r;
    }

    //! Registers the listener. If the chosen rate is rejected, retries once at
    //! the 25 Hz baseline; the engine checks sampleRate afterwards and rebuilds
    //! its filters if it changed.
    function start() {
        if (running) {
            return true;
        }
        if (!(Sensor has :registerSensorDataListener)) {
            available = false;
            lastError = "No accel API";
            return false;
        }
        if (tryRegister(sampleRate)) {
            return true;
        }
        if (sampleRate != Tune.FS_BASELINE && tryRegister(Tune.FS_BASELINE)) {
            sampleRate = Tune.FS_BASELINE;
            return true;
        }
        available = false;
        return false;
    }

    private function tryRegister(rate) {
        var opts = {
            :period => Tune.SENSOR_PERIOD_S,
            :accelerometer => {
                :enabled => true,
                :sampleRate => rate
            }
        };
        try {
            Sensor.registerSensorDataListener(method(:onData), opts);
            running = true;
            available = true;
            lastError = "";
        } catch (e) {
            running = false;
            var msg = e.getErrorMessage();
            lastError = (msg != null) ? msg : "Accel error";
        }
        return running;
    }

    function stop() {
        if (!running) {
            return;
        }
        try {
            Sensor.unregisterSensorDataListener();
        } catch (e) {
            // Nothing useful to do: we are shutting the listener down anyway.
        }
        running = false;
    }

    //! Sensor callback. Must stay cheap and allocation-free: it only unpacks
    //! the arrays the system already allocated and hands them to the engine.
    function onData(data as Sensor.SensorData) as Void {
        try {
            if (data == null) {
                return;
            }
            var acc = data.accelerometerData;
            if (acc == null) {
                return;
            }
            var xs = acc.x;
            var ys = acc.y;
            var zs = acc.z;
            if (xs == null || ys == null || zs == null) {
                return;
            }
            var n = xs.size();
            if (ys.size() < n) {
                n = ys.size();
            }
            if (zs.size() < n) {
                n = zs.size();
            }
            if (n > 0) {
                _engine.onAccelBatch(xs, ys, zs, n);
            }
        } catch (e) {
            lastError = "Accel callback";
        }
    }
}
