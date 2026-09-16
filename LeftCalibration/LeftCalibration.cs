using System;
using System.Numerics;
using OpenTabletDriver.Plugin.Attributes;
using OpenTabletDriver.Plugin.Output;
using OpenTabletDriver.Plugin.Tablet;

namespace LocalTabletFilters;

[PluginName("Artist Ultra 16: Left Calibration")]
public sealed class LeftCalibration : IPositionedPipelineElement<IDeviceReport>
{
    [Property("Left edge correction (mm)")]
    public float LeftEdgeCorrectionMm { get; set; }
    public PipelinePosition Position => PipelinePosition.PreTransform;
    public event Action<IDeviceReport> Emit;

    public void Consume(IDeviceReport report)
    {
        if (report is ITabletReport pen && report is IEraserReport eraser && !eraser.Eraser
            && float.IsFinite(LeftEdgeCorrectionMm) && Math.Abs(LeftEdgeCorrectionMm) <= 10)
        {
            // Specific to the full-width, unrotated Artist Ultra 16 profile.
            // Right half and vertical coordinate are unchanged. Continuity at center.
            const float maxX = 69001f;
            float weight = Math.Clamp(1f - 2f * pen.Position.X / maxX, 0f, 1f);
            if (weight > 0)
                pen.Position = new Vector2(Math.Clamp(pen.Position.X + LeftEdgeCorrectionMm * 200f * weight, 0f, maxX), pen.Position.Y);
        }
        Emit?.Invoke(report);
    }
}
