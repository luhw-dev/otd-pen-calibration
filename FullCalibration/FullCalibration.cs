using System;
using System.Numerics;
using System.Text.Json;
using OpenTabletDriver.Plugin.Attributes;
using OpenTabletDriver.Plugin.Output;
using OpenTabletDriver.Plugin.Tablet;

namespace LocalTabletFilters;

[PluginName("Artist Ultra 16: Full Calibration")]
public sealed class FullCalibration : IPositionedPipelineElement<IDeviceReport>
{
    // Tablet full-scale counts; reported positions are normalised against these.
    private static readonly Vector2 Scale = new(69001f, 38795f);
    private const float MaxCorrection = .05f;
    // F(3,3) at p < 0.05. Nine points, three extra unknowns for the curved model,
    // three degrees of freedom left over.
    private const double CurvatureF = 9.2766;

    // Displacement is fitted as a polynomial in (x-0.5, y-0.5) rather than
    // interpolated across a triangle mesh. A mesh reproduces every node exactly,
    // so it also reproduces the hand tremor in each node, and it leaves a slope
    // discontinuity on every triangle edge that shows up as a kink in slow
    // diagonal strokes. A least-squares fit spreads nine measurements over three
    // or six unknowns: tremor averages out, the correction is smooth everywhere,
    // and it keeps extending past the sampled grid instead of freezing at its border.
    private double[] cx, cy;
    private string json = "[]";

    private static readonly int[][] triangles = {
        new[]{0,1,4},new[]{0,4,3},new[]{1,2,5},new[]{1,5,4},
        new[]{3,4,7},new[]{3,7,6},new[]{4,5,8},new[]{4,8,7}
    };

    [Property("Calibration points JSON")]
    public string CalibrationJson {
        get => json;
        set {
            var rows = JsonSerializer.Deserialize<float[][]>(value);
            if (rows == null || rows.Length != 9) throw new ArgumentException("Expected nine calibration points.");
            var source = new Vector2[9];
            var basis = new double[9][];
            var dx = new double[9];
            var dy = new double[9];
            for (int i = 0; i < 9; i++) {
                if (rows[i].Length != 4) throw new ArgumentException("Invalid calibration point.");
                foreach (var n in rows[i]) if (!float.IsFinite(n) || n < 0 || n > 1) throw new ArgumentException("Invalid coordinate.");
                source[i] = new Vector2(rows[i][0], rows[i][1]);
                var target = new Vector2(rows[i][2], rows[i][3]);
                if (Vector2.Distance(source[i], target) > MaxCorrection) throw new ArgumentException("Excessive correction.");
                double u = source[i].X - .5, v = source[i].Y - .5;
                basis[i] = new[] { 1, u, v, u * u, u * v, v * v };
                dx[i] = target.X - source[i].X;
                dy[i] = target.Y - source[i].Y;
            }
            foreach (var t in triangles)
                if (Cross(source[t[1]] - source[t[0]], source[t[2]] - source[t[0]]) < .03f)
                    throw new ArgumentException("Calibration points must form a non-folded grid.");

            var fitX = Select(basis, dx);
            var fitY = Select(basis, dy);

            // A polynomial keeps going past the sampled grid instead of freezing at
            // its border, so check the whole panel plus a margin: the correction must
            // stay bounded and the map must never fold back on itself.
            for (int i = 0; i <= 22; i++)
                for (int j = 0; j <= 22; j++) {
                    double u = -.55 + .05 * i, v = -.55 + .05 * j;
                    if (Math.Abs(Eval(fitX, u, v)) > MaxCorrection * 2 || Math.Abs(Eval(fitY, u, v)) > MaxCorrection * 2)
                        throw new ArgumentException("Calibration extrapolates to an excessive correction.");
                    if (Jacobian(fitX, fitY, u, v) < .5)
                        throw new ArgumentException("Calibration would fold the drawing area.");
                }

            cx = fitX; cy = fitY; json = value;
        }
    }

    public PipelinePosition Position => PipelinePosition.PreTransform;
    public event Action<IDeviceReport> Emit;
    private static float Cross(Vector2 a, Vector2 b) => a.X * b.Y - a.Y * b.X;

