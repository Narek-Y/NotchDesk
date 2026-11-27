import AppKit
import SwiftUI

@MainActor
final class LayoutSettings: ObservableObject {
    static let shared = LayoutSettings()
    static let changed = Notification.Name("NotchDesk.layoutChanged")
    @Published var width: Double { didSet { save() } }
    @Published var height: Double { didSet { save() } }
    @Published var wing: Double { didSet { save() } }
    @Published var extraHeight: Double { didSet { save() } }
    @Published var idleExtraWidth: Double { didSet { save() } }
    @Published var idleExtraHeight: Double { didSet { save() } }
    @Published var icon: Double { didSet { save() } }
    @Published var animation: Double { didSet { save() } }
    @Published var cameraWidth = 185.0
    @Published var cameraHeight = 32.0
    @Published var preview = "Expanded"
    var isEditing = false

    private init() {
        let d = UserDefaults.standard
        func value(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let number = d.object(forKey: "layout." + key) as? Double, number.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, number))
        }
        width = value("width", 600, 600...1100)
        height = value("height", 150, 150...400)
        wing = value("wing", 30, 24...120)
        extraHeight = value("extraHeight", 1, 0...80)
        idleExtraWidth = value("idleExtraWidth", -1, -30...200)
        idleExtraHeight = value("idleExtraHeight", 0, 0...80)
        icon = value("icon", 20, 12...20)
        animation = value("animation", 0.55, 0.25...1.2)
        if !d.bool(forKey: "layout.userPresetNov27") {
            width = 600; height = 150; wing = 30; extraHeight = 1
            idleExtraWidth = -1; idleExtraHeight = 0; icon = 20; animation = 0.55
            d.set(true, forKey: "layout.userPresetNov27")
            save()
        }
        if !d.bool(forKey: "layout.idle184Default") {
            idleExtraWidth = -1
            d.set(true, forKey: "layout.idle184Default")
            save()
        }
    }
    private func save() {
        for (key, value) in ["width": width, "height": height, "wing": wing, "extraHeight": extraHeight, "icon": icon, "animation": animation, "idleExtraWidth": idleExtraWidth, "idleExtraHeight": idleExtraHeight] {
            UserDefaults.standard.set(value, forKey: "layout." + key)
        }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
    func reset() { width = 600; height = 150; wing = 30; extraHeight = 1; idleExtraWidth = -1; idleExtraHeight = 0; icon = 20; animation = 0.55 }
    var numbers: String {
        "NotchDesk: expanded \(Int(width)) × \(Int(height)) pt; compact \(Int(cameraWidth + 2 * wing)) × \(Int(cameraHeight + extraHeight)) pt; idle \(Int(cameraWidth + idleExtraWidth)) × \(Int(cameraHeight + idleExtraHeight)) pt; wings \(Int(wing)) pt; icons \(Int(icon)) pt; animation \(String(format: "%.2f", animation)) s; camera \(Int(cameraWidth)) × \(Int(cameraHeight)) pt"
    }
}

@MainActor
final class LayoutSettingsWindow: NSObject, NSWindowDelegate {
    static let shared = LayoutSettingsWindow()
    private var window: NSWindow?
    func show() {
        let settings = LayoutSettings.shared
        settings.isEditing = true
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 690),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "NotchDesk — Developer panel"
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: LayoutSettingsView(settings: settings))
            panel.delegate = self
            panel.center()
            window = panel
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: LayoutSettings.changed, object: nil)
    }
    func windowWillClose(_ notification: Notification) {
        LayoutSettings.shared.isEditing = false
        NotificationCenter.default.post(name: LayoutSettings.changed, object: nil)
    }
}

private struct LayoutSettingsView: View {
    @ObservedObject var settings: LayoutSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Panel size").font(.title2.bold())
            Text("Created by Narek-Y").font(.caption).foregroundStyle(.secondary)
            Text("Changes appear instantly and are saved automatically. The panel stays open while you adjust it.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Preview", selection: $settings.preview) {
                Text("Expanded").tag("Expanded")
                Text("Music").tag("Compact")
                Text("Idle").tag("Idle")
            }.pickerStyle(.segmented)
                .onChange(of: settings.preview) { _, _ in NotificationCenter.default.post(name: LayoutSettings.changed, object: nil) }
            Text("Width ↔ is horizontal. Height ↕ is vertical. All sizes are in screen points.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Expanded panel").font(.headline)
                    row("Expanded width ↔", value: previewBinding($settings.width, "Expanded"), range: 600...1100)
                    row("Expanded height ↕", value: previewBinding($settings.height, "Expanded"), range: 150...400)
                    Divider()
                    Text("Music / AI island").font(.headline)
                    row("Island width ↔", value: Binding(get: { settings.cameraWidth + settings.wing * 2 }, set: {
                        settings.preview = "Compact"; settings.wing = ($0 - settings.cameraWidth) / 2
                    }), range: (settings.cameraWidth + 48)...(settings.cameraWidth + 240))
                    row("Island height ↕", value: Binding(get: { settings.cameraHeight + settings.extraHeight }, set: {
                        settings.preview = "Compact"; settings.extraHeight = $0 - settings.cameraHeight
                    }), range: settings.cameraHeight...(settings.cameraHeight + 80))
                    Divider()
                    Text("Idle island").font(.headline)
                    row("Idle width ↔", value: Binding(get: { settings.cameraWidth + settings.idleExtraWidth }, set: {
                        settings.preview = "Idle"; settings.idleExtraWidth = $0 - settings.cameraWidth
                    }), range: (settings.cameraWidth - 30)...(settings.cameraWidth + 200))
                    row("Idle height ↕", value: Binding(get: { settings.cameraHeight + settings.idleExtraHeight }, set: {
                        settings.preview = "Idle"; settings.idleExtraHeight = $0 - settings.cameraHeight
                    }), range: settings.cameraHeight...(settings.cameraHeight + 80))
                    Divider()
                    row("Artwork size", value: previewBinding($settings.icon, "Compact"), range: 12...20)
                }.padding(.trailing, 6)
            }.frame(minHeight: 295)
            HStack {
                Text("Animation").frame(width: 180, alignment: .leading)
                Slider(value: $settings.animation, in: 0.25...1.2, step: 0.05)
                Text(String(format: "%.2f s", settings.animation)).monospacedDigit().frame(width: 60)
            }
            Text(settings.numbers).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("Reset") { settings.reset() }
                Spacer()
                Button("Copy sizes") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(settings.numbers, forType: .string)
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 500, height: 690)
    }
    private func previewBinding(_ value: Binding<Double>, _ mode: String) -> Binding<Double> {
        Binding(get: { value.wrappedValue }, set: { settings.preview = mode; value.wrappedValue = $0 })
    }
    private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 180, alignment: .leading)
            Slider(value: value, in: range, step: 1).accessibilityLabel(title)
            Text("\(Int(value.wrappedValue)) pt").monospacedDigit().frame(width: 60)
        }
    }
}
