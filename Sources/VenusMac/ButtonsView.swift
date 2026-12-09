import SwiftUI
import VenusKit

struct ButtonsView: View {
    let config: DeviceConfig
    @ViewState private var selected: ButtonSlot = ButtonSlot.all[0]

    private var side: [ButtonSlot] { Array(ButtonSlot.all.prefix(12)) }
    private var top: [ButtonSlot] { Array(ButtonSlot.all.suffix(4)) }

    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GroupBox("Side Keypad") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(side) { tile($0) }
                        }
                        .padding(6)
                    }
                    GroupBox("Top Buttons") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                            ForEach(top) { tile($0) }
                        }
                        .padding(6)
                    }
                    Text("The two DPI buttons behind the scroll wheel are fixed in the mouse's firmware and can't be remapped.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding()
            }
            .frame(minWidth: 330, idealWidth: 380)

            ActionEditor(slot: selected, saved: config.buttons[selected.index])
                .id(selected)
                .frame(minWidth: 320)
        }
    }

    private func tile(_ slot: ButtonSlot) -> some View {
        let isSelected = slot == selected
        return Button { selected = slot } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(slot.name).font(.caption).foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                Text(config.buttons[slot.index].summary)
                    .font(.callout.weight(.medium))
                    .lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(isSelected ? .white : .primary)
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The kinds of action offered in the editor's picker.
enum ActionKind: String, CaseIterable, Identifiable {
    case mouse = "Mouse Button"
    case key = "Keyboard Shortcut"
    case media = "Media Key"
    case dpi = "DPI"
    case fire = "Rapid Fire / Multi-Click"
    case macro = "Macro"
    case polling = "Cycle Polling Rate"
    case lighting = "Toggle Lighting"
    case disabled = "Disabled"
    var id: String { rawValue }

    init(_ action: ButtonAction) {
        switch action {
        case .mouse: self = .mouse
        case .key: self = .key
        case .media: self = .media
        case .dpi: self = .dpi
        case .fire: self = .fire
        case .macro: self = .macro
        case .pollingRateCycle: self = .polling
        case .lightingToggle: self = .lighting
        case .disabled, .unknown: self = .disabled
        }
    }

    var defaultAction: ButtonAction {
        switch self {
        case .mouse: .mouse(.left)
        case .key: .key(usage: 0x04, modifiers: [])
        case .media: .media(usage: 0xCD)
        case .dpi: .dpi(.cycle)
        case .fire: .fire(delay: 40, count: 3)
        case .macro: .macro(slot: 0, repeatMode: 1)
        case .polling: .pollingRateCycle
        case .lighting: .lightingToggle
        case .disabled: .disabled
        }
    }
}

struct ActionEditor: View {
    @Environment(MouseStore.self) private var store
    let slot: ButtonSlot
    let saved: ButtonAction
    @ViewState private var draft: ButtonAction

    init(slot: ButtonSlot, saved: ButtonAction) {
        self.slot = slot
        self.saved = saved
        _draft = State(initialValue: saved)
    }

    private var kind: Binding<ActionKind> {
        Binding(get: { ActionKind(draft) }, set: { k in
            if k != ActionKind(draft) { draft = k.defaultAction }
        })
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Currently", value: saved.summary)
                Picker("Action", selection: kind) {
                    ForEach(ActionKind.allCases) { Text($0.rawValue).tag($0) }
                }
            } header: {
                Text(slot.name).font(.title2.bold()).foregroundStyle(.primary).padding(.bottom, 4)
            }

            Section { details }

            if slot.index == 7 && draft != .mouse(.left) {
                Section {
                    Label("This removes left click from the mouse. Keep a trackpad or another mouse handy to change it back.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                HStack {
                    Button("Revert") { draft = saved }.disabled(draft == saved)
                    Spacer()
                    Button("Save to Mouse") {
                        Task { _ = await store.apply(draft, to: slot) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft == saved || store.isBusy)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var details: some View {
        switch draft {
        case .mouse(let b):
            Picker("Button", selection: Binding(get: { b }, set: { draft = .mouse($0) })) {
                ForEach(MouseButton.allCases, id: \.self) { Text($0.name).tag($0) }
            }
        case .key(let usage, let mods):
            ShortcutEditor(usage: usage, modifiers: mods) { draft = .key(usage: $0, modifiers: $1) }
        case .media(let usage):
            Picker("Key", selection: Binding(get: { usage }, set: { draft = .media(usage: $0) })) {
                ForEach(MediaKey.all, id: \.usage) { Text($0.name).tag($0.usage) }
            }
        case .dpi(let f):
            Picker("Function", selection: Binding(get: { f }, set: { draft = .dpi($0) })) {
                ForEach(DPIFunction.allCases, id: \.self) { Text($0.name).tag($0) }
            }
        case .fire(let delay, let count):
            Picker("Preset", selection: Binding(get: { draft }, set: { draft = $0 })) {
                Text("Double Click").tag(ButtonAction.doubleClick)
                Text("Triple Click").tag(ButtonAction.tripleClick)
                if draft != .doubleClick && draft != .tripleClick { Text("Custom").tag(draft) }
            }
            Stepper("Clicks: \(count)", value: Binding(get: { Int(count) }, set: { draft = .fire(delay: delay, count: UInt8($0)) }), in: 1...255)
            Stepper("Interval: \(delay) ms", value: Binding(get: { Int(delay) }, set: { draft = .fire(delay: UInt8($0), count: count) }), in: 1...255, step: 5)
            Text("Sends repeated left clicks each time the button is pressed.")
                .font(.caption).foregroundStyle(.secondary)
        case .macro(let s, let mode):
            Picker("Macro", selection: Binding(get: { s }, set: { draft = .macro(slot: $0, repeatMode: mode) })) {
                ForEach(0..<Macro.slotCount, id: \.self) { i in
                    Text(store.macros[i].map { "\(i + 1). \($0.name)" } ?? "Slot \(i + 1)").tag(i)
                }
            }
            MacroRepeatPicker(mode: Binding(get: { mode }, set: { draft = .macro(slot: s, repeatMode: $0) }))
            Text("Record or edit macros in the Macros section.").font(.caption).foregroundStyle(.secondary)
        case .pollingRateCycle:
            Text("Each press steps through 125 → 250 → 500 → 1000 Hz.").foregroundStyle(.secondary)
        case .lightingToggle:
            Text("Each press turns the mouse lighting on or off.").foregroundStyle(.secondary)
        case .disabled:
            Text("The button does nothing.").foregroundStyle(.secondary)
        case .unknown:
            Text("This button holds a setting this app doesn't recognize. Saving replaces it.").foregroundStyle(.secondary)
        }
    }
}

struct MacroRepeatPicker: View {
    @Binding var mode: UInt8
    private enum Kind: Hashable { case once, count, held, toggle }

    var body: some View {
        let kind: Kind = switch mode {
        case 1: .once
        case MacroRepeat.whileHeld: .held
        case MacroRepeat.toggle: .toggle
        default: .count
        }
        Picker("Play", selection: Binding(get: { kind }, set: { k in
            switch k {
            case .once: mode = 1
            case .count: mode = 2
            case .held: mode = MacroRepeat.whileHeld
            case .toggle: mode = MacroRepeat.toggle
            }
        })) {
            Text("Once").tag(Kind.once)
            Text("A number of times").tag(Kind.count)
            Text("While held").tag(Kind.held)
            Text("Until pressed again").tag(Kind.toggle)
        }
        if kind == .count {
            Stepper("Times: \(mode)", value: Binding(get: { Int(mode) }, set: { mode = UInt8($0) }), in: 2...253)
        }
    }
}

/// Records a key + modifiers from a real key press, with manual fallbacks.
struct ShortcutEditor: View {
    let usage: UInt8
    let modifiers: KeyModifiers
    let onChange: (UInt8, KeyModifiers) -> Void
    @ViewState private var recording = false
    @ViewState private var monitor: Any?

    var body: some View {
        LabeledContent("Shortcut") {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Press a key…" : modifiers.symbols + HIDKeys.name(for: usage))
                    .font(.body.monospaced())
                    .frame(minWidth: 140)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
        }
        Picker("Key", selection: Binding(get: { usage }, set: { onChange($0, modifiers) })) {
            ForEach(HIDKeys.all) { Text($0.name).tag($0.usage) }
        }
        HStack {
            Text("Modifiers")
            Spacer()
            ForEach([(KeyModifiers.control, "⌃ Control"), (.option, "⌥ Option"), (.shift, "⇧ Shift"), (.command, "⌘ Command")], id: \.0.rawValue) { mod, label in
                Toggle(label, isOn: Binding(get: { modifiers.contains(mod) }, set: { on in
                    var m = modifiers
                    if on { m.insert(mod) } else { m.remove(mod) }
                    onChange(usage, m)
                }))
                .toggleStyle(.button)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let hid = HIDKeys.usage(forMacKeyCode: event.keyCode) else { return nil }
            var mods = KeyModifiers()
            let flags = event.modifierFlags
            if flags.contains(.control) { mods.insert(.control) }
            if flags.contains(.option) { mods.insert(.option) }
            if flags.contains(.shift) { mods.insert(.shift) }
            if flags.contains(.command) { mods.insert(.command) }
            onChange(hid, mods)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
