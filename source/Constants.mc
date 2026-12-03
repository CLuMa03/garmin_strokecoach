import Toybox.Lang;

//! Every tunable number in the app lives here (see README "Tuning table").
//! All physical quantities are SI: m/s^2, seconds, Hz, degrees for display.
//! Float literals are written with a decimal point on purpose: Monkey C uses
//! integer division for Number/Number, so constants used in maths must be Float.
module Tune {

    // ---------------------------------------------------------------- physics
    const G_MS2 = 9.80665;            // 1 g in m/s^2
    const MILLIG_TO_MS2 = 0.00980665; // accelerometer reports milli-g
    const RAD2DEG = 57.2957795;
    const DEG2RAD = 0.0174532925;

    // ----------------------------------------------------------------- sensor
    const FS_BASELINE = 25;           // Hz: used if getMaxSampleRate() is missing/fails
    const FS_MIN = 10;                // Hz: never run slower than this
    const FS_CAP = 100;               // Hz: upper bound we accept from getMaxSampleRate()
    const SENSOR_PERIOD_S = 1;        // batch length in s (API allows 1..4); 1 = lowest latency
    const SENSOR_STALL_MS = 3500;     // no batch for this long => show "ACC --"

    // ---------------------------------------------------------------- filters
    const BIQUAD_Q = 0.7071;          // Butterworth
    const DET_HP_HZ = 0.12;           // detection band-pass, high edge removes gravity/pitch drift
    const DET_LP_HZ = 2.5;            // detection band-pass, low edge removes vibration/chop
    const CURVE_LP_HZ = 6.0;          // curve + catch-timing signal (keeps the sharp catch dip)
    const ROLL_LP_HZ = 1.5;           // per-sample roll used for min/max roll in a stroke
    const FUSION_HP_HZ = 0.05;        // accel leg of the speed complementary filter

    // ------------------------------------------------------- stroke detection
    // Method: hysteresis on the drive hump of the band-passed surge signal,
    // then the catch is the minimum of the 6 Hz curve signal just before it.
    const SPM_MIN = 10.0;
    const SPM_MAX = 60.0;
    const DRIVE_HI_FRAC = 0.45;       // enter drive when d > 0.45 * adaptive drive amplitude
    const DRIVE_EXIT_RATIO = 0.33;    // leave drive when d < 0.33 * enter level (hysteresis)
    const REFRACTORY_FRAC = 0.55;     // min gap between drives = max(60/SPM_MAX, 0.55*last interval)
    const AMP_POS_DEFAULT = 2.0;      // m/s^2: drive amplitude seed when uncalibrated
    const AMP_FLOOR = 0.5;            // m/s^2: lowest enter level (noise guard)
    const AMP_EMA = 0.3;              // amplitude adaptation per stroke
    const AMP_STEP_DOWN = 0.5;        // one stroke can lower the estimate to at most 0.5x
    const AMP_STEP_UP = 3.0;          // one stroke can raise the estimate to at most 3x
    const AMP_DECAY_START_S = 3.0;    // start decaying amplitude after this long without a stroke
    const AMP_HALF_LIFE_S = 3.0;      // amplitude half-life while decaying
    const DECAY_FLOOR_FRAC = 0.3;     // never decay below 0.3 * calibrated seed
    const DETECTOR_RESET_S = 6.6;     // detector state reset (>= 1.1*60/SPM_MIN so 10 spm still works)
    const NO_STROKE_TIMEOUT_S = 5.0;  // UI shows "--" and rolling average resets
    const CATCH_LOOKBACK_S = 0.9;     // search window for the catch before the drive peak...
    const LOOKBACK_MAX_FRAC = 0.5;    // ...but never more than half the last stroke interval

    // --------------------------------------------------------- stroke metrics
    const CURVE_POINTS = 100;         // time-normalised resample length
    const OVERLAY_MAX = 10;           // max strokes in the averaged overlay (preallocated)
    const OVERLAY_DEFAULT = 5;
    const DRIVE_PEAK_SEARCH_FRAC = 0.65; // drive peak must be in the first 65 % of the cycle
    const DRIVE_FRAC_MIN = 0.15;
    const DRIVE_FRAC_MAX = 0.75;
    const DRIVE_FRAC_DEFAULT = 0.35;  // used when no zero crossing is found
    const CURVE_MIN_SCALE = 1.0;      // m/s^2: minimum half-height of the curve plot
    const SUM_RECOMPUTE_EVERY = 50;   // strokes between exact re-sums of the overlay average

    // --------------------------------------------------------------------- SPM
    const AVG_WINDOW_DEFAULT = 10;
    const AVG_WINDOW_MIN = 2;
    const AVG_WINDOW_MAX = 30;        // preallocated interval ring size

    // -------------------------------------------------------------------- tilt
    const TILT_STROKE_ALPHA = 0.35;   // EMA over per-stroke tilt values
    const TILT_FALLBACK_S = 3.0;      // window used when not rowing (no stroke boundaries)
    const TILT_RHYTHM_MAX_S = 7.0;    // safety close of a cycle while in rhythm
    const TILT_FULL_SCALE_DEG = 5.0;  // bubble level full scale
    const TILT_GREEN_DEG = 1.0;
    const TILT_YELLOW_DEG = 2.5;

