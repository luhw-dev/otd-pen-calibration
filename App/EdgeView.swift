import AppKit

// Measures what is left over *with* the calibration on, in the band the nine-point
// grid never sampled: the top 8% of the panel. Nothing is installed or changed; the
// taps are written to calibration-session-full/edge-*.json for analysis.
struct Tap: Codable { let x: Double; let y: Double; let tiltX: Double; let tiltY: Double; let pressure: Double }
struct EdgeResult: Codable { let targetX: Double; let targetY: Double; let taps: [Tap] }

final class EdgeView: MeasureView {
    // Rows are in pixels from the top edge; the middle row is a reference, so an
    // offset that shows up everywhere can be told apart from one at the edge.
    static let rowsPx: [CGFloat] = [12, 35, 90, 540]
    static let columns: [CGFloat] = [0.1, 0.3, 0.5, 0.7, 0.9]
    static let tapsPerTarget = 2
    lazy var targets: [NSPoint] = Self.rowsPx.flatMap { row in
        (row == 540 ? [0.1, 0.5, 0.9] : Self.columns).map { NSPoint(x: bounds.width*$0, y: bounds.height-row) }
    }
    var results: [EdgeResult] = []
    var taps: [Tap] = []
    var message = "Toque \(tapsPerTarget) vezes no centro de cada cruz com a ponta da caneta.\nO cursor fica escondido: olhe para a ponta física. Segure a caneta como costuma desenhar."
    var done: Bool { results.count == targets.count }

    func text(_ s: String, at y: CGFloat, size: CGFloat, bold: Bool = false, color: NSColor = .labelColor) {
        drawText(s, in: NSRect(x: 60, y: y, width: bounds.width-120, height: size*8), size: size, bold: bold, color: color)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        if done { drawResults(); return }
        text("Medir a borda de cima · alvo \(results.count+1) de \(targets.count) · toque \(taps.count+1) de \(Self.tapsPerTarget)", at: bounds.height*0.62, size: 22, bold: true)
        text(message + "\nEsc volta ao início sem guardar.", at: bounds.height*0.62-60, size: 17, color: .secondaryLabelColor)
        let p = targets[results.count]
        NSColor.controlAccentColor.setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x-10, y: p.y-10, width: 20, height: 20)); ring.lineWidth = 1.5; ring.stroke()
        let cross = NSBezierPath(); cross.lineWidth = 1
        cross.move(to: NSPoint(x: p.x-40, y: p.y)); cross.line(to: NSPoint(x: p.x+40, y: p.y))
        cross.move(to: NSPoint(x: p.x, y: p.y-40)); cross.line(to: NSPoint(x: p.x, y: min(p.y+40, bounds.height))); cross.stroke()
        NSColor.labelColor.setFill(); NSBezierPath(ovalIn: NSRect(x: p.x-1.5, y: p.y-1.5, width: 3, height: 3)).fill()
    }

    // Offset of each target in screen pixels, positive = cursor right of / below the tip.
    func drawResults() {
        var lines = ["Resultado (cursor em relação à ponta, em px; + = direita / abaixo)", ""]
        for row in Self.rowsPx {
            let cells = results.filter { abs($0.targetY*bounds.height-row) < 1 }.map { r -> String in
                let dx = r.taps.map { $0.x-r.targetX }.reduce(0,+)/Double(r.taps.count)*bounds.width
                let dy = r.taps.map { $0.y-r.targetY }.reduce(0,+)/Double(r.taps.count)*bounds.height
                return String(format: "%+5.1f, %+5.1f", dx, dy)
            }
            lines.append(String(format: "%4.0f px do topo:   ", row) + cells.joined(separator: "    "))
        }
        lines += ["", message]
        text(lines.joined(separator: "\n"), at: bounds.height*0.3, size: 17)
    }

    override func mouseDown(with event: NSEvent) {
        guard !done else { delegate.home("Medição da borda guardada."); return }
        guard event.subtype == .tabletPoint, !eraserNear else {
            message = "Use a ponta da caneta. Mouse, dedo e borracha não são medidos."; needsDisplay = true; return
        }
        let p = convert(event.locationInWindow, from: nil), t = targets[results.count]
        guard abs(p.x-t.x) < 40, abs(p.y-t.y) < 40 else {
            message = "Esse toque ficou longe da cruz. Encoste a ponta física no centro do alvo."; needsDisplay = true; return
        }
        // Stored top-down, like the calibration samples.
        taps.append(Tap(x: p.x/bounds.width, y: 1-p.y/bounds.height, tiltX: Double(event.tilt.x), tiltY: Double(event.tilt.y), pressure: Double(event.pressure)))
        message = "Toque de novo na mesma cruz."
        if taps.count == Self.tapsPerTarget {
            results.append(EdgeResult(targetX: t.x/bounds.width, targetY: 1-t.y/bounds.height, taps: taps)); taps = []
            message = "Próxima cruz."
            if done { save() }
        }
        needsDisplay = true
    }

    func save() {
        let dir = root.appendingPathComponent("calibration-session-full")
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let file = dir.appendingPathComponent("edge-\(stamp).json")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = .prettyPrinted
            try encoder.encode(results).write(to: file, options: .atomic)
            message = "Salvo em \(file.lastPathComponent). Toque em qualquer lugar para voltar."
        } catch { message = "Não consegui salvar: \(error.localizedDescription)" }
    }

    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { delegate.home() } }
}
