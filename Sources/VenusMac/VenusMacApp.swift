import SwiftUI
import VenusKit

@main
struct VenusMacApp: App {
    @ViewState private var store = MouseStore()

    init() {
        // `--selftest <file>`: read-only hardware check used during development.
        if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
            SelfTest.run(output: CommandLine.arguments[i + 1])
        }
    }

    var body: some Scene {
        Window("Venus Mac", id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 820, minHeight: 560)
                .onAppear { store.start() }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload from Mouse") { store.reload() }
                    .keyboardShortcut("r")
                    .disabled(store.device == nil || store.isBusy)
            }
        }
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case buttons = "Buttons"
    case dpi = "DPI & Polling"
    case lighting = "Lighting"
    case macros = "Macros"
    case device = "Device"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .buttons: "computermouse"
        case .dpi: "gauge.with.dots.needle.67percent"
        case .lighting: "lightbulb.led"
        case .macros: "keyboard"
        case .device: "info.circle"
        }
    }
}

struct ContentView: View {
    @Environment(MouseStore.self) private var store
    @ViewState private var section: Pane = .buttons

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(Pane.allCases, selection: $section) { s in
                Label(s.rawValue, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            .safeAreaInset(edge: .bottom) { DeviceBadge().padding(10) }
        } detail: {
            Group {
                if store.access != .granted && store.config == nil {
                    PermissionView()
                } else if store.device == nil {
                    ContentUnavailableView("No Venus Pro Connected", systemImage: "computermouse",
                                           description: Text("Plug in the 2.4 GHz receiver or the USB cable."))
                } else if let config = store.config {
                    switch section {
                    case .buttons: ButtonsView(config: config)
                    case .dpi: PerformanceView(config: config)
                    case .lighting: LightingView(saved: config.lighting)
                    case .macros: MacrosView()
                    case .device: DeviceView()
                    }
                } else if store.isBusy {
                    ProgressView(store.busyMessage ?? "")
                } else {
                    ContentUnavailableView {
                        Label("Couldn't Read the Mouse", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("If it's wireless, move the mouse to wake it, then try again.")
                    } actions: {
                        Button("Try Again") { store.reload() }
                    }
                }
            }
            .navigationTitle(section.rawValue)
            .toolbar {
                ToolbarItem {
                    Button { store.reload() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                        .help("Read the current settings from the mouse")
                        .disabled(store.device == nil || store.isBusy || store.access != .granted)
                }
            }
            .overlay(alignment: .bottom) {
                if let message = store.busyMessage, store.config != nil {
                    BusyBanner(message: message, progress: store.progress).padding()
                }
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { store.errorMessage != nil },
                                                           set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

struct DeviceBadge: View {
    @Environment(MouseStore.self) private var store
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(store.device == nil ? Color.secondary : Color.green).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(store.device == nil ? "Not connected" : "Venus Pro").font(.callout.weight(.medium))
                if let d = store.device {
                    Text(d.connectionName).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let b = store.battery {
                Label("\(b.percent)%", systemImage: BatteryView.symbol(b))
                    .labelStyle(.titleAndIcon)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(b.percent <= 20 ? .red : .secondary)
            }
        }
    }
}

enum BatteryView {
    static func symbol(_ b: BatteryStatus) -> String {
        if b.wired { return "battery.100.bolt" }
        switch b.percent {
        case 76...: return "battery.100"
        case 51...75: return "battery.75"
        case 26...50: return "battery.50"
        case 11...25: return "battery.25"
        default: return "battery.0"
        }
    }
}

struct BusyBanner: View {
    let message: String
    let progress: Double?
    var body: some View {
        HStack(spacing: 10) {
            if let progress {
                ProgressView(value: progress).frame(width: 80)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(message).font(.callout)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
    }
}

struct PermissionView: View {
    @Environment(MouseStore.self) private var store
    var body: some View {
        ContentUnavailableView {
            Label("Allow Input Monitoring", systemImage: "hand.raised")
        } description: {
            Text("The Venus Pro's settings channel shares a USB interface with its keyboard keys, so macOS requires Input Monitoring permission before any app can talk to it. Venus Mac only exchanges settings with the mouse; it doesn't read your typing.")
        } actions: {
            Button("Allow Access…") { store.requestAccess() }
                .buttonStyle(.borderedProminent)
            Button("Open Privacy Settings") { store.openPrivacySettings() }
        }
    }
}