    // Curvature costs three of the nine measurements, and a quadratic has enough
    // freedom to chase a single shaky tap: its leverage on a corner node is .81
    // against .44 for a plane. So only keep the curved model when an F-test says
    // the extra terms explain more than tremor would by chance; otherwise a bad
    // tap in one corner would be baked in as panel geometry. Each axis decides on
    // its own, since the panel need not be curved in both.
    private static double[] Select(double[][] basis, double[] values) {
        var plane = Fit(basis, values, 3);
        var curve = Fit(basis, values, 6);
        double planeErr = Ssr(basis, values, plane), curveErr = Ssr(basis, values, curve);
        if (curveErr <= 0) return curve;
        return planeErr / curveErr - 1 > CurvatureF ? curve : plane;
    }

    private static double Eval(double[] c, double u, double v) {
        double r = c[0] + c[1] * u + c[2] * v;
        if (c.Length == 6) r += c[3] * u * u + c[4] * u * v + c[5] * v * v;
        return r;
    }

    // Determinant of the transform's Jacobian; stays near 1 for a sane correction.
    private static double Jacobian(double[] a, double[] b, double u, double v) {
        double axu = a[1], axv = a[2], byu = b[1], byv = b[2];
        if (a.Length == 6) { axu += 2 * a[3] * u + a[4] * v; axv += a[4] * u + 2 * a[5] * v; }
        if (b.Length == 6) { byu += 2 * b[3] * u + b[4] * v; byv += b[4] * u + 2 * b[5] * v; }
        return (1 + axu) * (1 + byv) - axv * byu;
    }

    private static double Ssr(double[][] basis, double[] values, double[] c) {
        double total = 0;
        for (int k = 0; k < basis.Length; k++) {
            double f = 0;
            for (int i = 0; i < c.Length; i++) f += c[i] * basis[k][i];
            total += (values[k] - f) * (values[k] - f);
        }
        return total;
    }

    // Normal equations by Gauss-Jordan with partial pivoting; n is at most six and
    // this runs once per settings load, never on the report path.
    private static double[] Fit(double[][] basis, double[] values, int n) {
        var m = new double[n, n + 1];
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                double s = 0;
                for (int k = 0; k < basis.Length; k++) s += basis[k][i] * basis[k][j];
                m[i, j] = s;
            }
            double t = 0;
            for (int k = 0; k < basis.Length; k++) t += basis[k][i] * values[k];
            m[i, n] = t;
        }
        for (int c = 0; c < n; c++) {
            int pivot = c;
            for (int r = c + 1; r < n; r++) if (Math.Abs(m[r, c]) > Math.Abs(m[pivot, c])) pivot = r;
            if (Math.Abs(m[pivot, c]) < 1e-12) throw new ArgumentException("Calibration points are degenerate.");
            if (pivot != c) for (int k = c; k <= n; k++) (m[c, k], m[pivot, k]) = (m[pivot, k], m[c, k]);
            double d = m[c, c];
            for (int k = c; k <= n; k++) m[c, k] /= d;
            for (int r = 0; r < n; r++) {
                if (r == c) continue;
                double f = m[r, c];
                if (f == 0) continue;
                for (int k = c; k <= n; k++) m[r, k] -= f * m[c, k];
            }
        }
        var result = new double[n];
        for (int i = 0; i < n; i++) result[i] = m[i, n];
        return result;
    }

    public Vector2 Transform(Vector2 p) {
        if (cx == null) return p;
        double u = p.X - .5, v = p.Y - .5;
        return new Vector2(p.X + (float)Eval(cx, u, v), p.Y + (float)Eval(cy, u, v));
    }

    public void Consume(IDeviceReport report) {
        // The panel geometry is the same under both pen ends, so the eraser is
        // corrected as well; reports carrying no position pass straight through.
        if (cx != null && report is ITabletReport pen)
            pen.Position = Vector2.Clamp(Transform(pen.Position / Scale), Vector2.Zero, Vector2.One) * Scale;
        Emit?.Invoke(report);
    }
}