    // --------------------------------------------------------------------- GPS
    const GPS_LOST_MS = 3000;         // no usable fix for this long => "GPS --"
    const GPS_SPEED_ALPHA = 0.5;      // EMA on displayed speed
    const GPS_MIN_SPEED = 0.3;        // m/s: below this the split is "--"
    const GPS_MAX_SPEED = 12.0;       // m/s: reject absurd speeds
    const GPS_MAX_DT_S = 3.0;         // don't integrate distance across longer gaps
    const GPS_ON_WHEN_IDLE = true;    // keep GPS acquiring before START / while paused

    // ------------------------------------------------------------- speed fusion
    const FUSION_GAIN = 0.15;         // complementary filter correction per GPS fix

    // -------------------------------------------------------------- calibration
    const CAL_LEVEL_S = 3.0;
    const CAL_STILL_STD = 0.5;        // m/s^2: max std of 0.2 s block means while "level & still"
    const CAL_BLOCK_S = 0.2;          // block length for the stillness test (averages out noise)
    const CAL_LEVEL_SETTLE_S = 1.0;   // ignore the first second (START button press)
    const CAL_LEVEL_TIMEOUT_S = 15.0; // keep retrying windows this long before failing
    const CAL_MIN_VALID_MS2 = 2.0;    // samples with |a| below this are sensor start-up junk    
    const CAL_G_TOL = 1.5;            // m/s^2: |mean| must be within g +- this
    const CAL_SETTLE_S = 0.5;         // samples ignored at the start of the rowing step
    const CAL_ROW_MIN_S = 12.0;       // START may finish the rowing step after this
    const CAL_ROW_MAX_S = 30.0;       // rowing step auto-finishes here (~10 strokes at 20 spm)
    const CAL_MIN_RMS = 0.35;         // m/s^2: less horizontal energy => "no rowing detected"
    const CAL_MIN_PCA_RATIO = 1.4;    // major/minor eigenvalue ratio needed for a clear axis
    const CAL_MIN_SKEW = 0.15;        // |skewness| below this => sign flagged as uncertain
    const CAL_PRE_LP_HZ = 8.0;        // light anti-vibration filter before PCA/skewness
    const CAL_AMP_FROM_RMS = 1.2;     // drive amplitude seed = 1.2 * surge RMS
    const STORAGE_CAL_KEY = "cal_v1";
    const STORAGE_SIM_KEY = "sim_v1";
    const STORAGE_SIM_SPM_KEY = "simSpm_v1";

    // ------------------------------------------------------------------- UI
    const UI_TICK_MS = 500;
    const PAGE_COUNT = 4;             // overview, stroke curve, tilt, essentials
    const AUTOSAVE_MIN_S = 60;        // on forced exit: save if >= 60 s recorded, else discard
    const END_ROTATE_MS = 2000;       // end screen: time each summary stat is shown
    const KEY_WINDOW_MS = 1500;       // a select/back within this time of a button press is "physical"

    // ------------------------------------------------------------ heart rate
    const HR_MAX_DEFAULT = 190;       // fallback max HR if the user profile has no zones
    const HR_MIN_VALID = 30;          // bpm: below/above these a reading is ignored
    const HR_MAX_VALID = 240;
    const HR_STALE_MS = 5000;         // no valid reading for this long => "--"

    // --------------------------------------------------------------- simulation
    const SIM_SPM_DEFAULT = 24.0;
    const SIM_NOISE_MS2 = 0.35;
    const SIM_ROLL_OFFSET_DEG = 1.5;
    const SIM_PITCH_OFFSET_DEG = -0.6;
    const SIM_ROLL_SWING_DEG = 1.2;
    const SIM_MOUNT_YAW_DEG = 25.0;
    const SIM_MOUNT_PITCH_DEG = 55.0;
    const SIM_MOUNT_ROLL_DEG = 10.0;
    const SIM_LUT_SIZE = 200;
    const SIM_HR_MIN = 110;           // simulated HR sweeps min..max over SIM_HR_PERIOD_S
    const SIM_HR_MAX = 178;
    const SIM_HR_PERIOD_S = 240.0;

    // ---------------------------------------------------------- FIT field ids
    const FIT_ID_SPM = 0;
    const FIT_ID_ROLL = 1;
    const FIT_ID_PITCH = 2;
    const FIT_ID_PEAK = 3;
    const FIT_ID_AVG_SPM = 4;
    const FIT_ID_LAP_SPM = 5;
    const FIT_ID_STROKES = 6;

    // ------------------------------------------------------------ enumerations
    enum {
        EV_NONE,
        EV_DRIVE,
        EV_TIMEOUT
    }

    enum {
        REC_IDLE,
        REC_ON,
        REC_PAUSED
    }

    enum {
        CAL_IDLE,
        CAL_LEVEL,
        CAL_LEVEL_OK,
        CAL_ROW,
        CAL_RESULT,
        CAL_FAILED
    }
}
