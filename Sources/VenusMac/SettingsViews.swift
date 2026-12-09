import SwiftUI
import VenusKit

// MARK: - DPI & polling

struct PerformanceView: View {
    @Environment(MouseStore.self) private var store
    let config: DeviceConfig
    @ViewState private var dpi: DPISettings
    @ViewState private var polling: PollingRate

    init(config: DeviceConfig) {
        self.config = config
        _dpi = State(initialValue: config.dpi)
        _polling = State(initialValue: config.polling ?? .hz1000)
    }

    var body: some View {
        let steps = store.sensor.steps
        Form {
            Section {
                Stepper("Stages: \(dpi.enabledCount)", value: $dpi.enabledCount, in: 1...DPISettings.maxStages)
                ForEach(0..<dpi.enabledCount, id: \.self) { i in
                    let index = Binding<Double>(
                        get: { Double(steps.firstIndex(of: store.sensor.nearest(dpi.stages[i]).dpi) ?? 0) },
                        set: { dpi.stages[i] = steps[Int($0.rounded())] })
                    LabeledContent("Stage \(i + 1)") {
                        HStack {
                            Slider(value: index, in: 0...Double(steps.count - 1))
                            Text("\(dpi.stages[i])")
                                .font(.body.monospacedDigit())
                                .frame(width: 56, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("DPI Stages")
            } footer: {
                Text("The DPI button on top of the mouse cycles through these stages. Sensor: \(store.sensor.name), \(steps.first ?? 0)–\(steps.last ?? 0) DPI.")
            }
            Section {
                HStack {
                    Button("Revert") { dpi = config.dpi }.disabled(dpi == config.dpi)
                    Spacer()
                    Button("Save DPI to Mouse") { Task { _ = await store.apply(dpi: dpi) } }
                        .disabled(dpi == config.dpi || store.isBusy)
                }
            }

            Section {
                Picker("Polling rate", selection: $polling) {
                    ForEach(PollingRate.allCases) { Text("\($0.rawValue) Hz").tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Spacer()
                    Button("Save Polling Rate") { Task { _ = await store.apply(polling: polling) } }
                        .disabled(polling == config.polling || store.isBusy)
                }
            } header: {
                Text("Polling Rate")
            } footer: {
                Text("How often the mouse reports its position. Higher is smoother; lower saves battery.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Lighting

struct LightingView: View {
    @Environment(MouseStore.self) private var store
    let saved: LightingSettings
    @ViewState private var draft: LightingSettings

    init(saved: LightingSettings) {
        self.saved = saved
        _draft = State(initialValue: saved)
    }

    /// Quick-pick colors offered by the vendor's Windows utility.
    static let swatches: [UInt32] = [
        0xFF0000, 0xE4007F, 0xE83828, 0xEA5514, 0xF39800, 0xFFF100, 0xF8B62D, 0x8FC31F, 0x00FF00,
        0x2EA7E0, 0x036EB8, 0x172A88, 0x171C61, 0x601986, 0xA40B5D, 0x00A29A, 0x0000FF, 0xC24194,
        0xE8F0D3, 0xBAD17B, 0x8CB324, 0x69861B, 0xBF7526, 0xFF9C33, 0xFFC485, 0xD171AE, 0xB31279,
    ]

    private var color: Binding<Color> {
        Binding(get: {
            Color(red: Double(draft.red) / 255, green: Double(draft.green) / 255, blue: Double(draft.blue) / 255)
        }, set: { c in
            guard let rgb = NSColor(c).usingColorSpace(.sRGB) else { return }
            draft.red = UInt8((rgb.redComponent * 255).rounded().clamped(0, 255))
            draft.green = UInt8((rgb.greenComponent * 255).rounded().clamped(0, 255))
            draft.blue = UInt8((rgb.blueComponent * 255).rounded().clamped(0, 255))
        })
    }

    var body: some View {
        Form {
            Section("Effect") {
                Picker("Mode", selection: $draft.mode) {
                    ForEach(LightingMode.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if draft.mode.hasColor {
                Section("Color") {
                    ColorPicker("Color", selection: color, supportsOpacity: false)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 9), alignment: .leading, spacing: 8) {
                        ForEach(Self.swatches, id: \.self) { hex in
                            let (r, g, b) = (UInt8(hex >> 16), UInt8(hex >> 8 & 0xFF), UInt8(hex & 0xFF))
                            Button {
                                (draft.red, draft.green, draft.blue) = (r, g, b)
                            } label: {
                                Circle()
                                    .fill(Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255))
                                    .overlay(Circle().strokeBorder(.primary.opacity(
                                        (draft.red, draft.green, draft.blue) == (r, g, b) ? 0.9 : 0.15), lineWidth: 2))
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            if draft.mode != .off {
                Section("Intensity") {
                    LabeledContent("Brightness") {
                        HStack {
                            Slider(value: Binding(get: { Double(draft.brightness) }, set: { draft.brightness = UInt8($0) }), in: 1...255)
                            Text("\(Int((Double(draft.brightness) / 255 * 100).rounded()))%")
                                .font(.body.monospacedDigit()).frame(width: 44, alignment: .trailing)
                        }
                    }
                    if draft.mode.isAnimated {
                        LabeledContent("Speed") {
                            HStack {
                                Text("Fast").font(.caption).foregroundStyle(.secondary)
                                Slider(value: Binding(get: { Double(draft.speed) }, set: { draft.speed = UInt8($0) }), in: 1...5, step: 1)
                                Text("Slow").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section {
                HStack {
                    Button("Revert") { draft = saved }.disabled(draft == saved)
                    Spacer()
                    Button("Save Lighting to Mouse") { Task { _ = await store.apply(lighting: draft) } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(draft == saved || store.isBusy)
                }
            } footer: {
                if store.device?.isWirelessReceiver == true {
                    Text("On wireless, the mouse may switch its lights off after a while to save battery.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}

// MARK: - Device

struct DeviceView: View {
    @Environment(MouseStore.self) private var store
    @ViewState private var confirmReset = false

    var body: some View {
        Form {
            if let d = store.device {
                Section("Mouse") {
                    LabeledContent("Model", value: "UtechSmart Venus Pro")
                    LabeledContent("Connected by", value: d.connectionName)
                    LabeledContent("USB ID", value: String(format: "25a7:%04x", d.productID))
                    LabeledContent("Sensor", value: d.sensor.name)
                    LabeledContent("Firmware", value: String(format: "%x.%02x", d.bcdDevice >> 8, d.bcdDevice & 0xFF))
                }
                Section("Battery") {
                    if let b = store.battery {
                        LabeledContent("Level") {
                            Label("\(b.percent)%", systemImage: BatteryView.symbol(b))
                        }
                        LabeledContent("Power", value: b.wired ? "USB cable" : "Battery")
                    } else {
                        Text("Unknown").foregroundStyle(.secondary)
                    }
                    Button("Check Now") { store.refreshBattery() }.disabled(store.isBusy)
                }
                Section {
                    Button("Restore Factory Settings…", role: .destructive) { confirmReset = true }
                        .disabled(store.isBusy)
                } footer: {
                    Text("Resets buttons, DPI, polling rate and lighting, and erases all hardware macros.")
                }
            }
            if !store.log.isEmpty {
                Section("Activity") {
                    ScrollView {
                        Text(store.log.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Restore factory settings?", isPresented: $confirmReset) {
            Button("Erase Settings and Macros", role: .destructive) { store.factoryReset() }
        } message: {
            Text("Every button mapping, DPI stage, lighting setting and hardware macro on the mouse will be erased. This can't be undone.")
        }
    }
}
