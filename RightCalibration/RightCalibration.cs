using System;
using System.Numerics;
using OpenTabletDriver.Plugin.Attributes;
using OpenTabletDriver.Plugin.Output;
using OpenTabletDriver.Plugin.Tablet;

namespace LocalTabletFilters;

[PluginName("Artist Ultra 16: Right Calibration")]
public sealed class RightCalibration : IPositionedPipelineElement<IDeviceReport>
{
    [Property("Right edge correction (mm)")]
    public float RightEdgeCorrectionMm { get; set; }
    public PipelinePosition Position => PipelinePosition.PreTransform;
    public event Action<IDeviceReport> Emit;

    public void Consume(IDeviceReport report)
    {
        if (report is ITabletReport pen && report is IEraserReport eraser && !eraser.Eraser
            && float.IsFinite(RightEdgeCorrectionMm) && Math.Abs(RightEdgeCorrectionMm) <= 10)
        {
            // Specific to the full-width, unrotated Artist Ultra 16 profile.
            // Only the last quarter of the right side changes; center/left stay intact.
            const float maxX = 69001f;
            float weight = Math.Clamp((pen.Position.X / maxX - 0.75f) / 0.25f, 0f, 1f);
            if (weight > 0)
                pen.Position = new Vector2(Math.Clamp(pen.Position.X + RightEdgeCorrectionMm * 200f * weight, 0f, maxX), pen.Position.Y);
        }
        Emit?.Invoke(report);
    }
}
