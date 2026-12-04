import Foundation
import IOKit
import DaimonCore

/// Lists connected USB devices that report a serial number (only those can be told apart).
enum USBDevices {
    static func connected() -> [USBKey] {
        guard let matching = IOServiceMatching("IOUSBHostDevice") else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var result: [USBKey] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            let serial = (prop("USB Serial Number") ?? prop("kUSBSerialNumberString")) as? String ?? ""
            guard let vendor = prop("idVendor") as? Int, let product = prop("idProduct") as? Int,
                  !serial.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let rawName = (prop("USB Product Name") ?? prop("kUSBProductString")) as? String ?? ""
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmed.isEmpty ? "USB device" : trimmed
            let key = USBKey(vendorID: vendor, productID: product, serial: serial, name: name)
            if !result.contains(where: { $0.matches(key) }) { result.append(key) }
        }
        return result
    }

    static func isConnected(_ key: USBKey) -> Bool {
        connected().contains { $0.matches(key) }
    }
}
