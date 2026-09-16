using System;
using System.Numerics;
using OpenTabletDriver.Plugin.Attributes;
using OpenTabletDriver.Plugin.Output;
using OpenTabletDriver.Plugin.Tablet;

namespace LocalTabletFilters;

[PluginName("Eraser: Disable Tilt")]
public sealed class EraserNoTilt : IPositionedPipelineElement<IDeviceReport>
{
    public PipelinePosition Position => PipelinePosition.PreTransform;
    public event Action<IDeviceReport> Emit;

    public void Consume(IDeviceReport report)
    {
        // Modify the same boxed report so all other report interfaces and
        // properties (including position and pressure) remain intact.
        if (report is IEraserReport eraser && eraser.Eraser && report is ITiltReport tilt)
            tilt.Tilt = Vector2.Zero;

        Emit?.Invoke(report);
    }
}
