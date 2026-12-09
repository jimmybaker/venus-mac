import AppKit
import IOKit.hid
import Observation
import VenusKit

/// App state: which mouse is connected, what it currently holds, and the
/// operations that read from or write to it. Device I/O runs on a private
/// serial queue; everything observable lives on the main actor.
@MainActor @Observable
final class MouseStore {
    enum Access { case unknown, granted, denied }

    private(set) var device: DeviceDescriptor?
    private(set) var config: DeviceConfig?
    private(set) var battery: BatteryStatus?
    private(set) var macros: [Int: Macro] = [:]
    private(set) var macrosLoaded = false
    private(set) var access: Access = .unknown
    private(set) var busyMessage: String?
    private(set) var progress: Double?
    var errorMessage: String?
    private(set) var log: [String] = []

    private let ioQueue = DispatchQueue(label: "VenusMac.io")
    private var pollTimer: Timer?
    private var lastBatteryCheck = Date.distantPast

    var isBusy: Bool { busyMessage != nil }
    var sensor: Sensor { device?.sensor ?? .pmw3335 }

    func start() {
        refreshAccess()
        scanForDevice()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    // MARK: Permission

    func refreshAccess() {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: access = .granted
        case kIOHIDAccessTypeDenied: access = .denied
        default: access = .unknown
        }
    }

    func requestAccess() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        refreshAccess()
        if access != .granted { openPrivacySettings() }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    // MARK: Connection

    private func tick() {
        let previousAccess = access
        refreshAccess()
        scanForDevice()
        if previousAccess != .granted, access == .granted, device != nil { reload() }
        if device != nil, config != nil, !isBusy, Date().timeIntervalSince(lastBatteryCheck) > 60 {
            refreshBattery()
        }
    }

    private func scanForDevice() {
        let found = VenusDiscovery.devices().first
        guard found != device else { return }
        device = found
        config = nil
        battery = nil
        macros = [:]
        macrosLoaded = false
        if found != nil, access == .granted { reload() }
    }

    func reload() {
        Task {
            await run("Reading settings…") { device in
                let config = try device.readConfig()
                let battery = try? device.status()
                return (config, battery)
            } then: { (config, battery) in
                self.config = config
                self.battery = battery
                self.lastBatteryCheck = Date()
            }
        }
    }

    func refreshBattery() {
        lastBatteryCheck = Date()
        Task {
            await run(nil) { try $0.status() } then: { self.battery = $0 }
        }
    }

    // MARK: Writes

    func apply(_ action: ButtonAction, to slot: ButtonSlot) async -> Bool {
        await write("Saving \(slot.name)…", action.packets(for: slot)) { $0.buttons[slot.index] = action }
    }

    func apply(dpi: DPISettings) async -> Bool {
        await write("Saving DPI…", dpi.packets(sensor: sensor)) { $0.dpi = dpi }
    }

    func apply(polling: PollingRate) async -> Bool {
        await write("Saving polling rate…", polling.packets) { $0.polling = polling }
    }

    func apply(lighting: LightingSettings) async -> Bool {
        await write("Saving lighting…", lighting.packets) { $0.lighting = lighting }
    }

    func save(_ macro: Macro, slot: Int) async -> Bool {
        let packets: [[UInt8]]
        do { packets = try macro.packets(slot: slot) } catch {
            errorMessage = error.localizedDescription
            return false
        }
        return await run("Saving macro \(slot + 1)…") { device in
            try device.write(packets) { p in Task { @MainActor in self.progress = p } }
        } then: { _ in
            self.macros[slot] = macro
        }
    }

    func loadMacros() {
        guard !macrosLoaded else { return }
        Task {
            await run("Reading macros…") { device in
                var found: [Int: Macro] = [:]
                for slot in 0..<Macro.slotCount {
                    if let m = try device.readMacro(slot: slot) { found[slot] = m }
                }
                return found
            } then: { found in
                self.macros = found
                self.macrosLoaded = true
            }
        }
    }

    func factoryReset() {
        Task {
            await run("Restoring factory settings…") { device in
                try device.factoryReset()
                Thread.sleep(forTimeInterval: 1)
                try device.startSession()
                return try device.readConfig()
            } then: { config in
                self.config = config
                self.macros = [:]
                self.macrosLoaded = false
            }
        }
    }

    private func write(_ label: String, _ packets: [[UInt8]], update: @escaping (inout DeviceConfig) -> Void) async -> Bool {
        await run(label) { device in
            try device.write(packets) { p in Task { @MainActor in self.progress = p } }
        } then: { _ in
            if var c = self.config { update(&c); self.config = c }
        }
    }

    /// Opens a fresh session, runs `work` off the main thread, then hands the
    /// result to `then` on the main actor. A nil label runs silently.
    @discardableResult
    private func run<T>(_ label: String?, _ work: @escaping (VenusDevice) throws -> T,
                        then: @escaping (T) -> Void) async -> Bool {
        guard let descriptor = device else {
            errorMessage = VenusError.noDevice.localizedDescription
            return false
        }
        if label != nil {
            guard !isBusy else { return false }
            busyMessage = label
            progress = nil
        }
        defer {
            if label != nil { busyMessage = nil; progress = nil }
        }
        let result: Result<T, Error> = await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: Result {
                    let session = try VenusDevice(descriptor)
                    defer { session.close() }
                    try session.startSession()
                    return try work(session)
                })
            }
        }
        switch result {
        case .success(let value):
            then(value)
            return true
        case .failure(let error):
            if let e = error as? VenusError, e == .notPermitted { access = .denied }
            if label != nil { errorMessage = error.localizedDescription }
            append("\(label ?? "Background check") failed: \(error.localizedDescription)")
            return false
        }
    }

    private func append(_ line: String) {
        log.append("\(Date().formatted(date: .omitted, time: .standard))  \(line)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}
