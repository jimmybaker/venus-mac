import Foundation
import IOKit.hid
import VenusKit

/// `Venus Mac.app --selftest <file>`: a read-only hardware check. It never
/// writes to the mouse. Launch with `open -W -a "Venus Mac" --args --selftest
/// /path/out.txt` so macOS applies the app's own Input Monitoring permission.
enum SelfTest {
    static func run(output: String) -> Never {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s) }

        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        say("Input Monitoring: \(access == kIOHIDAccessTypeGranted ? "granted" : access == kIOHIDAccessTypeDenied ? "denied" : "not decided")")
        let devices = VenusDiscovery.devices()
        say("Devices: \(devices.map { String(format: "%@ 25a7:%04x bcd %04x", $0.productName, $0.productID, $0.bcdDevice) })")

        if let d = devices.first {
            do {
                let device = try VenusDevice(d)
                defer { device.close() }
                var traffic: [String] = []
                device.log = { traffic.append($0) }
                let start = Date()
                try device.startSession()
                say(String(format: "Handshake OK (%.0f ms)", Date().timeIntervalSince(start) * 1000))
                say("Handshake traffic:\n  " + traffic.joined(separator: "\n  "))
                device.log = nil
                let s = try device.status()
                say("Battery: \(s.percent)% wired=\(s.wired)")
                let t0 = Date()
                let c = try device.readConfig()
                say(String(format: "Config read in %.0f ms", Date().timeIntervalSince(t0) * 1000))
                say("Polling: \(c.polling.map { "\($0.rawValue) Hz" } ?? "unknown")")
                say("DPI: \(c.dpi.enabledCount) stages \(c.dpi.stages)")
                say("Lighting: \(c.lighting)")
                for slot in ButtonSlot.all { say("  \(slot.name): \(c.buttons[slot.index].summary)") }
                var names: [String] = []
                for i in 0..<Macro.slotCount {
                    if let m = try device.readMacro(slot: i) { names.append("\(i + 1)=\(m.name) (\(m.events.count) events)") }
                }
                say("Macros: \(names.isEmpty ? "none" : names.joined(separator: ", "))")
                say("RESULT: OK")
            } catch {
                say("RESULT: FAILED \(error) — \(error.localizedDescription)")
            }
        } else {
            say("RESULT: NO DEVICE")
        }
        try? lines.joined(separator: "\n").appending("\n").write(toFile: output, atomically: true, encoding: .utf8)
        exit(0)
    }
}
