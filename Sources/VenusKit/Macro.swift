import Foundation

/// One step of a hardware macro. `delay` is the time (ms) after this event
/// before the next one runs.
public struct MacroEvent: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case key(UInt8)                 // HID keyboard usage
        case modifier(MacroModifier)
        case mouse(MouseButton)
    }

    public var id = UUID()
    public var kind: Kind
    public var isDown: Bool
    public var delay: UInt16

    public init(kind: Kind, isDown: Bool, delay: UInt16) {
        self.kind = kind
        self.isDown = isDown
        self.delay = delay
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.kind == b.kind && a.isDown == b.isDown && a.delay == b.delay
    }
    public func hash(into h: inout Hasher) { h.combine(kind); h.combine(isDown); h.combine(delay) }

    var bytes: [UInt8] {
        let dir: UInt8 = isDown ? 0x80 : 0x40
        let (cls, code): (UInt8, UInt8) = switch kind {
        case .modifier(let m): (0, m.rawValue)
        case .key(let u): (1, u)
        case .mouse(let b): (4, b.rawValue)
        }
        let d = max(Macro.minimumDelay, delay)
        return [dir | cls, code, 0, UInt8(d >> 8), UInt8(d & 0xff)]
    }

    init?(bytes b: ArraySlice<UInt8>) {
        let a = Array(b)
        guard a.count == 5 else { return nil }
        let status = a[0]
        isDown = status & 0x80 != 0
        guard isDown || status & 0x40 != 0 else { return nil }
        switch status & 0x07 {
        case 0: guard let m = MacroModifier(rawValue: a[1]) else { return nil }; kind = .modifier(m)
        case 1: kind = .key(a[1])
        case 4: guard let m = MouseButton(rawValue: a[1]) else { return nil }; kind = .mouse(m)
        default: return nil
        }
        delay = UInt16(a[3]) << 8 | UInt16(a[4])
    }

    public var summary: String {
        let arrow = isDown ? "↓" : "↑"
        switch kind {
        case .key(let u): return "\(arrow) \(HIDKeys.name(for: u))"
        case .modifier(let m): return "\(arrow) \(m.name)"
        case .mouse(let b): return "\(arrow) \(b.name.replacingOccurrences(of: " Click", with: "")) mouse"
        }
    }
}

/// Modifier codes used inside macros (vendor codes, not HID modifier bits).
public enum MacroModifier: UInt8, CaseIterable, Sendable {
    case leftControl = 0x01, leftShift = 0x02, leftOption = 0x04, command = 0x08
    case rightControl = 0x10, rightShift = 0x20, rightOption = 0x40
    public var name: String {
        switch self {
        case .leftControl: "Control"
        case .leftShift: "Shift"
        case .leftOption: "Option"
        case .command: "Command"
        case .rightControl: "Right Control"
        case .rightShift: "Right Shift"
        case .rightOption: "Right Option"
        }
    }

    /// HID modifier usages E0...E7 → macro code.
    public init?(hidUsage: UInt8) {
        switch hidUsage {
        case 0xE0: self = .leftControl
        case 0xE1: self = .leftShift
        case 0xE2: self = .leftOption
        case 0xE3, 0xE7: self = .command
        case 0xE4: self = .rightControl
        case 0xE5: self = .rightShift
        case 0xE6: self = .rightOption
        default: return nil
        }
    }
}

public struct Macro: Hashable, Sendable {
    public static let slotCount = 16
    public static let maxEvents = (EEPROM.macroSlotSize - 0x20 - 4) / 5   // 69
    public static let minimumDelay: UInt16 = 3
    public static let maxNameUnits = 15

    public var name: String
    public var events: [MacroEvent]

    public init(name: String, events: [MacroEvent]) {
        self.name = name
        self.events = events
    }

    public static func address(slot: Int) -> UInt16 {
        EEPROM.macros + UInt16(slot * EEPROM.macroSlotSize)
    }

    /// Serialized slot image (not padded to the slot size).
    public func image() throws -> [UInt8] {
        guard events.count <= Macro.maxEvents else { throw VenusError.macroTooLong(events.count) }
        var nameBytes: [UInt8] = []
        for unit in name.utf16.prefix(Macro.maxNameUnits) {
            nameBytes += [UInt8(unit & 0xff), UInt8(unit >> 8)]
        }
        let header = [UInt8(nameBytes.count)] + nameBytes + [UInt8](repeating: 0, count: 30 - nameBytes.count) + [UInt8(events.count)]
        let eventBytes = events.flatMap(\.bytes)
        let check = Areson.checksumBase &- UInt8(events.count) &- eventBytes.reduce(0, &+)
        return header + eventBytes + [check, 0, 0, 0]
    }

