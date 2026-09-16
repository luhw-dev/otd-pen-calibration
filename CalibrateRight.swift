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
    let script = root.appendingPathComponent("calibration-control-right.py")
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
    var message = "O centro e o lado esquerdo permanecem como estão."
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
        setAccessibilityLabel("Calibrar o lado direito da Artist Ultra 16")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        start.frame = NSRect(x: bounds.width*0.12, y: 80, width: 220, height: 36)
        close.frame = NSRect(x: bounds.width*0.12+235, y: 80, width: 100, height: 36)
    }
    func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, color: NSColor = .labelColor) {
        let attrs: [NSAttributedString.Key:Any] = [.font: NSFont.systemFont(ofSize:size, weight:bold ? .semibold : .regular), .foregroundColor: color]
        (s as NSString).draw(in:NSRect(x:x,y:y,width:bounds.width-x-60,height:100),withAttributes:attrs)
    }
    var target: NSPoint {
        let ys: [CGFloat] = [0.72,0.5,0.28]
        return NSPoint(x:bounds.width*(phase == 2 ? [0.90, 0.96, 0.985][samples.count % 3] : 0.97),y:bounds.height*ys[samples.count % 3])
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill();bounds.fill()
        let x = bounds.width*0.12
        text("Calibrar lado direito",x:x,y:bounds.height*0.62,size:30,bold:true)
        let heading: String
        switch phase {
        case 1: heading = "Toque \(samples.count+1) de 9"
        case 2: heading = "Verificação \(samples.count+1) de 3"
        case 3: heading = "Calibração salva"
        case 4: heading = "Não foi possível concluir"
        default: heading = "Use a ponta da caneta"
        }
        text(heading,x:x,y:bounds.height*0.52,size:22,bold:true)
        text(message,x:x,y:bounds.height*0.42,size:17,color:.secondaryLabelColor)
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
            _ = try control("begin");phase=1;samples=[];start.isHidden=true
            message="Encoste a ponta no centro da cruz e levante.\nOlhe para a ponta física, não para o cursor.\nSegure a caneta como costuma desenhar."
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
        samples.append(Sample(x:p.x/bounds.width,y:p.y/bounds.height,targetX:t.x/bounds.width,targetY:t.y/bounds.height))
        message="Encoste a ponta na próxima cruz e levante.\nMantenha a mesma postura de desenho."
        if samples.count == (phase == 1 ? 9 : 3) {
            do {
                let file=root.appendingPathComponent("calibration-session-right/\(phase == 1 ? "samples" : "checks").json")
                try JSONEncoder().encode(samples).write(to:file,options:.atomic)
                if phase == 1 {
                    _ = try control("apply",file);phase=2;samples=[]
                    message="O ajuste está em teste.\nToque nas três cruzes para conferir o resultado."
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
        window.title="Calibrar lado direito — XP-Pen"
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
