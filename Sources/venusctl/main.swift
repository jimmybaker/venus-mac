import Foundation
import VenusKit

let usage = """
usage: venusctl <command> [args] [--verbose]

Read-only:
  list                       list connected Venus Pro configuration interfaces
  status                     battery level and connection
  read                       print buttons, DPI, polling rate and lighting
  macro <1-16>               print one hardware macro

Writes (stored on the mouse immediately):
  polling <125|250|500|1000>
  dpi <stage1> [stage2 ... stage5]
  light off | light <steady|breathing|neon> [RRGGBB] [brightness 1-255] [speed 1-5]
"""

var args = Array(CommandLine.arguments.dropFirst())
let verbose = args.contains("--verbose")
args.removeAll { $0 == "--verbose" }
guard let command = args.first else { print(usage); exit(2) }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func withDevice<T>(_ body: (VenusDevice) throws -> T) -> T {
    do {
        let device = try VenusDevice.openFirst()
        defer { device.close() }
        if verbose { device.log = { print($0) } }
        try device.startSession()
        return try body(device)
    } catch {
        fail("error: \(error.localizedDescription)")
    }
}

switch command {
case "list":
    let devices = VenusDiscovery.devices()
    if devices.isEmpty { fail("No Venus Pro found.") }
    for d in devices {
        print(String(format: "%@  25a7:%04x  %@  sensor %@  (bcdDevice %04x, registry %llx)",
                     d.productName, d.productID, d.connectionName, d.sensor.name, d.bcdDevice, d.registryID))
    }

case "status":
    let s = withDevice { try $0.status() }
    print("Battery: \(s.percent)%  Connection: \(s.wired ? "USB cable" : "wireless")")

case "read":
    let (config, sensor) = withDevice { (try $0.readConfig(), $0.descriptor.sensor) }
    print("Polling rate: \(config.polling.map { "\($0.rawValue) Hz" } ?? "unknown")")
    let stages = config.dpi.stages.prefix(config.dpi.enabledCount).map(String.init).joined(separator: ", ")
    print("DPI stages (\(sensor.name)): \(stages)")
    let l = config.lighting
    print(String(format: "Lighting: %@  #%02X%02X%02X  brightness %d  speed %d", l.mode.name, l.red, l.green, l.blue, l.brightness, l.speed))
    print("Buttons:")
    for slot in ButtonSlot.all {
        print("  \(slot.name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(config.buttons[slot.index].summary)")
    }

case "macro":
    guard args.count == 2, let n = Int(args[1]), (1...16).contains(n) else { fail(usage) }
    if let m = withDevice({ try $0.readMacro(slot: n - 1) }) {
        print("Macro \(n): \(m.name) (\(m.events.count) events)")
        for e in m.events { print("  \(e.summary.padding(toLength: 24, withPad: " ", startingAt: 0)) then \(e.delay) ms") }
    } else {
        print("Macro \(n) is empty.")
    }

case "polling":
    guard args.count == 2, let hz = Int(args[1]), let rate = PollingRate(rawValue: hz) else { fail(usage) }
    withDevice { try $0.write(rate.packets) }
    print("Polling rate set to \(hz) Hz.")

case "dpi":
    let values = args.dropFirst().compactMap(Int.init)
    guard (1...DPISettings.maxStages).contains(values.count), values.count == args.count - 1 else { fail(usage) }
    withDevice { device in
        var config = try device.readConfig()
        for (i, v) in values.enumerated() { config.dpi.stages[i] = device.descriptor.sensor.nearest(v).dpi }
        config.dpi.enabledCount = values.count
        try device.write(config.dpi.packets(sensor: device.descriptor.sensor))
        print("DPI stages set to \(config.dpi.stages.prefix(values.count).map(String.init).joined(separator: ", ")).")
    }

case "light":
    guard args.count >= 2 else { fail(usage) }
    let modes: [String: LightingMode] = ["off": .off, "steady": .steady, "breathing": .breathing, "neon": .neon]
    guard let mode = modes[args[1].lowercased()] else { fail(usage) }
    withDevice { device in
        var l = try device.readConfig().lighting
        l.mode = mode
        if args.count > 2 {
            guard let rgb = UInt32(args[2].trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { fail(usage) }
            (l.red, l.green, l.blue) = (UInt8(rgb >> 16 & 0xff), UInt8(rgb >> 8 & 0xff), UInt8(rgb & 0xff))
        }
        if args.count > 3, let b = UInt8(args[3]) { l.brightness = max(1, b) }
        if args.count > 4, let s = UInt8(args[4]) { l.speed = min(5, max(1, s)) }
        try device.write(l.packets)
        print("Lighting set to \(mode.name).")
    }

default:
    print(usage)
    exit(2)
}
