import Foundation

// MARK: - Buttons

/// One of the 16 programmable controls. `index` is the firmware's internal
/// order, which is not the physical order.
public struct ButtonSlot: Identifiable, Hashable, Sendable {
    public let index: Int
    public let name: String
    public var id: Int { index }
    public var actionAddress: UInt16 { EEPROM.buttonActions + UInt16(index * 4) }
    public var definitionAddress: UInt16 { EEPROM.definitions + UInt16(index * EEPROM.definitionSize) }

    /// All controls in the order they appear on the mouse: 12 side buttons,
    /// then the top buttons.
    public static let all: [ButtonSlot] = [
        .init(index: 0, name: "Side 1"), .init(index: 1, name: "Side 2"),
        .init(index: 2, name: "Side 3"), .init(index: 3, name: "Side 4"),
        .init(index: 4, name: "Side 5"), .init(index: 5, name: "Side 6"),
        .init(index: 8, name: "Side 7"), .init(index: 9, name: "Side 8"),
        .init(index: 12, name: "Side 9"), .init(index: 13, name: "Side 10"),
        .init(index: 14, name: "Side 11"), .init(index: 15, name: "Side 12"),
        .init(index: 7, name: "Left Button"), .init(index: 6, name: "Right Button"),
        .init(index: 10, name: "Middle Button"), .init(index: 11, name: "Fire Button"),
    ]
}

public enum MouseButton: UInt8, CaseIterable, Sendable, Codable {
    case left = 0x01, right = 0x02, middle = 0x04, back = 0x08, forward = 0x10
    public var name: String {
        switch self {
        case .left: "Left Click"
        case .right: "Right Click"
        case .middle: "Middle Click"
        case .back: "Back"
        case .forward: "Forward"
        }
    }
}

public enum DPIFunction: UInt8, CaseIterable, Sendable, Codable {
    case cycle = 1, up = 2, down = 3
    public var name: String {
        switch self {
        case .cycle: "DPI Cycle"
        case .up: "DPI Up"
        case .down: "DPI Down"
        }
    }
}

/// Modifier bits used by button key bindings (standard HID modifier bits).
public struct KeyModifiers: OptionSet, Hashable, Sendable, Codable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let control = KeyModifiers(rawValue: 0x01)
    public static let shift = KeyModifiers(rawValue: 0x02)
    public static let option = KeyModifiers(rawValue: 0x04)  // Alt
    public static let command = KeyModifiers(rawValue: 0x08) // GUI / Win
    public static let ordered: [KeyModifiers] = [.control, .shift, .option, .command]

    /// Mac-style symbols in Apple's canonical order (⌃⌥⇧⌘).
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

public enum ButtonAction: Hashable, Sendable {
    case disabled
    case mouse(MouseButton)
    case dpi(DPIFunction)
    /// Repeated left click: `delay` ms between clicks, `count` clicks.
    case fire(delay: UInt8, count: UInt8)
    case key(usage: UInt8, modifiers: KeyModifiers)
    case media(usage: UInt16)
    /// Run hardware macro `slot` (0...15). `repeatMode` is 1...253 for a
    /// count, 0xFE while held, 0xFF to toggle.
    case macro(slot: Int, repeatMode: UInt8)
    case pollingRateCycle
    case lightingToggle
    /// A record this app does not understand; kept so it is never rewritten.
    case unknown(type: UInt8, d1: UInt8, d2: UInt8)

    public static let doubleClick = ButtonAction.fire(delay: 50, count: 2)
    public static let tripleClick = ButtonAction.fire(delay: 50, count: 3)

    public var summary: String {
        switch self {
        case .disabled: return "Disabled"
        case .mouse(let b): return b.name
        case .dpi(let f): return f.name
        case .fire(50, 2): return "Double Click"
        case .fire(50, 3): return "Triple Click"
        case .fire(let d, let c): return "Fire (\(c)× every \(d) ms)"
        case .key(let usage, let mods): return mods.symbols + HIDKeys.name(for: usage)
        case .media(let usage): return MediaKey.name(for: usage)
        case .macro(let slot, let mode): return "Macro \(slot + 1) (\(MacroRepeat.describe(mode)))"
        case .pollingRateCycle: return "Cycle Polling Rate"
        case .lightingToggle: return "Toggle Lighting"
        case .unknown(let t, let a, let b): return String(format: "Unknown (%02X %02X %02X)", t, a, b)
        }
    }

