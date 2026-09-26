import AppKit

struct Version: Decodable { let number: Int; let measured: String; let note: String; let rmsPx: Double?; let tilt: Bool; let installed: Bool }

// The start screen: what can be done, and every saved calibration with a way back to it.
final class HomeView: NSView {
    private let status = NSTextField(wrappingLabelWithString: "")
    private let list = NSStackView()

    init(message: String?) {
        super.init(frame: .zero)
        let title = NSTextField(labelWithString: "Calibrar XP-Pen")
        title.font = .systemFont(ofSize: 32, weight: .semibold)
        status.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular); status.textColor = .secondaryLabelColor
        status.preferredMaxLayoutWidth = 1600

        let actions = NSStackView(views: [
            button("Calibrar a tela inteira", #selector(calibrate), primary: true),
            button("Medir a borda de cima", #selector(measureEdge)),
            button("Conferir as pegadas", #selector(checkGrips)),
        ])
        actions.spacing = 16

        let heading = NSTextField(labelWithString: "Versões")
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        list.orientation = .vertical; list.alignment = .leading; list.spacing = 8

        let footer = NSStackView(views: [
            button("Guardar a instalada como versão", #selector(saveCurrent)),
            button("Fechar", #selector(quit)),
        ])
        footer.spacing = 16

        let column = NSStackView(views: [title, status, actions, heading, list, footer])
        column.orientation = .vertical; column.alignment = .leading; column.spacing = 20
        column.setCustomSpacing(36, after: actions); column.setCustomSpacing(36, after: list)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 120),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        reload(message)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { quit() } }

    private func button(_ title: String, _ action: Selector, primary: Bool = false) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded; b.controlSize = .large
        if primary { b.keyEquivalent = "\r" }
        return b
    }

    private func reload(_ message: String?) {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let versions: [Version]
        do {
            versions = try JSONDecoder().decode([Version].self, from: Data(control("versions", "json").utf8))
        } catch {
            status.stringValue = error.localizedDescription; return
        }
        let installed = versions.first(where: \.installed)
        status.stringValue = message ?? (installed.map { "Instalada: versão \($0.number), de \(Self.date($0.measured))." }
            ?? "A calibragem instalada não está entre as versões guardadas.")
        if versions.isEmpty { list.addArrangedSubview(NSTextField(labelWithString: "Nenhuma versão guardada ainda.")) }
        for v in versions.reversed() {
            let rms = v.rmsPx.map { String(format: "verificação %.1f px", $0) } ?? "sem verificação"
            let label = NSTextField(labelWithString: "\(v.installed ? "●" : " ")  \(v.number)   \(Self.date(v.measured))   \(rms)\(v.tilt ? "   + inclinação" : "")   \(v.note)")
            label.font = .monospacedDigitSystemFont(ofSize: 15, weight: v.installed ? .semibold : .regular)
            let use = NSButton(title: v.installed ? "Em uso" : "Usar esta", target: self, action: #selector(use(_:)))
            use.bezelStyle = .rounded; use.tag = v.number; use.isEnabled = !v.installed
            let row = NSStackView(views: [use, label]); row.spacing = 14
            list.addArrangedSubview(row)
        }
    }

    private static func date(_ iso: String) -> String {
        guard let d = ISO8601DateFormatter().date(from: iso) else { return String(iso.prefix(16)) }
        let f = DateFormatter(); f.dateFormat = "dd/MM/yyyy HH:mm"; return f.string(from: d)
    }

    private func run(_ args: String...) {
        do { reload(try control(args.first!, args.count > 1 ? args[1] : "")) }
        catch { reload(error.localizedDescription) }
    }

    @objc private func calibrate() { delegate.calibrate() }
    @objc private func measureEdge() { delegate.measureEdge() }
    @objc private func checkGrips() { delegate.checkGrips() }
    @objc private func use(_ sender: NSButton) { run("use", String(sender.tag)) }
    @objc private func saveCurrent() { run("save", "guardada pelo app") }
    @objc private func quit() { NSApp.terminate(nil) }
}
