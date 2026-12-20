//
//  ChargerConnection.swift
//  DynamicIsland
//
//  Tells a MagSafe charger from a USB-C one, so the charging HUD can show
//  the matching connector.
//

import Foundation
import IOKit

/// Which physical connector is feeding the Mac.
enum ChargerPort: Equatable {
    case magSafe
    case usbC
}

/// The charger currently powering the Mac, read from the port power-source
/// services in the IORegistry. macOS publishes one `IOPortFeaturePowerSource`
/// per connected input, named after its parent port ("MagSafe 3", "USB-C"),
/// and the one in use carries a `WinningPowerSourceOption`. These are private
/// keys, so every field is optional and a miss simply means "unknown".
struct ChargerConnection: Equatable {
    let port: ChargerPort
    /// Negotiated adapter capacity, not the battery's charge rate.
    let adapterWatts: Double?

    static func current() -> ChargerConnection? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOPortFeaturePowerSource"),
            &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var best: (connection: ChargerConnection, priority: Int)?

        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let properties = unmanaged?.takeRetainedValue() as? [String: Any],
                  let winning = properties["WinningPowerSourceOption"] as? [String: Any] else { continue }

            let portName = (properties["ParentPortTypeDescription"] as? String)
                ?? (properties["Description"] as? String)
                ?? ""
            let port: ChargerPort
            if portName.localizedCaseInsensitiveContains("MagSafe") {
                port = .magSafe
            } else if portName.localizedCaseInsensitiveContains("USB-C")
                        || portName.localizedCaseInsensitiveContains("Thunderbolt") {
                port = .usbC
            } else {
                continue
            }

            let milliwatts = (winning["Max Power (mW)"] as? NSNumber)?.doubleValue
            let watts = milliwatts.flatMap { $0 > 0 ? ($0 / 1000).rounded() : nil }
            let priority = (properties["Priority"] as? NSNumber)?.intValue ?? 0
            let candidate = ChargerConnection(port: port, adapterWatts: watts)

            if best == nil || priority > best!.priority {
                best = (candidate, priority)
            }
        }

        return best?.connection
    }
}