    /// Writes needed to store this action on `slot`. Key/media actions first
    /// write the slot's event definition, then point the action record at it.
    public func packets(for slot: ButtonSlot) -> [[UInt8]] {
        func action(_ type: UInt8, _ d1: UInt8 = 0, _ d2: UInt8 = 0) -> [UInt8] {
            Areson.memoryWrite(address: slot.actionAddress, data: Areson.record([type, d1, d2]))
        }
        switch self {
        case .disabled: return [action(0x00)]
        case .mouse(let b): return [action(0x01, b.rawValue)]
        case .dpi(let f): return [action(0x02, f.rawValue)]
        case .fire(let d, let c): return [action(0x04, d, c)]
        case .key(let usage, let mods):
            var events: [[UInt8]] = []
            let bits = KeyModifiers.ordered.filter { mods.contains($0) }
            for m in bits { events.append([0x80, m.rawValue, 0]) }
            events.append([0x81, usage, 0])
            for m in bits { events.append([0x40, m.rawValue, 0]) }
            events.append([0x41, usage, 0])
            return definitionWrites(slot, events) + [action(0x05)]
        case .media(let usage):
            let lo = UInt8(usage & 0xff), hi = UInt8(usage >> 8)
            return definitionWrites(slot, [[0x82, lo, hi], [0x42, lo, hi]]) + [action(0x05)]
        case .macro(let s, let mode): return [action(0x06, UInt8(s), mode)]
        case .pollingRateCycle: return [action(0x07)]
        case .lightingToggle: return [action(0x08)]
        case .unknown: return []
        }
    }

    private func definitionWrites(_ slot: ButtonSlot, _ events: [[UInt8]]) -> [[UInt8]] {
        let body = Areson.record([UInt8(events.count)] + events.flatMap { $0 })
        return Areson.memoryWrites(address: slot.definitionAddress, data: body)
    }

    /// Decodes an action record plus the slot's 0x20-byte definition block.
    public static func decode(record: ArraySlice<UInt8>, definition: ArraySlice<UInt8>) -> ButtonAction {
        let r = Array(record)
        let (type, d1, d2) = (r[0], r[1], r[2])
        switch type {
        case 0x00: return .disabled
        case 0x01: return MouseButton(rawValue: d1).map { .mouse($0) } ?? .unknown(type: type, d1: d1, d2: d2)
        case 0x02: return DPIFunction(rawValue: d1).map { .dpi($0) } ?? .unknown(type: type, d1: d1, d2: d2)
        case 0x04: return .fire(delay: d1, count: d2)
        case 0x05: return decodeDefinition(Array(definition)) ?? .unknown(type: type, d1: d1, d2: d2)
        case 0x06 where d1 < 16: return .macro(slot: Int(d1), repeatMode: d2)
        case 0x07: return .pollingRateCycle
        case 0x08: return .lightingToggle
        default: return .unknown(type: type, d1: d1, d2: d2)
        }
    }

    private static func decodeDefinition(_ block: [UInt8]) -> ButtonAction? {
        guard let count = block.first, count > 0, 1 + Int(count) * 3 + 1 <= block.count else { return nil }
        var mods = KeyModifiers()
        var key: UInt8?
        var consumer: UInt16?
        for i in 0..<Int(count) {
            let s = 1 + i * 3
            let (status, lo, hi) = (block[s], block[s + 1], block[s + 2])
            switch status {
            case 0x80: mods.insert(KeyModifiers(rawValue: lo))
            case 0x81 where key == nil: key = lo
            case 0x82 where consumer == nil: consumer = UInt16(lo) | UInt16(hi) << 8
            default: break
            }
        }
        if let consumer { return .media(usage: consumer) }
        if let key { return .key(usage: key, modifiers: mods) }
        return nil
    }
}

// MARK: - Polling

public enum PollingRate: Int, CaseIterable, Sendable, Identifiable {
    case hz125 = 125, hz250 = 250, hz500 = 500, hz1000 = 1000
    public var id: Int { rawValue }
    var code: UInt8 {
        switch self {
        case .hz125: 0x08
        case .hz250: 0x04
        case .hz500: 0x02
        case .hz1000: 0x01
        }
    }
    init?(code: UInt8) { self.init(rawValue: [0x08: 125, 0x04: 250, 0x02: 500, 0x01: 1000][code] ?? 0) }

    public var packets: [[UInt8]] {
        [Areson.memoryWrite(address: EEPROM.polling, data: Areson.record([code]))]
    }
}

// MARK: - DPI

public enum Sensor: Sendable {
    case pmw3325, pmw3335, pmw3330

