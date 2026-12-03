import Toybox.Lang;
import Toybox.UserProfile;

//! Heart-rate zones as configured on the watch (Garmin Connect user profile),
//! so the colours match what a native activity shows.
//! UserProfile.getHeartRateZones() returns 6 numbers:
//!   [zone1 min, zone1 max, zone2 max, zone3 max, zone4 max, zone5 max]
//! Falls back to 50/60/70/80/90/100 % of HR_MAX_DEFAULT if unavailable.
class HrZones {
    var bounds;
    var fromProfile = false;

    function initialize() {
        bounds = new [6];
        load();
    }

    function load() {
        fromProfile = false;
        var z = null;
        if ((Toybox has :UserProfile) && (UserProfile has :getHeartRateZones)) {
            try {
                z = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
            } catch (e) {
                z = null;
            }
        }
        if (isValid(z)) {
            for (var i = 0; i < 6; i++) {
                bounds[i] = z[i].toNumber();
            }
            fromProfile = true;
        } else {
            setFromMax(Tune.HR_MAX_DEFAULT);
        }
    }

    function setFromMax(maxHr) {
        var f = maxHr.toFloat();
        bounds[0] = (0.5 * f).toNumber();
        bounds[1] = (0.6 * f).toNumber();
        bounds[2] = (0.7 * f).toNumber();
        bounds[3] = (0.8 * f).toNumber();
        bounds[4] = (0.9 * f).toNumber();
        bounds[5] = maxHr.toNumber();
    }

    //! Six ascending, plausible numbers.
    static function isValid(z) {
        if (!(z instanceof Lang.Array) || z.size() < 6) {
            return false;
        }
        var prev = 0;
        for (var i = 0; i < 6; i++) {
            var v = z[i];
            if (!(v instanceof Lang.Number || v instanceof Lang.Float)) {
                return false;
            }
            var n = v.toNumber();
            if (n <= prev || n > Tune.HR_MAX_VALID) {
                return false;
            }
            prev = n;
        }
        return true;
    }

    //! Zone 1..5 (below zone 1 counts as zone 1, above zone 5 max as zone 5).
    function zoneOf(hr) {
        if (hr <= bounds[1]) {
            return 1;
        }
        if (hr <= bounds[2]) {
            return 2;
        }
        if (hr <= bounds[3]) {
            return 3;
        }
        if (hr <= bounds[4]) {
            return 4;
        }
        return 5;
    }

    //! Position inside the current zone, 0.0..1.0 (for the gauge marker).
    function fractionInZone(hr) {
        var z = zoneOf(hr);
        var lo = bounds[z - 1];
        var hi = bounds[z];
        if (z == 1 && hr < lo) {
            return 0.0;
        }
        return MathUtil.clamp(MathUtil.safeDiv(hr - lo, hi - lo, 0.0), 0.0, 1.0);
    }
}
