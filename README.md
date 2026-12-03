# Row Stroke — Connect IQ watch app for on-water rowing (Forerunner 265)

The watch is rigidly mounted on the foot stretcher and works as a **speed coach**: lap time, stroke rate, distance, split and heart rate with zone colours, a per-stroke **boat acceleration curve (power proxy)**, a balance level, and an essentials-only screen. It records a normal Garmin rowing activity (GPS track, heart rate, laps), so it can be used instead of the built-in Row activity.

> The stretcher-mounted accelerometer measures **boat surge acceleration plus gravity**. It does **not** measure handle force. The curve is a power *proxy*, not power.

---

## 1. Design summary

| Area | Choice |
|---|---|
| Sensor | `Sensor.registerSensorDataListener`, `:period => 1` s, rate = `getMaxSampleRate()` clamped to 10–100 Hz (25 Hz baseline / fallback). Batched delivery means everything lags real time by ≤ ~1 s. All DSP timing uses the **sample index**, never the wall clock. milli-g × 0.00980665 → m/s². All maths in `Float`. |
| Calibration | Step 1 (3 s, level and still): mean gravity gives the Z axis and tilt zero. Rejected if total accel std > 0.35 m/s². Step 2 (12–30 s rowing): project onto the horizontal plane, 8 Hz pre-filter, accumulate raw moments up to 3rd order (**no sample buffer**). The 2×2 PCA major axis is surge. The sign comes from **skewness**: the catch is a short, deep deceleration, so "forward = +" gives negative skew. Manual *Invert surge* override. Stored in `Application.Storage`. |
| Filters | RBJ biquads, transposed DF-II. Detection: HP 0.12 Hz + LP 2.5 Hz. Curve and catch timing: LP 6 Hz. Roll min/max: LP 1.5 Hz. Speed fusion: HP 0.05 Hz. Filters are primed on start, so there is no step transient. |
| Stroke detection | **Hysteresis on the drive hump** (enter at 0.45 × adaptive amplitude, exit at 0.33 × enter level). Refractory = max(60/60 spm, 0.55 × last interval). The **catch is then placed at the minimum of the 6 Hz signal within 0.9 s (≤ ½ interval) before the drive peak**. Why: the catch dip is the sharpest timing mark but too narrow to threshold reliably, and "first trough after a positive phase" locks onto the *finish* dip (I hit this in prototyping). The drive hump is the largest, broadest feature, so it is detected robustly and the catch is then located precisely. The amplitude adapts per stroke (EMA, step-clamped) and decays during pauses. |
| Per stroke | Catch-to-catch segment, minus its mean (removes gravity/pitch leakage), resampled to 100 points. Outputs: peak acceleration, drive end (first negative zero crossing after the drive peak), drive/recovery ratio, power index (mean positive accel during the drive). Overlay = running mean of the last N curves (ring of N × 100 values with a running sum). |
| Tilt | Mean boat-frame vector over each stroke cycle (boat acceleration averages out), then pitch/roll by `atan2` and an EMA across strokes. Min/max roll per stroke from 1.5 Hz-filtered instantaneous roll. When not rowing, a 3 s window is used instead. |
| SPM | Instantaneous = 60/interval. Rolling = 60·k/Σ(last k intervals). Session/lap = strokes/rowing time (rests excluded). UI shows "--" after 5 s; the detector resets after 6.6 s (see limitations). |
| GPS | `LOCATION_CONTINUOUS`. Used only when quality ≥ `QUALITY_USABLE`. Speed is EMA-smoothed. Split = 500/speed. Distance integrates Doppler speed. "GPS --" after 3 s without a usable fix; everything else keeps running. Optional complementary filter (accel ⊕ GPS, K = 0.15) gives the within-stroke speed curve. |
| Heart rate | Wrist HR, or a paired chest strap (`Sensor.setEnabledSensors([SENSOR_HEARTRATE])`), read from `Activity.Info.currentHeartRate` with `Sensor.Info.heartRate` as fallback. Zones come from your Garmin profile (`UserProfile.getHeartRateZones`, generic sport), with a 50–100 % of 190 bpm fallback. Colours follow Garmin: Z1 grey, Z2 blue, Z3 green, Z4 orange, Z5 red. The recording session stores HR in the FIT file itself. |
| Laps & summary | LAP restarts lap time, lap distance and lap SPM; the activity keeps the totals. Distance uses Garmin's own activity distance (`Activity.Info.elapsedDistance`, the value saved to the FIT file), with GPS-speed integration as fallback. End-screen averages: HR (sampled every 0.5 s while recording), stroke rate (strokes ÷ rowing time), split (total time ÷ total distance × 500). |
| Recording | `ActivityRecording` with `Activity.SPORT_ROWING`. FIT fields: stroke_rate, roll, pitch, peak_accel (record); avg_stroke_rate and strokes (session); lap_stroke_rate (lap). |
| Power | The accelerometer runs only while recording or calibrating. GPS acquires while the app is open (`GPS_ON_WHEN_IDLE`). |
| Memory | All buffers are preallocated. At 25 Hz: 2 rings × 200 + 10 × 100 overlay + 4 × 100 curves + 30 intervals + 100 x-coords + 200 sim LUT ≈ 2.2 k array slots ≈ 11–15 KB. At 100 Hz the rings grow to 2 × 800 (≈ +6 KB). Expect roughly 60–100 KB peak including code; check with *File ▸ View Memory* in the simulator. |
| CPU | ~60 float ops + 1 `atan2` per sample, processed as one 25-sample batch per second at 25 Hz, plus ~300 ops per stroke for resampling and overlay. Well within the watchdog limit, even at 100 Hz. |
| Allocation | No arrays or objects are created in sensor callbacks or `onUpdate`. Text strings drawn in `onUpdate` are the only per-frame allocations (unavoidable for text). |