    /// The sensor is the top nibble of the USB bcdDevice.
    public init(bcdDevice: Int) {
        switch (bcdDevice >> 12) & 0xF {
        case 0: self = .pmw3325
        case 2: self = .pmw3330
        default: self = .pmw3335
        }
    }

    public var name: String {
        switch self {
        case .pmw3325: "PMW3325"
        case .pmw3335: "PMW3335"
        case .pmw3330: "PMW3330"
        }
    }

    /// `dpi → (raw, flag)` exactly as the vendor utility writes it.
    public var table: [(dpi: Int, raw: UInt8, flag: UInt8)] {
        switch self {
        case .pmw3335:
            return DPITables.raw3335.enumerated().map { (100 * ($0.offset + 1), $0.element, 0) }
        case .pmw3325:
            var t = DPITables.raw3325.enumerated().map { (200 + 100 * $0.offset, $0.element, UInt8(0)) }
            for dpi in stride(from: 6000, through: 10000, by: 1000) {
                let half = t.first { $0.0 == dpi / 2 }!
                t.append((dpi, half.1, 1))
            }
            return t
        case .pmw3330:
            return stride(from: 50, through: 7200, by: 50).map { ($0, UInt8($0 / 50 - 1), 0) }
                + stride(from: 7300, through: 12000, by: 100).map { ($0, UInt8($0 / 100 - 1), 1) }
        }
    }

    public var steps: [Int] { table.map(\.dpi) }

    public func nearest(_ dpi: Int) -> (dpi: Int, raw: UInt8, flag: UInt8) {
        table.min { (abs($0.dpi - dpi), $0.dpi) < (abs($1.dpi - dpi), $1.dpi) }!
    }

    public func dpi(raw: UInt8, flag: UInt8) -> Int {
        let candidates = table.filter { $0.flag == flag & 1 }
        let pool = candidates.isEmpty ? table : candidates
        return pool.min { (abs(Int($0.raw) - Int(raw)), $0.dpi) < (abs(Int($1.raw) - Int(raw)), $1.dpi) }!.dpi
    }
}

public struct DPISettings: Hashable, Sendable {
    public static let maxStages = 5
    /// Always `maxStages` long; only the first `enabledCount` are active.
    public var stages: [Int]
    public var enabledCount: Int

    public init(stages: [Int], enabledCount: Int) {
        self.stages = stages
        self.enabledCount = enabledCount
    }

    public func packets(sensor: Sensor) -> [[UInt8]] {
        var out = [Areson.memoryWrite(address: EEPROM.dpiStageCount, data: Areson.record([UInt8(enabledCount)]))]
        for (i, dpi) in stages.prefix(enabledCount).enumerated() {
            let e = sensor.nearest(dpi)
            out.append(Areson.memoryWrite(address: EEPROM.dpiStages + UInt16(i * 4),
                                          data: Areson.record([e.raw, e.raw, e.flag])))
        }
        return out
    }
}

// MARK: - Lighting

public enum LightingMode: UInt8, CaseIterable, Sendable, Identifiable {
    case off = 0, steady = 1, breathing = 2, neon = 3
    public var id: UInt8 { rawValue }
    public var name: String {
        switch self {
        case .off: "Off"
        case .steady: "Steady"
        case .breathing: "Breathing"
        case .neon: "Neon"
        }
    }
    public var hasColor: Bool { self == .steady || self == .breathing }
    public var isAnimated: Bool { self == .breathing || self == .neon }
}

public struct LightingSettings: Hashable, Sendable {
    public var red: UInt8, green: UInt8, blue: UInt8
    public var mode: LightingMode
    /// 1...255 as stored. The vendor UI uses percent × 3.
    public var brightness: UInt8
    /// 1 (fast) ... 5 (slow).
    public var speed: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, mode: LightingMode, brightness: UInt8, speed: UInt8) {
        (self.red, self.green, self.blue, self.mode, self.brightness, self.speed) = (red, green, blue, mode, brightness, speed)
    }

    public var packets: [[UInt8]] {
        if mode == .off {
            return [Areson.memoryWrite(address: EEPROM.lightingOff, data: Areson.record([0]))]
        }
        let b = max(1, brightness)
        let data = Areson.record([red, green, blue]) + Areson.record([mode.rawValue]) + Areson.record([b])
        var out = [Areson.memoryWrite(address: EEPROM.lighting, data: data)]
        if mode.isAnimated {
            let s = min(5, max(1, speed))
            out.append(Areson.memoryWrite(address: EEPROM.lightingSpeed, data: Areson.record([s])))
        }
        return out
    }
}

