import Testing
@testable import VenusKit

// Expected bytes come from USB captures of the Windows utility, as recorded in
// the reference project's PROTOCOL.md and venus_protocol.py.

private let side1 = ButtonSlot.all.first { $0.name == "Side 1" }!

@Test func reportChecksum() {
    let r = Areson.report(.ready)
    #expect(r.count == 17)
    #expect(r[0] == 0x08 && r[1] == 0x03)
    #expect(r.reduce(0, &+) == 0x55)
}

@Test func challengeResponseFormula() {
    // r0=a+b+5, r1=2b+c, r2=3c+d, r3=4d+a (mod 256)
    #expect(Areson.challengeResponse([10, 20, 30, 40]) == [35, 70, 130, 170])
    #expect(Areson.challengeResponse([100, 100, 100, 100]) == [205, 44, 144, 244])
}

@Test func shiftOneKeyBindingMatchesCapture() {
    let packets = ButtonAction.key(usage: 0x1E, modifiers: .shift).packets(for: side1)
    #expect(Array(packets[0][0..<16]) == [0x08, 0x07, 0x00, 0x01, 0x00, 0x0A, 0x04, 0x80, 0x02, 0x00, 0x81, 0x1E, 0x00, 0x40, 0x02, 0x00])
    // Definition (2 writes) then the type-05 action record at 0x0060.
    #expect(packets.count == 3)
    #expect(Array(packets[2][3..<10]) == [0x00, 0x60, 0x04, 0x05, 0x00, 0x00, 0x50])
}

@Test func ctrlAltOneKeyBindingMatchesCapture() {
    let packets = ButtonAction.key(usage: 0x1E, modifiers: [.control, .option]).packets(for: side1)
    #expect(Array(packets[0][0..<15]) == [0x08, 0x07, 0x00, 0x01, 0x00, 0x0A, 0x06, 0x80, 0x01, 0x00, 0x80, 0x04, 0x00, 0x81, 0x1E])
}

@Test func definitionChecksumIsValid() {
    let packets = ButtonAction.key(usage: 0x1E, modifiers: [.control, .shift, .option, .command]).packets(for: side1)
    let body = packets.dropLast().flatMap { Array($0[6..<6 + Int($0[5])]) }
    #expect(body.reduce(0, &+) == 0x55)
    #expect(body[0] == 10)
}

@Test func mouseActionRecords() {
    let left = ButtonAction.mouse(.left).packets(for: side1)[0]
    #expect(Array(left[6..<10]) == [0x01, 0x01, 0x00, 0x53])
    let triple = ButtonAction.tripleClick.packets(for: side1)[0]
    #expect(Array(triple[6..<9]) == [0x04, 0x32, 0x03])
}

@Test func pollingRecords() {
    #expect(Array(PollingRate.hz1000.packets[0][3..<8]) == [0x00, 0x00, 0x02, 0x01, 0x54])
    #expect(Array(PollingRate.hz125.packets[0][6..<8]) == [0x08, 0x4D])
}

@Test func pmw3335Table() {
    let s = Sensor.pmw3335
    #expect(s.steps.count == 160)
    for (dpi, raw) in [(1000, 0x0B), (2000, 0x17), (4000, 0x2F), (8000, 0x5F), (16000, 0xBD),
                       (1600, 0x12), (2400, 0x1B), (4900, 0x3A), (8900, 0x6A)] {
        #expect(s.nearest(dpi).raw == UInt8(raw))
        #expect(s.dpi(raw: UInt8(raw), flag: 0) == dpi)
    }
    #expect(s.nearest(1234).dpi == 1200)
}

@Test func otherSensorTables() {
    #expect(Sensor(bcdDevice: 0x0312) == .pmw3325)
    #expect(Sensor(bcdDevice: 0x1312) == .pmw3335)
    #expect(Sensor(bcdDevice: 0x2000) == .pmw3330)
    #expect(Sensor.pmw3325.nearest(8000).flag == 1)
    #expect(Sensor.pmw3325.nearest(8000).raw == Sensor.pmw3325.nearest(4000).raw)
    #expect(Sensor.pmw3330.nearest(12000) == (12000, 119, 1))
}

@Test func dpiRecordChecksum() {
    let p = DPISettings(stages: [1000, 2000, 4000, 8000, 16000], enabledCount: 3).packets(sensor: .pmw3335)
    #expect(p.count == 4)
    #expect(Array(p[0][3..<8]) == [0x00, 0x02, 0x02, 0x03, 0x52])
    #expect(Array(p[1][3..<10]) == [0x00, 0x0C, 0x04, 0x0B, 0x0B, 0x00, 0x3F])
}