**Known limitations**
- The curve is boat acceleration, not handle force; crew mass movement shapes it as much as the blade does.
- Batched delivery: SPM and curves update ~1 s after the stroke.
- The 5 s no-stroke rule conflicts with the 10 spm lower limit (6 s interval). The display shows "--" at 5 s, but the detector state survives to 6.6 s, so 10–12 spm strokes are still counted.
- When power drops by more than about 3× within one stroke, one stroke can be missed while the threshold adapts.
- Sign resolution relies on the catch dip being the sharpest feature. Very unusual technique or a soft mount can defeat it; use *Invert surge*.
- The roll sign depends on the accelerometer's axis convention. Verify once and use *Invert roll* if needed.
- Garmin Connect only renders developer fields for **store-installed** apps (a private beta listing is enough). Sideloaded builds still write the fields into the FIT file, where tools such as the FIT SDK, GoldenCheetah or fitfiletools can read them.
- App settings in Garmin Connect / Express also require a store install. Every setting is therefore also in the on-watch menu (hold UP).
- Stroke rate is stored as a developer field, not in the native FIT "cadence" field that Garmin's own Row activity uses, so Garmin Connect's built-in stroke-rate charts stay empty (see the store-install note above for the developer-field charts).
- **Not compiled here:** this was written and statically checked (syntax parsed with an open-source Monkey C parser, DSP validated in a Python mirror), but the Garmin compiler was not available. The first build may surface type-checker warnings. The project is written for the default *gradual* type-check level.

---

## 2. Project tree

```
RowingStroke/
├── manifest.xml
├── monkey.jungle
├── README.md
├── resources/
│   ├── drawables/drawables.xml
│   ├── drawables/launcher_icon.png
│   ├── strings/strings.xml
│   ├── properties/properties.xml
│   ├── settings/settings.xml
│   └── fitcontributions/fitcontributions.xml
└── source/
    ├── RowingApp.mc         App: lifecycle, app timer, settings change
    ├── Constants.mc         module Tune: every tunable constant
    ├── Settings.mc          safe Properties/Storage access
    ├── Filters.mc           MathUtil, Biquad, FloatRing
    ├── SensorManager.mc     accelerometer listener (rate selection, fallback)
    ├── Calibration.mc       2-step PCA + skewness calibration, persistence
    ├── StrokeDetector.mc    drive-hump hysteresis detector
    ├── SpmTracker.mc        instantaneous / rolling / session / lap SPM
    ├── CurveBuffer.mc       per-stroke curve, metrics, overlay average
    ├── TiltEstimator.mc     per-stroke roll/pitch, roll range
    ├── GpsTracker.mc        speed, split, distance, fix gating
    ├── SpeedFusion.mc       complementary filter (accel ⊕ GPS)
    ├── RowingEngine.mc      pipeline + state, sensor power, recording control
    ├── SessionRecorder.mc   ActivityRecording + FitContributor fields
    ├── HrZones.mc           heart-rate zones from the user profile
    ├── Views.mc             MainView (4 screens), Fmt, Draw helpers
    ├── EndView.mc           end screen: rotating stats + Resume/Save/Discard
    ├── StatusView.mc        calibration/sensor status (from the menu)
    ├── CalibrationView.mc   guided calibration screen
    ├── Delegates.mc         buttons, menus, confirmation
    ├── Simulation.mc        SimWave (shared) + debug-only StrokeSimulator
    └── Tests.mc             Toybox.Test unit tests
```

