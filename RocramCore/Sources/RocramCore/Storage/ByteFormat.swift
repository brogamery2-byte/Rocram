import Foundation

public enum ByteFormat {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    /// Formats a byte count with binary units, for example "1.4 GB".
    public static func string(_ bytes: Int64) -> String {
        if bytes < 0 { return "—" }
        var value = Double(bytes)
        var index = 0
        while value >= 1024 && index < units.count - 1 {
            value /= 1024
            index += 1
        }
        if index == 0 {
            return "\(Int(value)) B"
        }
        if value >= 100 {
            return String(format: "%.0f %@", value, units[index])
        }
        return String(format: "%.1f %@", value, units[index])
    }

    public static func string(_ bytes: UInt64) -> String {
        string(Int64(min(bytes, UInt64(Int64.max))))
    }
}
