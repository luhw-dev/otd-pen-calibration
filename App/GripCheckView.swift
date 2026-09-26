import AppKit

// Checks the installed calibration grip by grip, at increasing distances from the
// edges: the tilt correction is learned in the middle, and the tablet stops measuring
// tilt close to an edge, so this is where it can fall apart. Nothing is changed; the
// driver records each tap's tilt and the control script pairs it with the error seen.
final class GripCheckView: MeasureView {
    struct Spot { let label: String; let x: CGFloat; let y: CGFloat }
    // Panel is 345 × 194 mm; y counts from the bottom, as in AppKit.
    static let spots = [
        Spot(label: "centro", x: 0.5, y: 0.5),
        Spot(label: "esquerda, 4 cm", x: 40/345, y: 0.5),
        Spot(label: "esquerda, 1,5 cm", x: 15/345, y: 0.5),
        Spot(label: "direita, 4 cm", x: 1-40/345, y: 0.5),
        Spot(label: "topo, 4 cm", x: 0.5, y: 1-40/194),
        Spot(label: "topo, 1,5 cm", x: 0.5, y: 1-15/194),
        Spot(label: "baixo, 4 cm", x: 0.5, y: 40/194),
    ]
    var done: [Sample] = []
    var taps: [NSPoint] = []
    var recording = false
    var message = "Em cada cruz, 5 toques rápidos, um em cada pegada (escrita em cima), uns 30 a 45°.\nMire a ponta no centro da cruz como você enxerga. Nada é mudado; só medido.\nEsc volta ao início."

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !recording else { return }
        do { _ = try control("tilt-record", "start"); recording = true }
        catch { message = error.localizedDescription }
        needsDisplay = true
    }

    var spot: Spot { Self.spots[done.count] }
    var target: NSPoint { NSPoint(x: bounds.width*spot.x, y: bounds.height*spot.y) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        let grip = CalibrationView.grips[taps.count]
        drawText("Conferir pegadas · \(spot.label) (\(done.count+1) de \(Self.spots.count)) · toque \(taps.count+1): \(grip)",
                 in: NSRect(x: 60, y: bounds.height*0.62, width: bounds.width-120, height: 40), size: 22, bold: true)
        drawText(message, in: NSRect(x: 60, y: bounds.height*0.62-90, width: bounds.width-120, height: 90), size: 17, color: .secondaryLabelColor)
        let p = target
        NSColor.controlAccentColor.setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x-12, y: p.y-12, width: 24, height: 24)); ring.lineWidth = 1.5; ring.stroke()
        let cross = NSBezierPath(); cross.lineWidth = 1
        cross.move(to: NSPoint(x: p.x-40, y: p.y)); cross.line(to: NSPoint(x: p.x+40, y: p.y))
        cross.move(to: NSPoint(x: p.x, y: p.y-40)); cross.line(to: NSPoint(x: p.x, y: p.y+40)); cross.stroke()
        NSColor.labelColor.setFill(); NSBezierPath(ovalIn: NSRect(x: p.x-1.5, y: p.y-1.5, width: 3, height: 3)).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard recording else { return }
        guard event.subtype == .tabletPoint, !eraserNear else {
            message = "Use a ponta da caneta. Mouse, dedo e borracha não são medidos."; needsDisplay = true; return
        }
        let p = convert(event.locationInWindow, from: nil), t = target
        guard abs(p.x-t.x) < 50, abs(p.y-t.y) < 50 else {
            message = "Esse toque ficou longe da cruz. Encoste a ponta física no centro do alvo."; needsDisplay = true; return
        }
        taps.append(p)
        guard taps.count == CalibrationView.grips.count else {
            message = "Próximo: \(CalibrationView.grips[taps.count])."; needsDisplay = true; return
        }
        done.append(Sample(x: 0, y: 0, targetX: t.x/bounds.width, targetY: t.y/bounds.height,
                           taps: taps.map { [$0.x/bounds.width, $0.y/bounds.height] }))
        taps = []
        if done.count < Self.spots.count {
            message = "Próxima cruz. Toque 1: \(CalibrationView.grips[0])."; needsDisplay = true; return
        }
        finish()
    }

    func stop() -> String? {
        guard recording else { return nil }
        recording = false
        return try? control("tilt-record", "stop")
    }

    func finish() {
        guard let csv = stop(), !csv.isEmpty else { delegate.home("A gravação não foi encontrada."); return }
        let file = root.appendingPathComponent("calibration-session-full/grip-check.json")
        do {
            try JSONEncoder().encode(done).write(to: file, options: .atomic)
            delegate.home(try control("grip-check", csv, file.path))
        } catch { delegate.home("Não consegui conferir: \(error.localizedDescription)") }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { _ = stop(); delegate.home() }
    }
}
