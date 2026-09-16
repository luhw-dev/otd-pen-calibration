# Example measurements

Two calibrations of the same XPPen Artist Ultra 16, made on 2026-09-15.

**These are reference data, not a calibration to install.** Every panel is off in its own
way, and applying another unit's correction makes the pen less accurate than no correction
at all. Run the calibration app on your own hardware.

| Folder | Method | Result |
|---|---|---|
| `one-tap-per-target/` | 9 targets, 1 tap each; verified in the middle of the screen | Curvature not provable (F = 1.3 on X, 5.4 on Y) → plane on both axes |
| `three-taps-per-target/` | 9 targets, median of 3 taps; verified at the corners | Curvature proven on X (F = 13.4, residual 0.16 px); Y stays a plane |

Each folder holds:

- `samples.json` — where each target was, and where the uncorrected cursor landed.
  Coordinates are normalised to the screen, with the origin at the bottom left.
- `checks.json` — the verification taps, made with the correction applied.
- `validation.json` — the verification error in screen pixels.

`calibration-installed.example.json` shows the file written after every approved
calibration, which `restore` reads back. The real one lives at `calibration-installed.json` in your checkout and is ignored
by git.
