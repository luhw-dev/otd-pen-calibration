using System;
using System.Numerics;
using LocalTabletFilters;
using OpenTabletDriver.Plugin.Tablet;

var filter = new EraserNoTilt();
IDeviceReport output = null;
int count = 0;
filter.Emit += report => { output = report; count++; };
foreach (bool eraser in new[] { false, true, false })
{
    IDeviceReport input = new Report {
        Raw = new byte[] { 2, 168 }, Eraser = eraser,
        Position = new Vector2(37938, 19809), Pressure = 12345,
        Tilt = new Vector2(-32, 47), PenButtons = new[] { true, false }
    };
    filter.Consume(input);
    var result = (Report)output;
    if (!ReferenceEquals(input, output) || result.Position != new Vector2(37938, 19809)
        || result.Pressure != 12345 || result.Eraser != eraser
        || !result.PenButtons[0] || result.PenButtons[1]
        || result.Raw[1] != 168
        || result.Tilt != (eraser ? Vector2.Zero : new Vector2(-32, 47)))
        throw new Exception("Report regression");
}
IDeviceReport other = new DeviceReport(new byte[] { 2, 192 });
filter.Consume(other);
if (!ReferenceEquals(other, output) || count != 4) throw new Exception("Passthrough regression");
Console.WriteLine("PASS: eraser tilt zero; tip tilt preserved before/after eraser; position, pressure, buttons, raw data and other reports preserved.");

var left = new LeftCalibration { LeftEdgeCorrectionMm = -2 };
left.Emit += r => output = r;
foreach (float x in new[] { 0f, 7000f, 34500.5f, 50000f, 69001f })
{
    left.Consume(new Report { Position = new Vector2(x,1234), Pressure=3000, Eraser=false, Tilt=new Vector2(20,30) });
    var r=(Report)output;
    if (r.Position.Y!=1234 || r.Pressure!=3000 || r.Tilt!=new Vector2(20,30)
        || (x>=34500.5f && r.Position.X!=x) || r.Position.X<0 || r.Position.X>x)
        throw new Exception("Left calibration changed protected coordinates");
}
left.Consume(new Report { Position=new Vector2(7000,1234),Eraser=true });
if (((Report)output).Position.X!=7000)throw new Exception("Eraser was modified");
left.LeftEdgeCorrectionMm=float.NaN;
left.Consume(new Report { Position=new Vector2(7000,1234) });
if (((Report)output).Position.X!=7000)throw new Exception("Invalid coefficient applied");
Console.WriteLine("PASS: left correction preserves center/right, Y, tilt, pressure and eraser; invalid coefficient ignored.");

var right = new RightCalibration { RightEdgeCorrectionMm = 0.5f };
right.Emit += r => output = r;
foreach (float x in new[] { 0f, 7000f, 34500.5f, 50000f, 51750.75f, 66000f, 69001f })
{
    right.Consume(new Report { Position=new Vector2(x,1234),Pressure=2000,Tilt=new Vector2(12,-30) });
    var r=(Report)output;
    if (r.Position.Y!=1234 || r.Pressure!=2000 || r.Tilt!=new Vector2(12,-30)
        || (x<=51750.75f && r.Position.X!=x) || r.Position.X<x || r.Position.X>69001)
        throw new Exception("Right correction changed protected coordinates");
}
right.Consume(new Report { Position=new Vector2(66000,1234),Eraser=true });
if (((Report)output).Position.X!=66000)throw new Exception("Right correction changed eraser");
Console.WriteLine("PASS: right correction confined to last quarter; left/center/Y/pressure/tilt/eraser preserved.");

var full=new FullCalibration();
var grid=new System.Collections.Generic.List<Vector2>();
foreach(float gy in new[]{.08f,.5f,.92f}) foreach(float gx in new[]{.04f,.5f,.96f}) grid.Add(new Vector2(gx,gy));
string Grid(Func<Vector2,Vector2> map){
    var rows=new System.Collections.Generic.List<float[]>();
    foreach(var g in grid){ var t=map(g); rows.Add(new[]{g.X,g.Y,t.X,t.Y}); }
    return System.Text.Json.JsonSerializer.Serialize(rows);
}
Vector2 SecondDifference()=>full.Transform(new Vector2(.1f,.5f))+full.Transform(new Vector2(.9f,.5f))-2*full.Transform(new Vector2(.5f,.5f));