    public func packets(slot: Int) throws -> [[UInt8]] {
        Areson.memoryWrites(address: Macro.address(slot: slot), data: try image())
    }

    /// Decodes a slot image; returns nil for an empty (erased) slot.
    public init?(image d: [UInt8]) {
        guard d.count >= 0x20 else { return nil }
        let count = Int(d[0x1F])
        let nameLen = Int(d[0])
        guard count > 0, count <= Macro.maxEvents, nameLen <= 30, nameLen % 2 == 0,
              d.count >= 0x20 + count * 5 else { return nil }
        var units: [UInt16] = []
        for i in stride(from: 0, to: nameLen, by: 2) { units.append(UInt16(d[1 + i]) | UInt16(d[2 + i]) << 8) }
        name = String(decoding: units, as: UTF16.self)
        var evs: [MacroEvent] = []
        for i in 0..<count {
            let s = 0x20 + i * 5
            guard let e = MacroEvent(bytes: d[s..<s + 5]) else { return nil }
            evs.append(e)
        }
        events = evs
    }

    /// Builds events that type `text` on a US keyboard layout.
    public static func typing(_ text: String, hold: UInt16 = 30, gap: UInt16 = 60) throws -> [MacroEvent] {
        var out: [MacroEvent] = []
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            guard let (usage, shifted) = usKeystroke(for: ch) else { throw VenusError.unsupportedCharacter(ch) }
            let after = i == chars.count - 1 ? minimumDelay : gap
            if shifted {
                out.append(.init(kind: .modifier(.rightShift), isDown: true, delay: minimumDelay))
                out.append(.init(kind: .key(usage), isDown: true, delay: hold))
                out.append(.init(kind: .modifier(.rightShift), isDown: false, delay: minimumDelay))
            } else {
                out.append(.init(kind: .key(usage), isDown: true, delay: hold))
            }
            out.append(.init(kind: .key(usage), isDown: false, delay: after))
        }
        guard out.count <= maxEvents else { throw VenusError.macroTooLong(out.count) }
        return out
    }

    static func usKeystroke(for ch: Character) -> (UInt8, Bool)? {
        if let a = ch.asciiValue {
            switch a {
            case 97...122: return (0x04 + a - 97, false)
            case 65...90: return (0x04 + a - 65, true)
            case 49...57: return (0x1E + a - 49, false)
            case 48: return (0x27, false)
            default: break
            }
        }
        let table: [Character: (UInt8, Bool)] = [
            "!": (0x1E, true), "@": (0x1F, true), "#": (0x20, true), "$": (0x21, true), "%": (0x22, true),
            "^": (0x23, true), "&": (0x24, true), "*": (0x25, true), "(": (0x26, true), ")": (0x27, true),
            " ": (0x2C, false), "\n": (0x28, false), "\t": (0x2B, false),
            "-": (0x2D, false), "_": (0x2D, true), "=": (0x2E, false), "+": (0x2E, true),
            "[": (0x2F, false), "{": (0x2F, true), "]": (0x30, false), "}": (0x30, true),
            "\\": (0x31, false), "|": (0x31, true), ";": (0x33, false), ":": (0x33, true),
            "'": (0x34, false), "\"": (0x34, true), "`": (0x35, false), "~": (0x35, true),
            ",": (0x36, false), "<": (0x36, true), ".": (0x37, false), ">": (0x37, true),
            "/": (0x38, false), "?": (0x38, true),
        ]
        return table[ch]
    }
}

public enum VenusError: LocalizedError, Equatable {
    case noDevice
    case openFailed(Int32)
    case notPermitted
    case sendFailed(Int32)
    case timeout(command: UInt8)
    case handshakeRejected
    case badResponse(String)
    case macroTooLong(Int)
    case unsupportedCharacter(Character)

    public var errorDescription: String? {
        switch self {
        case .noDevice: "No Venus Pro found. Plug in the receiver or the USB cable."
        case .openFailed(let r): String(format: "Couldn't open the mouse's configuration interface (IOKit 0x%08X).", UInt32(bitPattern: r))
        case .notPermitted: "macOS blocked access to the mouse. Allow this app under System Settings → Privacy & Security → Input Monitoring, then reconnect."
        case .sendFailed(let r): String(format: "The mouse rejected a request (IOKit 0x%08X).", UInt32(bitPattern: r))
        case .timeout(let c): String(format: "The mouse didn't answer command 0x%02X. If it's wireless, move it to wake it up and try again.", c)
        case .handshakeRejected: "The mouse rejected the startup handshake."
        case .badResponse(let s): "Unexpected response from the mouse: \(s)"
        case .macroTooLong(let n): "That macro has \(n) events; a slot holds at most \(Macro.maxEvents)."
        case .unsupportedCharacter(let c): "Can't type “\(c)” with a US keyboard layout."
        }
    }
}
