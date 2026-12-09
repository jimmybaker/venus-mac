import Foundation
import IOKit
import IOKit.hid

/// A Venus Pro configuration interface found on the USB bus.
public struct DeviceDescriptor: Hashable, Sendable, Identifiable {
    public let registryID: UInt64
    public let productID: Int
    public let productName: String
    public let bcdDevice: Int
    public var id: UInt64 { registryID }
    public var isWirelessReceiver: Bool { productID == 0xFA07 }
    public var sensor: Sensor { Sensor(bcdDevice: bcdDevice) }
    public var connectionName: String { isWirelessReceiver ? "Wireless receiver" : "USB cable" }
}

public enum VenusDiscovery {
    public static let vendorID = 0x25A7
    public static let productIDs = [0xFA08, 0xFA07]   // wired first: preferred when both are present
    static let configUsagePage = 0xFF02

    /// Finds the configuration interface (vendor usage page 0xFF02, interface 1)
    /// of every connected Venus Pro. The boot-mouse interface is never returned.
    public static func devices() -> [DeviceDescriptor] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = productIDs.map { [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: $0] as CFDictionary }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }

        var found: [DeviceDescriptor] = []
        for device in set {
            let pairs = property(device, kIOHIDDeviceUsagePairsKey) as? [[String: Int]] ?? []
            let pages = pairs.compactMap { $0[kIOHIDDeviceUsagePageKey] }
            let featureSize = property(device, kIOHIDMaxFeatureReportSizeKey) as? Int ?? 0
            guard pages.contains(configUsagePage) || (pages.isEmpty && featureSize >= Areson.reportLength) else { continue }

            let service = IOHIDDeviceGetService(device)
            var entryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS else { continue }
            found.append(DeviceDescriptor(
                registryID: entryID,
                productID: property(device, kIOHIDProductIDKey) as? Int ?? 0,
                productName: property(device, kIOHIDProductKey) as? String ?? "Venus Pro",
                bcdDevice: property(device, kIOHIDVersionNumberKey) as? Int ?? 0x1000))
        }
        return found.sorted { (productIDs.firstIndex(of: $0.productID) ?? 9) < (productIDs.firstIndex(of: $1.productID) ?? 9) }
    }

    static func property(_ device: IOHIDDevice, _ key: String) -> Any? {
        IOHIDDeviceGetProperty(device, key as CFString)
    }
}

/// Raw report I/O with one HID interface. Feature reports go out with
/// SET_REPORT; input reports arrive on a private dispatch queue and are
/// buffered until `read` collects them.
final class HIDConnection {
    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "VenusKit.HIDConnection")
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private let condition = NSCondition()
    private var pending: [[UInt8]] = []
    private let cancelled = DispatchSemaphore(value: 0)
    private var isOpen = false

    init(registryID: UInt64) throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != IO_OBJECT_NULL else { throw VenusError.noDevice }
        defer { IOObjectRelease(service) }
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { throw VenusError.noDevice }
        self.device = device

        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if result == kIOReturnNotPermitted { throw VenusError.notPermitted }
        guard result == kIOReturnSuccess else { throw VenusError.openFailed(result) }
        isOpen = true

        IOHIDDeviceSetDispatchQueue(device, queue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { context, _, _, _, reportID, report, length in
            guard let context else { return }
            let connection = Unmanaged<HIDConnection>.fromOpaque(context).takeUnretainedValue()
            var bytes = Array(UnsafeBufferPointer(start: report, count: length))
            // Make sure the report ID leads, whichever way IOKit delivered it.
            if reportID != 0, bytes.first != UInt8(truncatingIfNeeded: reportID) || bytes.count < Areson.reportLength {
                bytes.insert(UInt8(truncatingIfNeeded: reportID), at: 0)
            }
            connection.enqueue(bytes)
        }, context)
        IOHIDDeviceSetCancelHandler(device) { [cancelled] in cancelled.signal() }
        IOHIDDeviceActivate(device)
    }

    deinit {
        close()
        buffer.deallocate()
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        IOHIDDeviceCancel(device)
        _ = cancelled.wait(timeout: .now() + 1)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func enqueue(_ report: [UInt8]) {
        condition.lock()
        pending.append(report)
        condition.signal()
        condition.unlock()
    }

    func flush() {
        condition.lock()
        pending.removeAll()
        condition.unlock()
    }

    func sendFeature(_ report: [UInt8]) throws {
        let result = report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(report[0]), $0.baseAddress!, $0.count)
        }
        if result == kIOReturnNotPermitted { throw VenusError.notPermitted }
        guard result == kIOReturnSuccess else { throw VenusError.sendFailed(result) }
    }

    /// Next input report, or nil once `deadline` passes.
    func read(until deadline: Date) -> [UInt8]? {
        condition.lock()
        defer { condition.unlock() }
        while pending.isEmpty {
            if !condition.wait(until: deadline) { return nil }
        }
        return pending.removeFirst()
    }
}