// A uniform shift must come back exactly, including well outside the sampled grid.
var shift=new Vector2(-.003f,.004f);
full.CalibrationJson=Grid(p=>p+shift);
foreach(var p in new[]{new Vector2(.5f,.5f),new Vector2(.04f,.08f),Vector2.Zero,Vector2.One,new Vector2(.2f,.99f)})
    if(Vector2.Distance(full.Transform(p),p+shift)>1e-5f)
        throw new Exception("Uniform shift not reproduced across the panel");

// Scale, shear and offset are what the panel actually shows; the fit must be exact
// everywhere, not only between the nine anchors.
Vector2 Affine(Vector2 p)=>p+new Vector2(.003f-.01f*(p.X-.5f)+.004f*(p.Y-.5f),-.002f+.006f*(p.Y-.5f));
full.CalibrationJson=Grid(Affine);
foreach(var p in new[]{new Vector2(.5f,.5f),Vector2.Zero,Vector2.One,new Vector2(-.05f,1.05f),new Vector2(.73f,.19f)})
    if(Vector2.Distance(full.Transform(p),Affine(p))>1e-5f)
        throw new Exception("Affine distortion not reproduced");

// One shaky tap in a corner must be averaged down, never adopted as geometry,
// and must not buy the curved model.
var rows=System.Text.Json.JsonSerializer.Deserialize<float[][]>(Grid(p=>p+shift));
const float tremor=.002f;
rows[0][2]+=tremor;
full.CalibrationJson=System.Text.Json.JsonSerializer.Serialize(rows);
float delivered=full.Transform(new Vector2(rows[0][0],rows[0][1])).X-(rows[0][0]+shift.X);
if(delivered>tremor*.5f||delivered<tremor*.3f)
    throw new Exception("A single shaky tap was not smoothed away");
if(SecondDifference().Length()>1e-6f)
    throw new Exception("Curvature was fitted to a single shaky tap");

// Curvature that every anchor agrees on is real and must survive.
Vector2 Barrel(Vector2 p)=>p+new Vector2(.003f+.01f*((p.X-.5f)*(p.X-.5f)+(p.Y-.5f)*(p.Y-.5f)),-.002f);
full.CalibrationJson=Grid(Barrel);
foreach(var g in grid)
    if(Vector2.Distance(full.Transform(g),Barrel(g))>1e-5f)
        throw new Exception("Real panel curvature was discarded");
if(SecondDifference().Length()<1e-4f)
    throw new Exception("Curved model degenerated to a plane");

// The nine taps measured on the hardware on 2026-09-15. Tremor across single taps
// leaves the curvature unproven there (F = 1.3 on X, 5.4 on Y, against 9.28),
// so this data must still resolve to a plane.
full.CalibrationJson="[[0.0627817153930664, 0.1236499927662037, 0.06, 0.12], [0.5014854749043782, 0.12287665473090281, 0.5, 0.12], [0.9401892344156901, 0.12465526439525465, 0.94, 0.12], [0.06292667388916015, 0.5015853316695602, 0.06, 0.5], [0.5013840357462566, 0.5013275146484375, 0.5, 0.5], [0.9392762502034505, 0.5024100974754051, 0.94, 0.5], [0.0628976821899414, 0.8809124981915509, 0.06, 0.88], [0.5017898241678874, 0.8799845377604166, 0.5, 0.88], [0.939739990234375, 0.8800103081597223, 0.94, 0.88]]";
if(SecondDifference().Length()>1e-6f)
    throw new Exception("Unproven curvature accepted from real single-tap data");
foreach(var r in System.Text.Json.JsonSerializer.Deserialize<float[][]>(full.CalibrationJson)){
    var residual=full.Transform(new Vector2(r[0],r[1]))-new Vector2(r[2],r[3]);
    if(Math.Abs(residual.X)*1920>1.5f||Math.Abs(residual.Y)*1080>1.5f)
        throw new Exception("Plane fit left more than 1.5px on a measured anchor");
}

