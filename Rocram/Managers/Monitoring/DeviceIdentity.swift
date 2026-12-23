import RocramCore
import Foundation
import UIKit

/// Reads real device facts. Used in diagnostics and in exportable reports.
struct DeviceIdentity {
    static func modelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        var identifier = ""
        for child in mirror.children {
            guard let value = child.value as? Int8, value != 0 else { break }
            identifier.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
        }
        return identifier.isEmpty ? "unknown" : identifier
    }

    /// Marketing names for the identifiers this project was built for, plus
    /// common neighbours. Unknown identifiers are shown as they are.
    static func marketingName(for identifier: String) -> String {
        let names: [String: String] = [
            "iPhone14,2": "iPhone 13 Pro",
            "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,4": "iPhone 13 mini",
            "iPhone14,5": "iPhone 13",
            "iPhone15,2": "iPhone 14 Pro",
            "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max"
        ]
        return names[identifier] ?? identifier
    }

    static var deviceDescription: String {
        let identifier = modelIdentifier()
        let name = marketingName(for: identifier)
        return name == identifier ? identifier : "\(name) (\(identifier))"
    }

    static var osDescription: String {
        "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// Parses "26.1" or "18.4.1" into a comparable tuple.
    static var majorOSVersion: Int {
        let parts = ProcessInfo.processInfo.operatingSystemVersion
        return parts.majorVersion
    }

    static var context: [String: String] {
        [
            "App": "Rocram \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0")",
            "Device": deviceDescription,
            "OS": osDescription,
            "Simulator": isSimulator ? "yes" : "no",
            "PhysicalRAM": "\(ProcessInfo.processInfo.physicalMemory) bytes"
        ]
    }
}
