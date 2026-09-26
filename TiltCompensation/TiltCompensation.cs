using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Numerics;
using System.Text.Json;
using OpenTabletDriver.Plugin.Attributes;
using OpenTabletDriver.Plugin.Output;
using OpenTabletDriver.Plugin.Tablet;

namespace LocalTabletFilters;

// The tablet does not sense the tip: it senses a coil a few millimetres up the barrel.
// Upright, the coil sits over the tip; tilted, it leans out over the paper in the
// direction the barrel points, and the reading follows it. A position calibration
// can only bake in the offset of the tilt it was measured at, so the offset comes back
// whenever the pen is held differently. This removes it per report, from the tilt the
// pen itself reports, before the position calibration sees the report.
[PluginName("Artist Ultra 16: Tilt Compensation")]
public sealed class TiltCompensation : IPositionedPipelineElement<IDeviceReport>
{
    private static readonly Vector2 Scale = new(69001f, 38795f);
    // Beyond a centimetre the coefficients describe something other than a coil.
    private const float MaxOffset = 2000f;

    // Offset in tablet counts = M · (f(lean) - f(reference)), where lean is the
    // horizontal part of a unit vector along the barrel and f is [lx, ly] or
    // [lx, ly, lx², ly², lx·ly]. The square terms let leaning towards you and away from
    // you shift by different amounts, which a straight line through upright cannot.
    // The reference is the grip the position calibration was measured with: held that
    // way the correction is zero, so the two calibrations never disagree. An optional
    // third row [tiltX, tiltY] sets it; without one it is upright. Zero until measured.
    private float[] rowX = new float[0], rowY = new float[0];
    private Vector2 reference = Vector2.Zero;
    private string json = "";

    [Property("Coefficients JSON")]
    public string CoefficientsJson {
        get => json;
        set {
            if (string.IsNullOrWhiteSpace(value)) { rowX = rowY = new float[0]; reference = Vector2.Zero; json = ""; return; }
            var c = JsonSerializer.Deserialize<float[][]>(value);
            if (c == null || (c.Length != 2 && c.Length != 3) || c[0].Length != c[1].Length || (c[0].Length != 2 && c[0].Length != 5))
                throw new ArgumentException("Expected two rows of 2 or 5 coefficients, and optionally [tiltX, tiltY].");
            if (c.Length == 3 && (c[2].Length != 2 || Math.Abs(c[2][0]) > 60 || Math.Abs(c[2][1]) > 60))
                throw new ArgumentException("Invalid reference tilt.");
            foreach (var row in c[..2]) foreach (var n in row)
                if (!float.IsFinite(n) || Math.Abs(n) > MaxOffset) throw new ArgumentException("Invalid tilt coefficient.");
            (rowX, rowY) = (c[0], c[1]);
            reference = c.Length == 3 ? new Vector2(c[2][0], c[2][1]) : Vector2.Zero;
            json = value;
        }
    }

    // While set, every report is appended to this file exactly as it arrived, so a
    // measurement sees what the tablet sent and not what the filters made of it.
    private StreamWriter recorder;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly object gate = new();
    private string recordPath = "";

    [Property("Record to file")]
    public string RecordPath {
        get => recordPath;
        set {
            lock (gate) {
                recorder?.Dispose(); recorder = null;
                recordPath = value ?? "";
                // OpenTabletDriver builds a new filter for every settings load and drops
                // the old one without disposing it, so nothing may wait in a buffer.
                if (recordPath.Length > 0) {
                    recorder = new StreamWriter(recordPath, append: true) { AutoFlush = true };
                    recorder.WriteLine("ms,x,y,pressure,eraser,tiltX,tiltY");
                }
            }
        }
    }

    public PipelinePosition Position => PipelinePosition.PreTransform;
    public event Action<IDeviceReport> Emit;

    public static Vector2 Lean(Vector2 tiltDegrees) {
        double tx = Math.Tan(tiltDegrees.X * Math.PI / 180), ty = Math.Tan(tiltDegrees.Y * Math.PI / 180);
        double n = Math.Sqrt(1 + tx * tx + ty * ty);
        return new Vector2((float)(tx / n), (float)(ty / n));
    }

    public static float[] Features(Vector2 lean) =>
        new[] { lean.X, lean.Y, lean.X * lean.X, lean.Y * lean.Y, lean.X * lean.Y };

    // Tilt is worked out from the antenna loops on both sides of the coil. Within
    // about 16 mm of an edge one side is missing and the tablet keeps repeating the
    // last tilt it had on that axis — measured on 26/09. That last value is usually
    // still right (a stroke into the edge keeps its grip), so it is used as is; only
    // in the last few millimetres, where it is least likely to be, does the correction
    // slide to the reference grip. Fading from 25 mm instead threw away a band where
    // tilt was still measured, and was worse even when the grip changed at the edge.
    private const float CountsPerMm = 200f, FadeStartMm = 14f, FadeEndMm = 10f;
    public static float EdgeWeight(float position, float extent) {
        float mm = Math.Min(position, extent - position) / CountsPerMm;
        return Math.Clamp((mm - FadeEndMm) / (FadeStartMm - FadeEndMm), 0f, 1f);
    }

    public Vector2 Offset(Vector2 tiltDegrees) => Offset(tiltDegrees, Scale / 2);

    public Vector2 Offset(Vector2 tiltDegrees, Vector2 position) {
        // Near an edge the lean slides to the reference grip instead of to upright, so
        // the correction fades to exactly what the position calibration assumed.
        var r = Lean(reference);
        var lean = Lean(tiltDegrees);
        lean = r + (lean - r) * new Vector2(EdgeWeight(position.X, Scale.X), EdgeWeight(position.Y, Scale.Y));
        var f = Features(lean); var f0 = Features(r);
        float x = 0, y = 0;
        for (int i = 0; i < rowX.Length; i++) { x += rowX[i] * (f[i] - f0[i]); y += rowY[i] * (f[i] - f0[i]); }
        return new Vector2(x, y);
    }

    public void Consume(IDeviceReport report) {
        if (report is ITabletReport pen) {
            var tilt = report is ITiltReport t ? t.Tilt : Vector2.Zero;
            bool eraser = report is IEraserReport e && e.Eraser;
            if (recorder != null) lock (gate) {
                // Invariant: under pt-BR a float would be written with a decimal comma.
                recorder?.WriteLine(string.Create(CultureInfo.InvariantCulture,
                    $"{clock.ElapsedMilliseconds},{pen.Position.X},{pen.Position.Y},{pen.Pressure},{(eraser ? 1 : 0)},{tilt.X},{tilt.Y}"));
            }
            // The eraser's coil is at the other end of the barrel; it is left alone.
            if (!eraser && report is ITiltReport)
                pen.Position = Vector2.Clamp(pen.Position - Offset(tilt, pen.Position), Vector2.Zero, Scale);
        }
        Emit?.Invoke(report);
    }
}