full.Emit+=r=>output=r;
full.CalibrationJson=Grid(p=>p+shift);
var scale=new Vector2(69001f,38795f);
var raw=new Vector2(33000,18000);
var want=Vector2.Clamp(raw/scale+shift,Vector2.Zero,Vector2.One)*scale;
// The panel bends the same way under both ends of the pen, so both are corrected.
foreach(bool eraser in new[]{false,true}){
    full.Consume(new Report{Position=raw,Eraser=eraser,Pressure=321,Tilt=new Vector2(3,4),PenButtons=new[]{true,false}});
    var r=(Report)output;
    if(Vector2.Distance(r.Position,want)>1f) throw new Exception($"Position not corrected (eraser={eraser})");
    if(r.Pressure!=321||r.Tilt!=new Vector2(3,4)||!r.PenButtons[0]||r.PenButtons[1])
        throw new Exception("Full calibration changed pen properties");
}
IDeviceReport bare=new DeviceReport(new byte[]{1,2});
full.Consume(bare);
if(!ReferenceEquals(bare,output)) throw new Exception("Report without a position was not passed through");

try { full.CalibrationJson="[[0,0,0,0]]";throw new Exception("Bad grid accepted"); } catch(ArgumentException) {}
try { full.CalibrationJson=Grid(p=>p+new Vector2(.2f,0f));throw new Exception("Excessive correction accepted"); } catch(ArgumentException) {}
Console.WriteLine("PASS: full calibration reproduces shift/affine/curvature, smooths a shaky tap, keeps real data planar, corrects both pen ends and rejects bad grids.");

var tiltComp=new TiltCompensation();
tiltComp.Emit+=r=>output=r;
var at=new Vector2(30000,20000);
// Unmeasured, it changes nothing.
tiltComp.Consume(new Report{Position=at,Tilt=new Vector2(40,-20),Pressure=5});
if(((Report)output).Position!=at) throw new Exception("Tilt compensation moved the pen before being measured");
tiltComp.CoefficientsJson="[[600,0],[0,400]]";
foreach(var (tilt,eraser,expected) in new[]{
    (Vector2.Zero,false,at),
    (new Vector2(45,0),false,at-new Vector2(600*MathF.Sqrt(.5f),0)),
    (new Vector2(0,-45),false,at+new Vector2(0,400*MathF.Sqrt(.5f))),
    (new Vector2(45,0),true,at)}){
    tiltComp.Consume(new Report{Position=at,Tilt=tilt,Eraser=eraser,Pressure=7,PenButtons=new[]{false,true}});
    var r=(Report)output;
    if(Vector2.Distance(r.Position,expected)>.5f) throw new Exception($"Tilt {tilt} eraser={eraser}: got {r.Position}, want {expected}");
    if(r.Tilt!=tilt||r.Pressure!=7||!r.PenButtons[1]) throw new Exception("Tilt compensation changed pen properties");
}
// Both axes leaning 45° projected: the barrel's horizontal part is 1/sqrt(3) on each.
var both=TiltCompensation.Lean(new Vector2(45,45));
if(MathF.Abs(both.X-1/MathF.Sqrt(3))>1e-4f||MathF.Abs(both.Y-both.X)>1e-6f) throw new Exception("Lean geometry");
try { tiltComp.CoefficientsJson="[[1,2]]";throw new Exception("Bad tilt coefficients accepted"); } catch(ArgumentException) {}
try { tiltComp.CoefficientsJson="[[1,2,3],[1,2,3]]";throw new Exception("Three-term tilt coefficients accepted"); } catch(ArgumentException) {}
// Square terms: leaning forwards and backwards by the same angle may shift differently.
tiltComp.CoefficientsJson="[[0,0,0,0,0],[0,300,0,500,0]]";
tiltComp.Consume(new Report{Position=at,Tilt=new Vector2(0,45)});
var fwd=((Report)output).Position;
tiltComp.Consume(new Report{Position=at,Tilt=new Vector2(0,-45)});
var back=((Report)output).Position;
float h=MathF.Sqrt(.5f);
if(MathF.Abs(fwd.Y-(at.Y-300*h-500*h*h))>.5f||MathF.Abs(back.Y-(at.Y+300*h-500*h*h))>.5f||fwd.X!=at.X)
    throw new Exception($"Quadratic tilt: {fwd} {back}");