@Test func lightingMatchesCapture() {
    let steady = LightingSettings(red: 0xFF, green: 0, blue: 0xFF, mode: .steady, brightness: 0x3C, speed: 3).packets
    #expect(steady.count == 1)
    #expect(Array(steady[0][2..<14]) == [0x00, 0x00, 0x54, 0x08, 0xFF, 0x00, 0xFF, 0x57, 0x01, 0x54, 0x3C, 0x19])
    let off = LightingSettings(red: 0, green: 0, blue: 0, mode: .off, brightness: 1, speed: 1).packets
    #expect(Array(off[0][2..<8]) == [0x00, 0x00, 0x58, 0x02, 0x00, 0x55])
    let neon = LightingSettings(red: 0xFF, green: 0, blue: 0xFF, mode: .neon, brightness: 0x3C, speed: 2).packets
    #expect(neon[0][10] == 0x03 && neon.count == 2)
    #expect(Array(neon[1][4..<8]) == [0x5C, 0x02, 0x02, 0x53])
}

@Test func macroRoundTrip() throws {
    let events = try Macro.typing("Hi!")
    #expect(events.count == 10)  // H and ! are shifted (4 events each), i is 2
    let macro = Macro(name: "Greeting", events: events)
    let image = try macro.image()
    #expect(image[0] == 16 && image[0x1F] == 10)
    let checksum = image[0x20 + 50]
    #expect((UInt8(10) &+ image[0x20..<0x20 + 50].reduce(0, &+) &+ checksum) == 0x55)
    let decoded = Macro(image: image)
    #expect(decoded == macro)
    #expect(Macro(image: [UInt8](repeating: 0xFF, count: 0x180)) == nil)
}

@Test func macroTooLong() {
    #expect(throws: VenusError.macroTooLong(140)) { try Macro.typing(String(repeating: "A", count: 35)) }
}

@Test func decodeConfig() {
    var c = [UInt8](repeating: 0xFF, count: EEPROM.configBlockLength)
    var d = [UInt8](repeating: 0xFF, count: EEPROM.definitionsLength)
    c[0] = 0x02; c[2] = 3
    for (i, raw) in [0x0B, 0x17, 0x2F, 0x5F, 0xBD].enumerated() { c[0x0C + i * 4] = UInt8(raw); c[0x0E + i * 4] = 0 }
    c[0x54] = 0x12; c[0x55] = 0x34; c[0x56] = 0x56; c[0x58] = 0x02; c[0x5A] = 0x3C; c[0x5C] = 4
    for i in 0..<16 { c[0x60 + i * 4] = 0x00 }
    c[0x60 + 7 * 4] = 0x01; c[0x61 + 7 * 4] = 0x01                     // left click
    c[0x60 + 11 * 4] = 0x04; c[0x61 + 11 * 4] = 40; c[0x62 + 11 * 4] = 3 // fire
    c[0x60] = 0x05                                                     // side 1 → definition
    let def = Areson.record([4, 0x80, 0x01, 0, 0x81, 0x06, 0, 0x40, 0x01, 0, 0x41, 0x06, 0])
    d.replaceSubrange(0..<def.count, with: def)
    c[0x60 + 4] = 0x05                                                 // side 2 → media
    let media = Areson.record([2, 0x82, 0xCD, 0, 0x42, 0xCD, 0])
    d.replaceSubrange(0x20..<0x20 + media.count, with: media)

    let config = DeviceConfig(config: c, definitions: d, sensor: .pmw3335)
    #expect(config.polling == .hz500)
    #expect(config.dpi.enabledCount == 3)
    #expect(config.dpi.stages == [1000, 2000, 4000, 8000, 16000])
    #expect(config.lighting.mode == .breathing && config.lighting.red == 0x12 && config.lighting.speed == 4)
    #expect(config.buttons[7] == .mouse(.left))
    #expect(config.buttons[11] == .fire(delay: 40, count: 3))
    #expect(config.buttons[0] == .key(usage: 0x06, modifiers: .control))
    #expect(config.buttons[0].summary == "⌃C")
    #expect(config.buttons[1] == .media(usage: 0xCD))
    #expect(config.buttons[2] == .disabled)
}

@Test func macKeyCodes() {
    #expect(HIDKeys.usage(forMacKeyCode: 0x00) == 0x04) // A
    #expect(HIDKeys.usage(forMacKeyCode: 0x1D) == 0x27) // 0
    #expect(HIDKeys.usage(forMacKeyCode: 0x7A) == 0x3A) // F1
}
