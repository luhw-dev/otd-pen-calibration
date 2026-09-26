# otd-pen-calibration

Pen position calibration for [OpenTabletDriver](https://opentabletdriver.net), with
a measurement app that fits the correction to your own panel.

Built and measured on an **XPPen Artist Ultra 16 on macOS**. The method is general;
the code currently assumes that hardware — see [Hardware assumptions](#hardware-assumptions)
before trying it on anything else.

[Leia em português](README.pt-BR.md)

## What's in here

| Filter | What it does |
|---|---|
| **Full Calibration** | Corrects X and Y across the whole panel from nine measured targets. This is the one to use. |
| **Tilt Compensation** | Corrects for how the pen is held: where the eye sees the tip shifts with the grip. Measured by the same app; see [Tilt](#tilt). |
| Eraser: Disable Tilt | Zeroes tilt while the eraser end is down; leaves the tip, pressure and position alone. |
| Left / Right Calibration | Earlier one-axis corrections near each edge. Superseded by Full Calibration, which turns them off when it is installed. |

Plus `Calibrar XP-Pen.app`, one app that measures your panel and installs the result, checks
the top edge and every grip, and switches between saved calibration versions.

## How the calibration works

You tap the physical pen tip on nine crosshairs, at 4%, 50% and 96% of the width and
8%, 50% and 92% of the height — three taps on each. The correction is then checked on
five more taps at the corners and centre, and rolled back automatically if it fails.

**Three taps, median.** A single tap carries the tremor of your hand straight into the
calibration. The median of three survives one stray tap, which an average would quietly
absorb. Taps on the same target that spread over more than 3% of the screen are thrown
away and asked for again.

**A least-squares fit, not a mesh.** Interpolating across a triangle mesh reproduces
every measured point exactly — including the tremor in each one — and leaves a change of
slope on every triangle edge, which shows up as a kink in slow diagonal strokes. Instead,
the displacement is fitted as a polynomial in `(x − 0.5, y − 0.5)`. Nine measurements
spread over three or six unknowns: tremor averages out, the correction is smooth
everywhere, and it keeps extending past the measured grid instead of freezing at its edge.

**Curvature has to earn its place.** A quadratic has enough freedom to chase one bad tap:
its leverage on a corner point is 0.81, against 0.44 for a plane. So the curved terms are
kept only when an F-test shows they explain more than tremor would by chance
(F(3,3) > 9.28, p < 0.05). Each axis decides on its own.

This is what that looked like on real measurements of the same panel:

| | one tap per target | three taps, median |
|---|---|---|
| X | F = 1.3 → plane, 0.52 px residual | **F = 13.4 → curved, 0.16 px residual** |
| Y | F = 5.4 → plane, 0.60 px residual | F = 0.6 → plane, 0.50 px residual |

The panel does bend horizontally. With one tap per target the tremor hid it and the test
correctly refused; with three it could be shown. Both sessions are in [`examples/`](examples).

The correction applies to both ends of the pen: the panel geometry is the same under the
tip and under the eraser.

## Hardware assumptions

The method is not tied to one tablet. The code, as it stands, is:

| Where | Assumes |
|---|---|
| `FullCalibration/FullCalibration.cs` | Tablet reports span `69001 × 38795` |
| `App/main.swift` | Display named `MD160UH`, at `1920 × 1080` points |
| `calibration-control-full.py` | OpenTabletDriver profile named `XP-Pen Artist Ultra 16` |
| `calibration-control-full.py` | Tablet area `345.005 × 193.975 mm`, mapped to a `1920 × 1080` display |

The area check is deliberate: calibration points only mean something for the mapping they
were measured under, so the script refuses to calibrate or restore if the tablet area or the
display size has changed. Where the display sits on the desktop does not count: the filter
corrects in tablet coordinates, before the mapping, so rearranging monitors leaves it valid. For
another tablet, change these values to match your own device and profile.

## Requirements

- macOS 13 or later on Apple Silicon
- OpenTabletDriver 0.6.7
- .NET 8 SDK
- Python 3
- Xcode Command Line Tools

## Build

The plugins compile against `OpenTabletDriver.Plugin.dll` from your OpenTabletDriver
install. The default location is `~/Applications/OpenTabletDriver.app`. If yours is
elsewhere, copy `Local.props.example` to `Local.props` and set the path, or pass it on the
command line:

```sh
dotnet build FullCalibration/FullCalibration.csproj -c Release \
  -p:OtdAssemblies=/Applications/OpenTabletDriver.app/Contents/MacOS
```

Build and install both plugins and restart OpenTabletDriver, which only loads plugins at startup:

```sh
for plugin in FullCalibration TiltCompensation; do
  dotnet build $plugin/$plugin.csproj -c Release
  mkdir -p ~/Library/Application\ Support/OpenTabletDriver/Plugins/$plugin
  cp $plugin/bin/Release/net8.0/$plugin.dll \
     ~/Library/Application\ Support/OpenTabletDriver/Plugins/$plugin/
done
```

Build the calibration app into `~/Applications`:

```sh
./build.sh
```

The app runs the control script from this checkout; `build.sh` records its path inside
the app. The script finds the OpenTabletDriver console in `/Applications`,
`~/Applications`, or a version-named folder under `~/Applications`; set `OTD_CLI` to
point somewhere else.

## Calibrate

Open **Calibrar XP-Pen** and choose **Calibrar a tela inteira**. It runs in three stages:

1. **Tilt** — three crosses in the middle of the panel, five quick taps on each, each tap
   with the pen leaning a different way (upright, towards you, towards the top, left,
   right) by about 30–45°. Don't lay the pen flat: past 60° the tablet stops measuring
   tilt and sometimes misses the tap.
2. **Position** — the nine crosses, three taps each, **holding the pen the way you draw**.
   That grip becomes the reference: held that way, the tilt correction is zero.
3. **Verification** — five crosses, once each, the way you draw.

Throughout, **look at the physical tip** and aim it the way you see it. The cursor is hidden
while measuring: it sits wherever the pen reads, which is exactly the offset being
measured, and it would cover the cross.

Verification passes at an RMS error of 2.5 px or less, with no single point above 5 px.
If it fails, the previous settings are restored.

If the app is force-quit mid-calibration, roll back the temporary settings with:

```sh
python3 calibration-control-full.py rollback
```

## Don't lose your calibration

**The OpenTabletDriver window overwrites it.** The window keeps its own copy of the
settings in memory and writes it back when it quits — replacing a calibration that was
saved in the meantime. It cannot simply be closed while calibrating, because the daemon
runs as its child process.

So: **after calibrating, quit and reopen OpenTabletDriver.**

Every approved calibration is also saved to `calibration-installed.json`, and can be
checked and reinstalled at any time:

```sh
python3 calibration-control-full.py verify    # is it still installed?
python3 calibration-control-full.py restore   # reinstall the approved one
```

`restore` puts the saved points back into your current settings without undoing anything
else you have changed since. Calibrations are specific to one panel, so
`calibration-installed.json`, the saved versions and the measurement sessions are kept out
of git.

### Versions

Every calibration that has been installed is kept in `calibrations/`, numbered, so you can
go back to one if a newer one turns out worse:

```sh
python3 calibration-control-full.py versions        # list them; * marks the installed one
python3 calibration-control-full.py use 1           # install version 1
python3 calibration-control-full.py save "a note"   # keep what is installed now
```

Nothing is lost by switching: `use` and a new calibration both save the installed one
first. A version is the position points and the tilt correction together, since each was
measured with the other; only those change, the rest of your settings stay as they are.

## Tests

```sh
dotnet run --project tests/Tests.csproj -c Release
```

The Full Calibration tests check that a uniform shift, an affine distortion and genuine
curvature are all reproduced, including outside the measured grid; that one shaky tap is
smoothed rather than adopted and does not buy the curved model; that the real
one-tap-per-target measurements still resolve to a plane; and that both pen ends are
corrected while pressure, tilt and buttons pass through untouched. The Tilt Compensation
tests check that it does nothing until measured, never corrects the reference grip,
leaves the eraser alone, fades near the edges and records raw reports.

## Tilt

Holding the pen differently moves where it lands by up to about 4 px. What was measured
on this panel, and what it means for the design:

- **The tablet's reading barely depends on tilt.** With the tip held still and the pen
  rotated through ±60°, the reported position did not follow the angle. What changes
  with the grip is where the *eye* sees the tip: parallax through the glass, and a
  tilted conical nib touching on its side. So the correction is fitted to taps aimed at a
  cross in different grips, not to a still tip.
- **The correction is the same everywhere.** A version that varied with the position on
  the panel did no better under leave-one-out cross-validation.
- **Tilt saturates at 60°.** Beyond it the angle is unknown, and taps at that angle are
  left out of the fit.
- **Within about 16 mm of an edge the tablet freezes one tilt axis** (X near the sides, Y
  near the top and bottom) at its last value. That value is usually still right — a
  stroke into the edge keeps its grip — so it is used as is, and only in the last 14 to
  10 mm does the correction slide to the reference grip.

The correction is `M · (f(lean) − f(reference))`, with `f` linear and quadratic in the
barrel's horizontal lean so that leaning towards you and away from you can differ. On
this panel it brought the spread between grips from about 3.2 px to 1.5–2 px, which is
close to how precisely a single tap can be aimed. **Conferir as pegadas** in the app
measures it grip by grip, at the centre and near each edge, without changing anything.

## License

MIT — see [LICENSE](LICENSE) and [NOTICE](NOTICE). Not affiliated with XPPen or the
OpenTabletDriver project.
