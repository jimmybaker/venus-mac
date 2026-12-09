import SwiftUI
import VenusKit

struct MacrosView: View {
    @Environment(MouseStore.self) private var store
    @ViewState private var slot = 0

    var body: some View {
        HSplitView {
            List(0..<Macro.slotCount, id: \.self, selection: Binding(get: { slot }, set: { slot = $0 ?? slot })) { i in
                HStack {
                    Text("\(i + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
                    if let m = store.macros[i] {
                        Text(m.name.isEmpty ? "Untitled" : m.name)
                        Spacer()
                        Text("\(m.events.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text("Empty").foregroundStyle(.tertiary)
                    }
                }
                .tag(i)
            }
            .frame(minWidth: 180, idealWidth: 210, maxWidth: 260)

            Group {
                if store.macrosLoaded {
                    MacroEditor(slot: slot, saved: store.macros[slot])
                        .id(slot)
                } else {
                    ProgressView("Reading macros…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 400)
        }
        .onAppear { store.loadMacros() }
    }
}

struct MacroEditor: View {
    @Environment(MouseStore.self) private var store
    let slot: Int
    let saved: Macro?
    @ViewState private var draft: Macro
    @ViewState private var selection = Set<UUID>()
    @ViewState private var textToType = ""
    @ViewState private var recorder = MacroRecorder()

    init(slot: Int, saved: Macro?) {
        self.slot = slot
        self.saved = saved
        _draft = State(initialValue: saved ?? Macro(name: "Macro \(slot + 1)", events: []))
    }

    private var isDirty: Bool { draft != (saved ?? Macro(name: "Macro \(slot + 1)", events: [])) }
    private var tooLong: Bool { draft.events.count > Macro.maxEvents }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: Binding(get: { draft.name }, set: { draft.name = String($0.utf16.prefix(Macro.maxNameUnits)) ?? draft.name }))
                LabeledContent("Events") {
                    Text("\(draft.events.count) of \(Macro.maxEvents)")
                        .monospacedDigit()
                        .foregroundStyle(tooLong ? .red : .secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 120)

            Table(of: Binding<MacroEvent>.self, selection: $selection) {
                TableColumn("Event") { $e in Text(e.summary) }
                TableColumn("Then wait") { $e in
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { Int(e.delay) }, set: { e.delay = UInt16($0.clamped(3, 65535)) }), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                        Text("ms").foregroundStyle(.secondary)
                    }
                }
                .width(120)
            } rows: {
                ForEach($draft.events) { TableRow($0) }
            }
            .onDeleteCommand { draft.events.removeAll { selection.contains($0.id) } }
            .overlay {
                if draft.events.isEmpty && !recorder.isRecording {
                    ContentUnavailableView("No Events", systemImage: "keyboard",
                                           description: Text("Record keystrokes, type text, or add mouse clicks below."))
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button {
                        if recorder.isRecording { draft.events += recorder.stop() } else { recorder.start() }
                    } label: {
                        Label(recorder.isRecording ? "Stop Recording" : "Record Keys",
                              systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                    }
                    .tint(recorder.isRecording ? .red : nil)
                    if recorder.isRecording {
                        Text("Recording \(recorder.count) events… type in this window").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu("Add Mouse Click") {
                        ForEach([MouseButton.left, .right, .middle], id: \.self) { b in
                            Button(b.name) {
                                draft.events += [MacroEvent(kind: .mouse(b), isDown: true, delay: 30),
                                                 MacroEvent(kind: .mouse(b), isDown: false, delay: 30)]
                            }
                        }
                    }
                    .fixedSize()
                    Button("Remove") { draft.events.removeAll { selection.contains($0.id) } }
                        .disabled(selection.isEmpty)
                    Button("Clear") { draft.events.removeAll() }.disabled(draft.events.isEmpty)
                }
                HStack {
                    TextField("Text to type (US layout)", text: $textToType)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addText)
                    Button("Add Text", action: addText).disabled(textToType.isEmpty)
                }
                HStack {
                    Button("Revert") { draft = saved ?? Macro(name: "Macro \(slot + 1)", events: []) }
                        .disabled(!isDirty)
                    Spacer()
                    if tooLong { Text("Too many events").font(.caption).foregroundStyle(.red) }
                    Button("Save to Slot \(slot + 1)") {
                        Task { _ = await store.save(draft, slot: slot) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isDirty || tooLong || draft.events.isEmpty || store.isBusy || recorder.isRecording)
                }
            }
            .padding()
        }
        .onDisappear { _ = recorder.stop() }
    }

    private func addText() {
        do {
            draft.events += try Macro.typing(textToType)
            textToType = ""
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}

/// Captures key presses in the app window (no system-wide monitoring) and
/// turns them into macro events with the real gaps between them.
@Observable
final class MacroRecorder {
    private(set) var isRecording = false
    private(set) var count = 0
    private var events: [MacroEvent] = []
    private var lastTime: TimeInterval?
    private var monitor: Any?
    private var heldModifiers = Set<MacroModifier>()

    func start() {
        events = []
        count = 0
        lastTime = nil
        heldModifiers = []
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] e in
            self?.handle(e)
            return nil
        }
    }

    func stop() -> [MacroEvent] {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        // Release anything still held so the macro never leaves a key stuck.
        for m in heldModifiers { add(.init(kind: .modifier(m), isDown: false, delay: Macro.minimumDelay), at: nil) }
        heldModifiers = []
        if !events.isEmpty { events[events.count - 1].delay = Macro.minimumDelay }
        let out = events
        events = []
        return out
    }

    private func handle(_ e: NSEvent) {
        guard let usage = HIDKeys.usage(forMacKeyCode: e.keyCode) else { return }
        switch e.type {
        case .keyDown where !e.isARepeat:
            add(.init(kind: .key(usage), isDown: true, delay: Macro.minimumDelay), at: e.timestamp)
        case .keyUp:
            add(.init(kind: .key(usage), isDown: false, delay: Macro.minimumDelay), at: e.timestamp)
        case .flagsChanged:
            guard let m = MacroModifier(hidUsage: usage) else { return }
            let down = !heldModifiers.contains(m)
            if down { heldModifiers.insert(m) } else { heldModifiers.remove(m) }
            add(.init(kind: .modifier(m), isDown: down, delay: Macro.minimumDelay), at: e.timestamp)
        default:
            break
        }
    }

    private func add(_ event: MacroEvent, at time: TimeInterval?) {
        if let time, let last = lastTime, !events.isEmpty {
            let gap = ((time - last) * 1000).rounded()
            events[events.count - 1].delay = UInt16(gap.clamped(Double(Macro.minimumDelay), 65535))
        }
        if let time { lastTime = time }
        events.append(event)
        count = events.count
    }
}