// MARK: - Whole device configuration

public struct DeviceConfig: Hashable, Sendable {
    public var polling: PollingRate?
    public var dpi: DPISettings
    public var lighting: LightingSettings
    /// Indexed by `ButtonSlot.index`.
    public var buttons: [ButtonAction]

    /// Decodes the 0xA0-byte block at 0x0000 and the 0x200-byte definition
    /// area at 0x0100.
    public init(config c: [UInt8], definitions d: [UInt8], sensor: Sensor) {
        precondition(c.count >= EEPROM.configBlockLength && d.count >= EEPROM.definitionsLength)
        polling = PollingRate(code: c[0x00])
        let count = Int(c[0x02])
        let stages = (0..<DPISettings.maxStages).map { i -> Int in
            let o = 0x0C + i * 4
            return sensor.dpi(raw: c[o], flag: c[o + 2])
        }
        dpi = DPISettings(stages: stages, enabledCount: (1...DPISettings.maxStages).contains(count) ? count : DPISettings.maxStages)
        lighting = LightingSettings(
            red: c[0x54], green: c[0x55], blue: c[0x56],
            mode: LightingMode(rawValue: c[0x58]) ?? .off,
            brightness: max(1, c[0x5A]),
            speed: min(5, max(1, c[0x5C])))
        buttons = (0..<16).map { i in
            let r = 0x60 + i * 4
            let def = i * EEPROM.definitionSize
            return ButtonAction.decode(record: c[r..<r + 4], definition: d[def..<def + EEPROM.definitionSize])
        }
    }
}

public struct BatteryStatus: Hashable, Sendable {
    /// 0...10 steps of 10 %.
    public let level: Int
    public var percent: Int { level * 10 }
    /// True when the mouse is on its USB cable.
    public let wired: Bool
}

// MARK: - Constant tables

enum DPITables {
    /// PMW3335: 100...16000 DPI in 100-DPI steps (vendor table, flag 0).
    static let raw3335: [UInt8] = [
        0x00, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x10, 0x11, 0x12,
        0x13, 0x14, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1D, 0x1E, 0x1F, 0x20, 0x21, 0x23, 0x25, 0x26,
        0x27, 0x28, 0x29, 0x2A, 0x2C, 0x2D, 0x2E, 0x2F, 0x30, 0x32, 0x33, 0x34, 0x35, 0x36, 0x38, 0x39,
        0x3A, 0x3B, 0x3C, 0x3E, 0x3F, 0x40, 0x41, 0x42, 0x44, 0x45, 0x46, 0x47, 0x48, 0x4A, 0x4B, 0x4C,
        0x4D, 0x4E, 0x50, 0x51, 0x52, 0x53, 0x54, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x5C, 0x5D, 0x5E, 0x5F,
        0x60, 0x62, 0x63, 0x64, 0x65, 0x66, 0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6E, 0x6F, 0x70, 0x71, 0x72,
        0x74, 0x75, 0x76, 0x77, 0x78, 0x7A, 0x7B, 0x7C, 0x7D, 0x7E, 0x80, 0x81, 0x82, 0x83, 0x84, 0x86,
        0x87, 0x88, 0x89, 0x8A, 0x8C, 0x8D, 0x8E, 0x8F, 0x90, 0x92, 0x93, 0x94, 0x95, 0x96, 0x98, 0x99,
        0x9A, 0x9B, 0x9C, 0x9E, 0x9F, 0xA0, 0xA1, 0xA2, 0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xAA, 0xAB, 0xAC,
        0xAD, 0xAE, 0xB0, 0xB1, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xBB, 0xBC, 0xBD,
    ]
    /// PMW3325: 200...5000 DPI in 100-DPI steps.
    static let raw3325: [UInt8] = [
        0x04, 0x06, 0x08, 0x0B, 0x0D, 0x0F, 0x12, 0x14, 0x16, 0x19, 0x1B, 0x1D, 0x20, 0x22, 0x24, 0x27,
        0x29, 0x2B, 0x2E, 0x30, 0x32, 0x34, 0x37, 0x39, 0x3B, 0x3E, 0x40, 0x42, 0x45, 0x47, 0x49, 0x4C,
        0x4E, 0x50, 0x53, 0x55, 0x57, 0x5A, 0x5C, 0x5E, 0x61, 0x63, 0x65, 0x68, 0x6A, 0x6C, 0x6F, 0x71,
        0x73,
    ]
}
