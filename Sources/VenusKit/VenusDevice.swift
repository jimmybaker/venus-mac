import Foundation

/// A configuration session with one Venus Pro. All calls block, so run them
/// off the main thread. Not thread-safe: use one session from one queue.
public final class VenusDevice {
    public let descriptor: DeviceDescriptor
    private let connection: HIDConnection
    /// The firmware can ACK a write before it has applied it; the vendor
    /// utility leaves 25–35 ms between packets, so keep a safe margin.
    public var settleInterval: TimeInterval = 0.05
    public var log: ((String) -> Void)?

    public init(_ descriptor: DeviceDescriptor) throws {
        self.descriptor = descriptor
        connection = try HIDConnection(registryID: descriptor.registryID)
    }

    /// Opens the preferred connected mouse (USB cable over wireless receiver).
    public static func openFirst() throws -> VenusDevice {
        guard let d = VenusDiscovery.devices().first else { throw VenusError.noDevice }
        return try VenusDevice(d)
    }

    public func close() { connection.close() }

    // MARK: Request/response

    /// Sends one request and waits for its matching response.
    @discardableResult
    public func exchange(_ request: [UInt8], timeout: TimeInterval = 0.6) throws -> [UInt8] {
        precondition(Areson.isValid(request) && request[0] == Areson.requestReportID)
        connection.flush()
        log?("→ " + hex(request))
        try connection.sendFeature(request)
        let deadline = Date().addingTimeInterval(timeout)
        while let r = connection.read(until: deadline) {
            guard r.count >= Areson.reportLength else { continue }
            let response = Array(r.prefix(Areson.reportLength))
            guard response[0] == Areson.responseReportID, response[1] == request[1] else { continue }
            if request[1] == Areson.Command.write.rawValue || request[1] == Areson.Command.read.rawValue,
               response[3...4] != request[3...4] { continue }
            guard Areson.isValid(response) else { continue }
            log?("← " + hex(response))
            return response
        }
        throw VenusError.timeout(command: request[1])
    }

    /// The vendor utility's non-destructive startup sequence. Retries once,
    /// since a sleeping wireless mouse can miss the first request.
    public func startSession() throws {
        var lastError: Error = VenusError.handshakeRejected
        for attempt in 0..<3 {
            do {
                try handshake()
                return
            } catch {
                lastError = error
                if attempt < 2 { Thread.sleep(forTimeInterval: 0.3) }
            }
        }
        throw lastError
    }

    private func handshake() throws {
        let ready = try exchange(Areson.report(.ready))
        guard ready[5] >= 1, ready[6] == 1 else { throw VenusError.handshakeRejected }

        let challenge = (0..<4).map { _ in UInt8.random(in: 1...100) }
        let answer = try exchange(Areson.challenge(challenge))
        guard answer[5] == 4, Array(answer[6..<10]) == Areson.challengeResponse(challenge) else {
            throw VenusError.handshakeRejected
        }
        _ = try readMemory(address: 0x0004, length: 2)
        let notify = try exchange(Areson.notifyEnable())
        guard notify[5] == 1, notify[6] == 1 else { throw VenusError.handshakeRejected }
    }

    // MARK: Reads

    public func readMemory(address: UInt16, length: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(length)
        var offset = 0
        while offset < length {
            let n = min(Areson.maxDataLength, length - offset)
            let r = try exchange(Areson.memoryRead(address: address + UInt16(offset), length: n))
            guard Int(r[5]) == n else { throw VenusError.badResponse("read returned \(r[5]) bytes, expected \(n)") }
            out += r[6..<6 + n]
            offset += n
        }
        return out
    }

    public func readConfig() throws -> DeviceConfig {
        let config = try readMemory(address: 0x0000, length: EEPROM.configBlockLength)
        let definitions = try readMemory(address: EEPROM.definitions, length: EEPROM.definitionsLength)
        return DeviceConfig(config: config, definitions: definitions, sensor: descriptor.sensor)
    }

    public func readMacro(slot: Int) throws -> Macro? {
        // Read the header first so empty slots cost one round trip, not 39.
        let header = try readMemory(address: Macro.address(slot: slot), length: 0x20)
        let count = Int(header[0x1F])
        guard count > 0, count <= Macro.maxEvents else { return nil }
        let rest = try readMemory(address: Macro.address(slot: slot) + 0x20, length: count * 5 + 4)
        return Macro(image: header + rest)
    }

    public func status() throws -> BatteryStatus {
        let r = try exchange(Areson.report(.status))
        guard r[5] >= 2, r[6] <= 10 else { throw VenusError.badResponse(hex(r)) }
        return BatteryStatus(level: Int(r[6]), wired: r[7] != 0)
    }

    // MARK: Writes

    /// Puts the mouse in its ready state, then sends each EEPROM write and
    /// waits for its acknowledgement. Writes persist as they are acknowledged.
    public func write(_ packets: [[UInt8]], progress: ((Double) -> Void)? = nil) throws {
        guard !packets.isEmpty else { return }
        let ready = try exchange(Areson.report(.ready))
        guard ready[5] >= 1, ready[6] == 1 else { throw VenusError.handshakeRejected }
        Thread.sleep(forTimeInterval: settleInterval)
        for (i, packet) in packets.enumerated() {
            try exchange(packet)
            Thread.sleep(forTimeInterval: settleInterval)
            progress?(Double(i + 1) / Double(packets.count))
        }
    }

    /// Erases every setting and macro on the mouse.
    public func factoryReset() throws {
        try exchange(Areson.report(.factoryReset), timeout: 1.5)
    }
}

func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}
