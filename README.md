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
| Eraser: Disable Tilt | Zeroes tilt while the eraser end is down; leaves the tip, pressure and position alone. |
| Left / Right Calibration | Earlier one-axis corrections near each edge. Superseded by Full Calibration, which turns them off when it is installed. |

Plus `Calibrar Tela XP-Pen.app`, which measures your panel and installs the result.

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
| `CalibrateFull.swift` | Display named `MD160UH`, at `1920 × 1080` points |
| `calibration-control-full.py` | OpenTabletDriver profile named `XP-Pen Artist Ultra 16` |
| `calibration-control-full.py` | Tablet area `345.005 × 193.975 mm`, mapped to a `1920 × 1080` display at `(960, 1402)` |

The area check is deliberate: calibration points only mean something for the mapping they
were measured under, so the script refuses to calibrate or restore if it has changed. For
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

Install the plugin and restart OpenTabletDriver, which only loads plugins at startup:

```sh
mkdir -p ~/Library/Application\ Support/OpenTabletDriver/Plugins/FullCalibration
cp FullCalibration/bin/Release/net8.0/FullCalibration.dll \
   ~/Library/Application\ Support/OpenTabletDriver/Plugins/FullCalibration/
```

Build the measurement apps into `~/Applications`:

```sh
./build.sh
```

The apps run the control scripts from this checkout; `build.sh` records its path inside
each app. The scripts find the OpenTabletDriver console in `/Applications`,
`~/Applications`, or a version-named folder under `~/Applications`; set `OTD_CLI` to
point somewhere else.

## Calibrate

Open **Calibrar Tela XP-Pen**, then:

1. **Hold the pen the way you draw.** Tilt shifts where the tablet reads the tip, and
   the calibration learns the angle you measure at.
2. **Look at the physical tip, not the cursor.** The correction is switched off while
   measuring, so the cursor will be visibly off target. That is expected.
3. Tap each cross three times, then the five verification crosses once each.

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
`calibration-installed.json` and the measurement sessions are kept out of git.

## Tests

```sh
dotnet run --project tests/Tests.csproj -c Release
```

The Full Calibration tests check that a uniform shift, an affine distortion and genuine
curvature are all reproduced, including outside the measured grid; that one shaky tap is
smoothed rather than adopted and does not buy the curved model; that the real
one-tap-per-target measurements still resolve to a plane; and that both pen ends are
corrected while pressure, tilt and buttons pass through untouched.

## Known limitation: tilt

Two calibrations of the same panel, made the same day, disagreed with each other by
2.15 px on average and 3.72 px at worst — several times the residual of either one. That
is the signature of an offset that depends on how far the pen is tilted: the tablet senses
a coil that sits above the tip, so the reported position moves as the angle changes.

No position-only correction can fix that, since it does not depend on where the pen is. It
is the next thing to measure. Until then, calibrate holding the pen as you draw.

## License

MIT — see [LICENSE](LICENSE) and [NOTICE](NOTICE). Not affiliated with XPPen or the
OpenTabletDriver project.
