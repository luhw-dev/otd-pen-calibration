import AppKit

// One app for everything calibration: the full-panel calibration, the top-edge
// measurement and the saved versions. It is installed in ~/Applications but drives
// the control script inside the checkout; build.sh records the checkout path in the
// bundle, and CALIBRATION_ROOT overrides it when running a binary built some other way.
let root = URL(fileURLWithPath:
    ProcessInfo.processInfo.environment["CALIBRATION_ROOT"]
    ?? Bundle.main.object(forInfoDictionaryKey: "CalibrationRoot") as? String
    ?? FileManager.default.currentDirectoryPath)

func control(_ args: String...) throws -> String {
    let script = root.appendingPathComponent("calibration-control-full.py")
    guard FileManager.default.fileExists(atPath: script.path) else {
        throw NSError(domain: "Calibration", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "Não encontrei \(script.path).\nCompile com build.sh ou defina CALIBRATION_ROOT."])
    }
    let p = Process(); let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = [script.path] + args
    p.standardOutput = pipe; p.standardError = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    let text = (String(data: data, encoding: .utf8) ?? "Erro de calibracao").trimmingCharacters(in: .whitespacesAndNewlines)
    if p.terminationStatus != 0 { throw NSError(domain: "Calibration", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
    return text
}

// Set from the proximity monitor: which end of the pen is near the panel.
var eraserNear = false

// While measuring, the cursor sits wherever the pen reads — which is the very offset
// being measured — and it covers the cross. Only the physical tip should be looked at.
class MeasureView: NSView {
    private static let blank = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.blank) }
}

func drawText(_ s: String, in rect: NSRect, size: CGFloat, bold: Bool = false, color: NSColor = .labelColor) {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: color]
    (s as NSString).draw(in: rect, withAttributes: attrs)
}

final class FullScreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var monitor: Any?
    private var cursorHidden = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first(where: { $0.localizedName == "MD160UH" }), abs(screen.frame.width-1920) < 1, abs(screen.frame.height-1080) < 1 else {
            let alert = NSAlert(); alert.messageText = "Tela da XP-Pen não encontrada no mapeamento esperado"; alert.runModal(); NSApp.terminate(nil); return
        }
        // Targets sit where the menu bar and any status bar live, so the window covers them.
        NSApp.presentationOptions = [.hideMenuBar, .hideDock]
        window = FullScreenWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "Calibrar XP-Pen"
        window.level = .screenSaver
        window.isReleasedWhenClosed = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.tabletProximity]) { event in
            eraserNear = event.pointingDeviceType == .eraser; return event
        }
        home()
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    func show(_ view: NSView) {
        view.frame = NSRect(origin: .zero, size: window.frame.size)
        window.contentView = view
        window.makeFirstResponder(view)
        setCursorHidden(view is MeasureView)
    }

    func home(_ message: String? = nil) { show(HomeView(message: message)) }
    func calibrate() { show(CalibrationView()) }
    func measureEdge() { show(EdgeView()) }
    func checkGrips() { show(GripCheckView()) }

    private func setCursorHidden(_ hidden: Bool) {
        guard hidden != cursorHidden else { return }
        hidden ? NSCursor.hide() : NSCursor.unhide()
        cursorHidden = hidden
    }

    func applicationWillTerminate(_ notification: Notification) {
        setCursorHidden(false)
        _ = try? control("rollback")
        // Never leave the driver recording after the app is gone.
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("calibration-session-full/tilt-recording").path) {
            _ = try? control("tilt-record", "stop")
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = Delegate(); app.delegate = delegate
app.run()
