import Toybox.Lang;
import Toybox.Application;

//! Typed, exception-safe access to properties.xml values (user settings)
//! and to Application.Storage flags. Properties.getValue throws if a key is
//! missing (e.g. after an app update), so every read has a default.
module Settings {

    function getNumber(key, def, lo, hi) {
        var v = null;
        try {
            v = Application.Properties.getValue(key);
        } catch (e) {
            v = null;
        }
        var n = def;
        if (v instanceof Lang.Number) {
            n = v;
        } else if (v instanceof Lang.Float || v instanceof Lang.Double || v instanceof Lang.Long) {
            n = v.toNumber();
        }
        if (n < lo) {
            n = lo;
        }
        if (n > hi) {
            n = hi;
        }
        return n;
    }

    function getBool(key, def) {
        var v = null;
        try {
            v = Application.Properties.getValue(key);
        } catch (e) {
            v = null;
        }
        if (v instanceof Lang.Boolean) {
            return v;
        }
        return def;
    }

    function setValue(key, value) {
        try {
            Application.Properties.setValue(key, value);
        } catch (e) {
            // Type mismatch or storage full: keep the in-memory value only.
        }
    }

    function getStored(key, def) {
        var v = null;
        try {
            v = Application.Storage.getValue(key);
        } catch (e) {
            v = null;
        }
        return (v == null) ? def : v;
    }

    function setStored(key, value) {
        try {
            Application.Storage.setValue(key, value);
        } catch (e) {
            // ignore
        }
    }
}