try { tiltComp.CoefficientsJson="[[99999,0],[0,0]]";throw new Exception("Excessive tilt coefficient accepted"); } catch(ArgumentException) {}
// Near an edge the tablet repeats stale tilt, so the correction fades out there.
tiltComp.CoefficientsJson="[[600,0],[0,400]]";
foreach(var (pos,wantShift) in new[]{
    (new Vector2(34500,19400),true),                // middle: full correction
    (new Vector2(2000,19400),false),                // 10 mm from the left edge: none
    (new Vector2(69001-2000,19400),false),          // 10 mm from the right edge: none
    (new Vector2(34500,38795-1000),true)}){         // 5 mm from the bottom, X still valid
    tiltComp.Consume(new Report{Position=pos,Tilt=new Vector2(45,0)});
    var moved=((Report)output).Position.X!=pos.X;
    if(moved!=wantShift) throw new Exception($"Edge fade at {pos}: moved={moved}");
}
if(MathF.Abs(TiltCompensation.EdgeWeight(12*200,69001)-.5f)>1e-4f) throw new Exception("Edge fade is not halfway at 12 mm");
// With a reference grip, holding the pen that way is never corrected — in the middle
// or at the edge — and other grips fade to it near the edge.
tiltComp.CoefficientsJson="[[600,0,200,0,0],[0,400,0,300,0],[40,10]]";
foreach(var pos in new[]{new Vector2(34500,19400),new Vector2(1000,1000),new Vector2(1900,19400)}){
    tiltComp.Consume(new Report{Position=pos,Tilt=new Vector2(40,10)});
    if(Vector2.Distance(((Report)output).Position,pos)>.01f) throw new Exception($"Reference grip corrected at {pos}");
}
tiltComp.Consume(new Report{Position=new Vector2(34500,19400),Tilt=new Vector2(-30,-20)});
if(Vector2.Distance(((Report)output).Position,new Vector2(34500,19400))<50) throw new Exception("Other grip not corrected in the middle");
tiltComp.Consume(new Report{Position=new Vector2(1000,1000),Tilt=new Vector2(-30,-20)});
if(Vector2.Distance(((Report)output).Position,new Vector2(1000,1000))>.01f) throw new Exception("Other grip corrected in the corner dead zone");
try { tiltComp.CoefficientsJson="[[1,2],[3,4],[99,0]]";throw new Exception("Reference beyond 60 degrees accepted"); } catch(ArgumentException) {}

// The recorder writes what arrived, before the correction, in invariant format.
var prior=System.Globalization.CultureInfo.CurrentCulture;
System.Globalization.CultureInfo.CurrentCulture=new System.Globalization.CultureInfo("pt-BR");
var log=System.IO.Path.GetTempFileName();
tiltComp.RecordPath=log;
tiltComp.Consume(new Report{Position=new Vector2(123.5f,456),Tilt=new Vector2(-12,34),Pressure=900});
tiltComp.RecordPath="";
System.Globalization.CultureInfo.CurrentCulture=prior;
var lines=System.IO.File.ReadAllLines(log);
if(lines.Length!=2||!lines[1].EndsWith(",123.5,456,900,0,-12,34")) throw new Exception("Recorder line: "+string.Join(" | ",lines));
Console.WriteLine("PASS: tilt compensation is inert until measured, removes the coil offset, leaves the eraser and pen properties alone, rejects bad coefficients and records raw reports invariantly.");

struct Report : ITabletReport, ITiltReport, IEraserReport
{
    public byte[] Raw { get; set; }
    public Vector2 Position { get; set; }
    public uint Pressure { get; set; }
    public bool[] PenButtons { get; set; }
    public Vector2 Tilt { get; set; }
    public bool Eraser { get; set; }
}