---

## 3. Build, test and sideload

### One-time setup
1. Install the **Connect IQ SDK Manager** from developer.garmin.com. Download the latest SDK and the **Forerunner 265** device.
2. In VS Code, install the **Monkey C** extension (Garmin).
3. Run `Ctrl/Cmd+Shift+P` → **Monkey C: Generate a Developer Key**. When it asks for a folder, pick one **outside** `RowingStroke`, e.g. `~/.garmin/` (macOS/Linux) or `C:\Users\<you>\.garmin\` (Windows). It writes `developer_key.der` there and stores the path in the VS Code setting **Monkey C: Developer Key Path** (`monkeyC.developerKeyPath`), so every project finds it.
   - It's your private signing key: keep it out of the project so it never ends up in a zip or git repo.
   - Back it up and reuse the same key. A store app can only be updated with the key that first signed it.
   - If you really want it in the project, use `RowingStroke/keys/developer_key.der` and add `keys/` to `.gitignore`. The build ignores that folder.
4. **File ▸ Open Folder…** → `RowingStroke`.

### Run in the simulator (no boat needed)
1. Press **Ctrl+F5** (Cmd+F5), or **Run ▸ Run Without Debugging**, and pick **fr265**.
2. On first run the app opens on the calibration screen. Hold UP (press and hold the mouse on the UP button) and turn **Simulation** on. This only exists in debug builds.
3. Press BACK to close the menu, then START. Step 1 sees a still, level boat. START again for step 2, which rows at 24 spm. Press START after 12 s, or wait 30 s. START saves, and the overview opens.
4. Press START to record. The simulator also feeds a boat speed (split ≈ 3:10 at 24 spm) and a heart rate that sweeps through all five zones every 4 minutes.
5. *Sim SPM* in the menu cycles 16–44 spm. START stops and opens the end screen.

### Unit tests
`Ctrl/Cmd+Shift+P` → **Monkey C: Run Tests**, or from the CLI:
```bash
monkeyc -d fr265 -f monkey.jungle -o bin/RowingStroke-test.prg -y /path/developer_key.der -t
connectiq &                                  # start the simulator
monkeydo bin/RowingStroke-test.prg fr265 -t
```

### Build for the watch
Use a **release** build for the boat. It strips the simulator.
```bash
monkeyc -d fr265 -f monkey.jungle -o bin/RowingStroke.prg -y /path/developer_key.der -r
```
In VS Code, **Monkey C: Build for Device** → fr265 produces a debug build, which still works but includes the simulator menu.

### Sideload
1. Connect the FR265 by USB. On macOS, use OpenMTP or Android File Transfer.
2. Copy `bin/RowingStroke.prg` to **`GARMIN/APPS/`** on the watch.
3. Eject and unplug. Press START on the watch face; *Row Stroke* is in the activity/apps list, usually near the end.
4. Settings: hold UP inside the app. Phone-side settings only work for store installs.

---

## 4. Screens and buttons

| # | Screen | Shows |
|---|---|---|
| 1 | **Overview** (default) | Lap timer (top) · stroke rate · lap distance · split /500 m · heart rate with a zone-coloured heart and a zone gauge along the bottom edge (current zone thicker, white dot = position inside the zone). Before START and while paused, the "Timer" label shows the state (GPS searching / GPS ok / PAUSED). |
| 2 | **Stroke curve** | Orange = last stroke, grey = mean of the last 5 (setting), blue line = estimated end of the drive. Below: drive:recovery as one number (1:x) and the current split. |
| 3 | **Tilt** | Bubble level (top = stern, bottom = bow, bubble floats to the high side; green ≤ 1°, orange ≤ 2.5°, red above) and a bar with the roll range during the last stroke, from one side to the other. |
| 4 | **Essentials** | Split and stroke rate only, as large as possible. |
| — | **End screen** | After STOP. Top: avg HR → avg stroke rate → avg split → distance → time, rotating every 2 s. Below: Resume / Save / Discard. |
| — | **Status** | Hold UP → Status: calibration quality, sensors, settings, HR zones in use. |

| Button | Action |
|---|---|
| UP / DOWN, swipe | Previous / next screen (on the end screen: move the selection) |
| START/STOP before recording | Start the activity |
| START/STOP while recording | Stop (pause) and open the end screen |
| START on the end screen | Run the selected item: Resume, Save (then the app closes), Discard (asks first, then closes) |
| BACK on the end screen | Back to the data screens, still paused (START or BACK reopens the end screen) |
| BACK/LAP while recording | **Lap**: restarts lap time, lap distance and lap stroke rate; totals keep counting |
| BACK/LAP before recording | Exit |
| Hold UP (MENU) | Setup: Calibrate, Status, Invert surge, Invert roll, SPM window, Overlay count, Units, Speed curve, Reset calibration (+ Simulation in debug builds) |
| Screen tap | Ignored, so a wet finger can't stop the recording |

BACK and LAP are the same key on the FR265, so its meaning follows the recording state, as in Garmin's own activities.

---

## 5. Mounting and calibration on the boat

**Mounting**
- Mount the watch **rigidly** on the foot stretcher (stretcher bar or the plate between the shoes). Any wobble shows up as noise and softens the catch dip. A tight strap around a bar, or a bike-computer adapter with zip ties, works well.
- Face the screen toward the rower. Any orientation works, because calibration learns it. **Recalibrate whenever the watch is moved.**
- Keep it away from the heels and the shoe release straps.

**Why calibration is still needed:** the watch can sit at any angle on the stretcher, so the app has to learn which way is "up" (for tilt and its zero) and which direction is the boat's fore–aft axis (for stroke detection and the curve). It is done once per mounting and stored; the app opens on the calibration screen only while none is stored.

**Step 1 – level (3 s)**
- At the dock, or afloat with the crew sitting still and balanced, hands off, no wash.
- Hold UP → **Calibrate** → START. "Boat moving" means retry when the water is calmer.
- This pose becomes 0° roll and 0° pitch.

**Step 2 – rowing (12–30 s)**
- START, then row **~10 steady strokes in a straight line at 18–26 spm**, at normal pressure, with no turning.
- It finishes automatically at 30 s. Press START to finish early after 12 s.
- Result: *Axis quality* (eigenvalue ratio) above ~5 is good, and the minimum accepted is 1.4. *Skew* should be negative; below −0.3 is clear. "Sign uncertain" shows when |skew| < 0.15.
- START saves the result. BACK cancels and keeps the old calibration.

**Checks after calibrating**
- **Surge sign:** on screen 2 (stroke curve), each curve should start (left) with a sharp *dip*, followed by a broad *hump*. If you see a sharp *spike up* first, toggle **Invert surge**.
- **Roll sign:** with the boat still, press down on the **starboard** gunwale (bow side in UK terms, the rower's left). On screen 3 (tilt) the bubble should move right (toward port, the high side) and the roll bar should extend to the right (positive numbers). If not, toggle **Invert roll**.
- Screen 3 is drawn as the rower sees it, facing the stern: top = stern, bottom = bow, left = starboard, right = port. The bubble floats to the high side.

---

## 6. Tuning table (`source/Constants.mc`, module `Tune`)

| Constant | Default | What it does | If strokes are **missed** | If strokes are **double-counted** |
|---|---|---|---|---|
| `DRIVE_HI_FRAC` | 0.45 | Enter-drive threshold as a fraction of the adaptive drive amplitude | Lower (0.35) | Raise (0.55) |
| `DRIVE_EXIT_RATIO` | 0.33 | Exit level relative to the enter level (hysteresis width) | Raise (0.5) for quicker re-arm | Lower (0.2) for wider hysteresis |
| `AMP_FLOOR` | 0.5 m/s² | Lowest enter level; noise guard at rest | Lower (0.3) for very light paddling | Raise (0.8) on rough water |
| `REFRACTORY_FRAC` | 0.55 | Minimum gap = this × last interval | Lower (0.45) for sudden rate jumps | Raise (0.65) |
| `SPM_MAX` / `SPM_MIN` | 60 / 10 | Hard rate limits. `SPM_MAX` sets the absolute refractory; `SPM_MIN` sets the ring size and longest stroke | Widen | Lower `SPM_MAX` (e.g. 50) |
| `AMP_EMA` | 0.3 | Amplitude adaptation per stroke | Raise (0.5) to follow pressure changes faster | Lower (0.2) for stability |
| `AMP_STEP_DOWN` / `AMP_STEP_UP` | 0.5 / 3.0 | Per-stroke clamp on amplitude change | Lower `STEP_DOWN` (0.3) to follow a big power drop | Lower `STEP_UP` (2) so one wake hit can't desensitise |
| `AMP_DECAY_START_S` / `AMP_HALF_LIFE_S` | 3 / 3 s | Threshold decay during pauses | Shorten both | Lengthen both |
| `DECAY_FLOOR_FRAC` | 0.3 | Decay never goes below this × calibrated seed | Lower (0.2) | Raise (0.4) |
| `CAL_AMP_FROM_RMS` | 1.2 | Initial amplitude = 1.2 × surge RMS from calibration | Lower | Raise |
| `DET_LP_HZ` | 2.5 Hz | Detection low-pass. Removes chop/vibration | Raise (3.5) at ≥ 45 spm | Lower (2.0) on rough water |
| `DET_HP_HZ` | 0.12 Hz | Detection high-pass. Removes gravity/pitch drift | Lower (0.08) for < 12 spm | Raise (0.2) if swell causes slow triggers |
| `CATCH_LOOKBACK_S` / `LOOKBACK_MAX_FRAC` | 0.9 s / 0.5 | Window before the drive peak searched for the catch | Raise if the catch is placed late (curve starts mid-dip) | Lower if the catch jumps to the previous finish |
| `CURVE_LP_HZ` | 6 Hz | Curve and catch-timing filter | — | Lower (4) for a smoother curve |
| `NO_STROKE_TIMEOUT_S` | 5 s | "--" on screen and rolling-average reset | — | — |
| `DETECTOR_RESET_S` | 6.6 s | Detector state reset; keep ≥ 1.1 × 60/`SPM_MIN` | Raise | — |
| `AVG_WINDOW_DEFAULT` | 10 | Rolling SPM strokes (also a user setting) | — | — |
| `OVERLAY_DEFAULT` | 5 | Curves averaged in the overlay (user setting, max `OVERLAY_MAX` = 10) | — | — |
| `DRIVE_PEAK_SEARCH_FRAC` | 0.65 | Drive peak must lie in the first 65 % of the cycle | — | — |
| `DRIVE_FRAC_MIN` / `MAX` / `DEFAULT` | 0.15 / 0.75 / 0.35 | Clamp and fallback for the drive fraction | — | — |
| `TILT_STROKE_ALPHA` | 0.35 | EMA of per-stroke tilt | Raise for faster response | Lower for a steadier bubble |
| `ROLL_LP_HZ` | 1.5 Hz | Filter for per-stroke roll min/max | Raise to see faster rolls | Lower if the range is noisy |
| `TILT_FALLBACK_S` | 3 s | Tilt window when not rowing | — | — |
| `TILT_FULL_SCALE_DEG` | 5° | Bubble and range-bar full scale | — | — |
| `GPS_LOST_MS` | 3000 | "GPS --" after this long without a usable fix | — | — |
| `GPS_SPEED_ALPHA` | 0.5 | Speed smoothing | Raise for faster response | Lower for a steadier split |
| `FUSION_GAIN` | 0.15 | Complementary-filter GPS correction | Raise if the speed curve drifts | Lower if it jumps at each fix |
| `CAL_STILL_STD` | 0.35 m/s² | Stillness limit for step 1 | Raise (0.5) on a busy dock | — |
| `CAL_MIN_PCA_RATIO` / `CAL_MIN_RMS` | 1.4 / 0.35 | Step 2 acceptance | Lower if calibration keeps failing | — |
| `CAL_PRE_LP_HZ` | 8 Hz | Pre-filter before PCA/skewness. Lower values erase the catch dip at high rates and make the sign unreliable | — | — |
| `FS_CAP` | 100 Hz | Highest accepted sample rate | — | Lower to 50 to save CPU |

**Quick diagnosis**
- *SPM is about half the real rate:* every other stroke is missed. Lower `DRIVE_HI_FRAC` or `AMP_FLOOR`.
- *SPM is about double:* the recovery hump is triggering. Raise `DRIVE_HI_FRAC` and/or `REFRACTORY_FRAC`.
- *Curve starts with a hump instead of a dip:* the sign is wrong. Toggle *Invert surge*.
- *The drive/recovery ratio looks odd but SPM is fine:* the catch placement is off. Adjust `CATCH_LOOKBACK_S`.
