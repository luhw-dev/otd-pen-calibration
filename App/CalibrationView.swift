import AppKit

struct Sample: Codable {
    let x: Double; let y: Double; let targetX: Double; let targetY: Double
    // The individual taps, one per grip; the control script matches them with the
    // tilt the driver recorded for each.
    var taps: [[Double]]? = nil
}

final class CalibrationView: MeasureView {
    var phase = 0 // 0 ready, 5 tilt, 1 position, 2 validation, 3 complete, 4 error
    var samples: [Sample] = []
    var tiltTargets: [Sample] = []
    // Raw taps for the target being measured; committed as one sample once full.
    var taps: [NSPoint] = []
    // Three taps per anchor: the middle value on each axis survives one stray tap,
    // which an average would quietly fold into the calibration.
    static let tapsPerTarget = 3
    // First stage: where the eye sees the tip shifts with the grip, so each tap of a
    // tilt cross leans a different way — every direction, so no angle is left to
    // extrapolation. Only the middle of the panel: within ~17 mm of an edge the tablet
    // freezes one tilt axis, and a stale tilt would teach the wrong correction.
    static let tiltX: [CGFloat] = [0.5,0.3,0.7]
    static let tiltY: [CGFloat] = [0.5,0.7,0.3]
    static let grips = ["caneta em pé, reta em relação à tela",
                        "corpo da caneta apontando para você",
                        "corpo da caneta apontando para o topo da tela",
                        "corpo da caneta apontando para a esquerda",
                        "corpo da caneta apontando para a direita"]
    // Wider than the screen thirds: the previous grid left a third of the panel
    // unsampled, and the fit is most trustworthy inside the measured span.
    static let gridX: [CGFloat] = [0.04,0.5,0.96]
    static let gridY: [CGFloat] = [0.92,0.5,0.08]
    // Verification belongs where the correction is least constrained, so it checks
    // the corners rather than the middle band it used to.
    static let checkX: [CGFloat] = [0.5,0.05,0.95,0.05,0.95]
    static let checkY: [CGFloat] = [0.5,0.94,0.94,0.06,0.06]
    var message = "Esquerda, centro e direita serão calibrados em conjunto.\nO cursor fica escondido durante a medição: olhe só para a ponta da caneta."
    let start = NSButton(title: "Começar calibração", target: nil, action: nil)
    let close = NSButton(title: "Voltar", target: nil, action: nil)
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for button in [start,close] { button.bezelStyle = .rounded; addSubview(button) }
        start.target = self; start.action = #selector(begin)
        close.target = self; close.action = #selector(finish)
        setAccessibilityLabel("Calibrar toda a tela da Artist Ultra 16")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        start.frame = NSRect(x: 60, y: 24, width: 220, height: 36)
        close.frame = NSRect(x: 295, y: 24, width: 100, height: 36)
    }
    // Text is laid out from the top of its box, so the box height decides where it sits.
    func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, color: NSColor = .labelColor, height: CGFloat = 60) {
        drawText(s, in: NSRect(x:x,y:y,width:bounds.width-x-60,height:height), size: size, bold: bold, color: color)
    }
    var target: NSPoint {
        if phase == 5 {
            let i = tiltTargets.count
            return NSPoint(x:bounds.width*Self.tiltX[i],y:bounds.height*Self.tiltY[i])
        }
        if phase == 2 {
            let i = samples.count % 5
            return NSPoint(x:bounds.width*Self.checkX[i],y:bounds.height*Self.checkY[i])
        }
        let i = samples.count % 9
        return NSPoint(x:bounds.width*Self.gridX[i%3],y:bounds.height*Self.gridY[i/3])
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill();bounds.fill()
        let x: CGFloat = 60
        text("Calibrar tela inteira",x:x,y:bounds.height-85,size:30,bold:true)
        let heading: String
        switch phase {
        case 5: heading = "Inclinação \(tiltTargets.count+1) de 3 · toque \(taps.count+1): \(Self.grips[taps.count])"
        case 1: heading = "Posição \(samples.count+1) de 9 · toque \(taps.count+1) de \(Self.tapsPerTarget)"
        case 2: heading = "Verificação \(samples.count+1) de 5"
        case 3: heading = "Calibração salva"
        case 4: heading = "Não foi possível concluir"
        default: heading = "Use a ponta da caneta"
        }
        text(heading,x:bounds.width*0.45,y:bounds.height-85,size:22,bold:true)
        text(message,x:bounds.width*0.35,y:12,size:17,color:.secondaryLabelColor,height:100)
        if phase == 1 || phase == 2 || phase == 5 {
            let p = target
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(ovalIn:NSRect(x:p.x-22,y:p.y-22,width:44,height:44));ring.lineWidth=2;ring.stroke()
            let cross=NSBezierPath();cross.lineWidth=1
            cross.move(to:NSPoint(x:p.x-36,y:p.y));cross.line(to:NSPoint(x:p.x+36,y:p.y))
            cross.move(to:NSPoint(x:p.x,y:p.y-36));cross.line(to:NSPoint(x:p.x,y:p.y+36));cross.stroke()
            NSColor.labelColor.setFill();NSBezierPath(ovalIn:NSRect(x:p.x-2,y:p.y-2,width:4,height:4)).fill()
        }
    }
    @objc func begin() {
        do {
            _ = try control("begin");phase=5;samples=[];tiltTargets=[];taps=[];start.isHidden=true
            message="Primeiro a inclinação: 3 cruzes, 5 toques rápidos em cada, cada um com a caneta inclinada uns 30 a 45° para um lado (está escrito em cima).\nNão deite a caneta: passando de 60° a mesa não mede a inclinação e às vezes nem registra o toque.\nMire a ponta no centro da cruz como você enxerga, com a cabeça onde ela costuma ficar. O cursor está escondido."
        } catch { phase=4;message=error.localizedDescription }
        needsDisplay=true;window?.makeFirstResponder(self)
    }
    override func mouseDown(with event: NSEvent) {
        guard phase == 1 || phase == 2 || phase == 5 else { return }
        guard event.subtype == .tabletPoint, !eraserNear else {
            message="Use a ponta da caneta para tocar na cruz.\nToques do mouse e do dedo não são medidos.";needsDisplay=true;return
        }
        let p=convert(event.locationInWindow,from:nil), t=target
        guard abs(p.x-t.x)<bounds.width*0.04, abs(p.y-t.y)<bounds.height*0.05 else {
            message="Esse toque ficou longe da cruz.\nEncoste a ponta física no centro do alvo.";needsDisplay=true;return
        }
        let needed = phase == 5 ? Self.grips.count : phase == 1 ? Self.tapsPerTarget : 1
        taps.append(p)
        if taps.count < needed {
            let left = needed-taps.count
            message="Faltam \(left) toque\(left == 1 ? "" : "s") nesta mesma cruz."
                + (phase == 5 ? "\nPróximo: \(Self.grips[taps.count])." : "\nDo jeito que você desenha.")
            needsDisplay=true;return
        }
        // Taps that disagree with each other say nothing about the panel.
        guard taps.map(\.x).max()!-taps.map(\.x).min()! < bounds.width*0.03,
              taps.map(\.y).max()!-taps.map(\.y).min()! < bounds.height*0.03 else {
            taps=[]
            message="Os toques ficaram espalhados demais.\nRepita os \(needed) toques nesta cruz."
            needsDisplay=true;return
        }
        let mx=taps.map(\.x).sorted()[taps.count/2], my=taps.map(\.y).sorted()[taps.count/2]
        // Each tap is kept: the control script pairs it with the tilt the driver recorded.
        let each: [[Double]]? = phase == 2 ? nil : taps.map { [$0.x/bounds.width, $0.y/bounds.height] }
        taps=[]
        let sample = Sample(x:mx/bounds.width,y:my/bounds.height,targetX:t.x/bounds.width,targetY:t.y/bounds.height,taps:each)
        if phase == 5 {
            tiltTargets.append(sample)
            if tiltTargets.count < Self.tiltX.count {
                message="Próxima cruz. Toque 1: \(Self.grips[0])."
            } else {
                do {
                    let file=root.appendingPathComponent("calibration-session-full/tilt-targets.json")
                    try JSONEncoder().encode(tiltTargets).write(to:file,options:.atomic)
                    phase=1
                    message="Agora a posição: 9 cruzes, 3 toques rápidos em cada, segurando a caneta do jeito que você desenha."
                } catch { _ = try? control("rollback");phase=4;message=error.localizedDescription }
            }
            needsDisplay=true;return
        }
        samples.append(sample)
        message = "Próxima cruz, do jeito que você desenha."
        if samples.count == (phase == 1 ? 9 : 5) {
            do {
                let file=root.appendingPathComponent("calibration-session-full/\(phase == 1 ? "samples" : "checks").json")
                try JSONEncoder().encode(samples).write(to:file,options:.atomic)
                if phase == 1 {
                    _ = try control("apply",file.path);phase=2;samples=[];taps=[]
                    message="O ajuste está em teste.\nToque uma vez em cada cruz, do jeito que você desenha."
                } else {
                    message=try control("commit",file.path);phase=3
                    delegate.home(message);return
                }
            } catch {
                _ = try? control("rollback");phase=4;message=error.localizedDescription
            }
        }
        needsDisplay=true
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { finish() } }
    @objc func finish() {
        _ = try? control("rollback")
        delegate.home(phase == 1 || phase == 2 || phase == 5 ? "Calibração cancelada; nada foi mudado." : nil)
    }
}
