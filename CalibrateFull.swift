import AppKit

// The app is installed in ~/Applications but drives the control script inside the
// checkout. build.sh records the checkout path in the bundle; CALIBRATION_ROOT
// overrides it when running a binary built some other way.
let root = URL(fileURLWithPath:
    ProcessInfo.processInfo.environment["CALIBRATION_ROOT"]
    ?? Bundle.main.object(forInfoDictionaryKey: "CalibrationRoot") as? String
    ?? FileManager.default.currentDirectoryPath)
struct Sample: Codable { let x: Double; let y: Double; let targetX: Double; let targetY: Double }

func control(_ action: String, _ file: URL? = nil) throws -> String {
    let script = root.appendingPathComponent("calibration-control-full.py")
    guard FileManager.default.fileExists(atPath: script.path) else {
        throw NSError(domain: "Calibration", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "Não encontrei \(script.path).\nCompile com build.sh ou defina CALIBRATION_ROOT."])
    }
    let p = Process(); let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = [script.path, action] + (file.map { [$0.path] } ?? [])
    p.standardOutput = pipe; p.standardError = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    let text = String(data: data, encoding: .utf8) ?? "Erro de calibracao"
    if p.terminationStatus != 0 { throw NSError(domain: "Calibration", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
    return text
}

final class CalibrationView: NSView {
    var phase = 0 // 0 ready, 1 measurement, 2 validation, 3 complete, 4 error
    var samples: [Sample] = []
    // Raw taps for the target being measured; committed as one sample once full.
    var taps: [NSPoint] = []
    // Three taps per anchor: the middle value on each axis survives one stray tap,
    // which an average would quietly fold into the calibration.
    static let tapsPerTarget = 3
    // Wider than the screen thirds: the previous grid left a third of the panel
    // unsampled, and the fit is most trustworthy inside the measured span.
    static let gridX: [CGFloat] = [0.04,0.5,0.96]
    static let gridY: [CGFloat] = [0.92,0.5,0.08]
    // Verification belongs where the correction is least constrained, so it checks
    // the corners rather than the middle band it used to.
    static let checkX: [CGFloat] = [0.5,0.05,0.95,0.05,0.95]
    static let checkY: [CGFloat] = [0.5,0.94,0.94,0.06,0.06]
    var message = "Esquerda, centro e direita serão calibrados em conjunto."
    var eraser = false
    let start = NSButton(title: "Começar calibração", target: nil, action: nil)
    let close = NSButton(title: "Fechar", target: nil, action: nil)
    override var acceptsFirstResponder: Bool { true }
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
    func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, color: NSColor = .labelColor) {
        let attrs: [NSAttributedString.Key:Any] = [.font: NSFont.systemFont(ofSize:size, weight:bold ? .semibold : .regular), .foregroundColor: color]
        (s as NSString).draw(in:NSRect(x:x,y:y,width:bounds.width-x-60,height:60),withAttributes:attrs)
    }
    var target: NSPoint {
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
        case 1: heading = "Alvo \(samples.count+1) de 9 · toque \(taps.count+1) de \(Self.tapsPerTarget)"
        case 2: heading = "Verificação \(samples.count+1) de 5"
        case 3: heading = "Calibração salva"
        case 4: heading = "Não foi possível concluir"
        default: heading = "Use a ponta da caneta"
        }
        text(heading,x:bounds.width*0.73,y:bounds.height-85,size:22,bold:true)
        text(message,x:bounds.width*0.35,y:12,size:17,color:.secondaryLabelColor)
        if phase == 1 || phase == 2 {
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
            _ = try control("begin");phase=1;samples=[];taps=[];start.isHidden=true
            message="Encoste a ponta no centro da cruz e levante, \(Self.tapsPerTarget) vezes na mesma cruz.\nOlhe para a ponta física, não para o cursor.\nSegure a caneta como costuma desenhar."
        } catch { phase=4;message=error.localizedDescription }
        needsDisplay=true;window?.makeFirstResponder(self)
    }
    override func tabletProximity(with event: NSEvent) { eraser = event.pointingDeviceType == .eraser }
    override func mouseDown(with event: NSEvent) {
        guard phase == 1 || phase == 2 else { return }
        guard event.subtype == .tabletPoint, !eraser else {
            message="Use a ponta da caneta para tocar na cruz.\nToques do mouse e do dedo não são medidos.";needsDisplay=true;return
        }
        let p=convert(event.locationInWindow,from:nil), t=target
        guard abs(p.x-t.x)<bounds.width*0.04, abs(p.y-t.y)<bounds.height*0.05 else {
            message="Esse toque ficou longe da cruz.\nEncoste a ponta física no centro do alvo.";needsDisplay=true;return
        }
        let needed = phase == 1 ? Self.tapsPerTarget : 1
        taps.append(p)
        if taps.count < needed {
            let left = needed-taps.count
            message="Faltam \(left) toque\(left == 1 ? "" : "s") nesta mesma cruz.\nMantenha a mesma postura de desenho."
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
        taps=[]
        samples.append(Sample(x:mx/bounds.width,y:my/bounds.height,targetX:t.x/bounds.width,targetY:t.y/bounds.height))
        message="Encoste a ponta na próxima cruz e levante.\nMantenha a mesma postura de desenho."
        if samples.count == (phase == 1 ? 9 : 5) {
            do {
                let file=root.appendingPathComponent("calibration-session-full/\(phase == 1 ? "samples" : "checks").json")
                try JSONEncoder().encode(samples).write(to:file,options:.atomic)
                if phase == 1 {
                    _ = try control("apply",file);phase=2;samples=[];taps=[]
                    message="O ajuste está em teste.\nToque uma vez em cada cruz, inclusive nos cantos."
                } else {
                    message=try control("commit",file);phase=3
                }
            } catch {
                _ = try? control("rollback");phase=4;message=error.localizedDescription
            }
        }
        needsDisplay=true
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { finish() } }
    @objc func finish() { _ = try? control("rollback");NSApp.terminate(nil) }
}

final class CalibrationWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var monitor: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen=NSScreen.screens.first(where: { $0.localizedName == "MD160UH" }), abs(screen.frame.width-1920)<1, abs(screen.frame.height-1080)<1 else {
            let alert=NSAlert();alert.messageText="Tela da XP-Pen não encontrada no mapeamento esperado";alert.runModal();NSApp.terminate(nil);return
        }
        window=CalibrationWindow(contentRect:screen.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.title="Calibrar tela inteira — XP-Pen"
        window.level = .floating
        let view=CalibrationView(frame:NSRect(origin:.zero,size:screen.frame.size));window.contentView=view
        window.isReleasedWhenClosed=false
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.tabletProximity]) { event in view.eraser=event.pointingDeviceType == .eraser; return event }
        window.makeKeyAndOrderFront(nil);window.makeFirstResponder(view);NSApp.activate(ignoringOtherApps:true)
    }
    func applicationWillTerminate(_ notification: Notification) { _ = try? control("rollback") }
}
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let delegate=Delegate();app.delegate=delegate
app.run()
