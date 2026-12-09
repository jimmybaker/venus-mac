import Foundation

/// Packet framing for the Areson/Compx configuration channel used by the
/// UtechSmart Venus Pro (`25a7:fa07` wireless receiver, `25a7:fa08` wired).
///
/// Every request is a 17-byte HID feature report `0x08`; every response is a
/// 17-byte interrupt input report `0x09`. All packets and all inner EEPROM
/// records satisfy `sum(bytes) & 0xff == 0x55`.
///
/// Protocol reference: PROTOCOL.md in
/// https://github.com/Es00bac/UtechSmart-Venus-Pro-Linux-MMO-Mouse-Utility (MIT).
public enum Areson {
    public static let requestReportID: UInt8 = 0x08
    public static let responseReportID: UInt8 = 0x09
    public static let reportLength = 17
    public static let maxDataLength = 10
    public static let checksumBase: UInt8 = 0x55

    public enum Command: UInt8 {
        case challenge = 0x01
        case notify = 0x02
        case ready = 0x03
        case status = 0x04
        case write = 0x07
        case read = 0x08
        case factoryReset = 0x09
    }

    /// The byte that makes `sum(bytes + [checksum]) & 0xff == 0x55`.
    public static func checksum<S: Sequence>(_ bytes: S) -> UInt8 where S.Element == UInt8 {
        checksumBase &- bytes.reduce(0, &+)
    }

    /// Appends the inner checksum to an EEPROM record.
    public static func record(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [checksum(bytes)]
    }

    public static func isValid(_ report: [UInt8]) -> Bool {
        report.count == reportLength && report.reduce(0, &+) == checksumBase
    }

    /// Builds one request. `payload` fills bytes 2...15.
    public static func report(_ command: Command, payload: [UInt8] = []) -> [UInt8] {
        precondition(payload.count <= 14, "payload must be at most 14 bytes")
        var r = [UInt8](repeating: 0, count: reportLength)
        r[0] = requestReportID
        r[1] = command.rawValue
        for (i, b) in payload.enumerated() { r[2 + i] = b }
        r[16] = checksum(r[0..<16])
        return r
    }

    public static func memoryWrite(address: UInt16, data: [UInt8]) -> [UInt8] {
        precondition((1...maxDataLength).contains(data.count), "write must be 1...10 bytes")
        let padded = data + [UInt8](repeating: 0, count: maxDataLength - data.count)
        return report(.write, payload: [0, UInt8(address >> 8), UInt8(address & 0xff), UInt8(data.count)] + padded)
    }

    /// Splits `data` into ≤10-byte writes starting at `address`.
    public static func memoryWrites(address: UInt16, data: [UInt8]) -> [[UInt8]] {
        stride(from: 0, to: data.count, by: maxDataLength).map { start in
            let end = min(start + maxDataLength, data.count)
            return memoryWrite(address: address + UInt16(start), data: Array(data[start..<end]))
        }
    }

    public static func memoryRead(address: UInt16, length: Int) -> [UInt8] {
        precondition((1...maxDataLength).contains(length), "read must be 1...10 bytes")
        return report(.read, payload: [0, UInt8(address >> 8), UInt8(address & 0xff), UInt8(length)])
    }

    public static func challenge(_ c: [UInt8]) -> [UInt8] {
        precondition(c.count == 4)
        return report(.challenge, payload: [0, 0, 0, 4] + c)
    }

    /// The transform the vendor utility expects the mouse to apply.
    public static func challengeResponse(_ c: [UInt8]) -> [UInt8] {
        let (a, b, d3, d) = (c[0], c[1], c[2], c[3])
        return [a &+ b &+ 5, 2 &* b &+ d3, 3 &* d3 &+ d, 4 &* d &+ a]
    }

    public static func notifyEnable() -> [UInt8] {
        report(.notify, payload: [0, 0, 0, 1, 1])
    }
}

// MARK: - EEPROM map

public enum EEPROM {
    public static let polling: UInt16 = 0x0000
    public static let dpiStageCount: UInt16 = 0x0002
    public static let dpiStages: UInt16 = 0x000C       // 8 × 4 bytes
    public static let lighting: UInt16 = 0x0054         // 8 bytes
    public static let lightingOff: UInt16 = 0x0058      // 2 bytes
    public static let lightingSpeed: UInt16 = 0x005C    // 2 bytes
    public static let buttonActions: UInt16 = 0x0060    // 16 × 4 bytes
    public static let definitions: UInt16 = 0x0100      // 16 × 0x20 bytes
    public static let definitionSize = 0x20
    public static let macros: UInt16 = 0x0300           // 16 × 0x180 bytes
    public static let macroSlotSize = 0x180

    /// Bytes read from 0x0000 for the main configuration block.
    public static let configBlockLength = 0xA0
    /// Bytes read from 0x0100 for the key/media definitions.
    public static let definitionsLength = 16 * definitionSize
}
