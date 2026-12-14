import Foundation

public enum Quantity {
    private static let binary: [String: Double] = ["Ki": 1024, "Mi": 1_048_576, "Gi": 1_073_741_824, "Ti": 1_099_511_627_776, "Pi": 1_125_899_906_842_624, "Ei": 1_152_921_504_606_846_976]
    private static let decimal: [String: Double] = ["n": 1e-9, "u": 1e-6, "m": 1e-3, "k": 1e3, "K": 1e3, "M": 1e6, "G": 1e9, "T": 1e12, "P": 1e15, "E": 1e18]

    public static func parse(_ text: String?) -> Double? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        for (suffix, factor) in binary where text.hasSuffix(suffix) {
            return Double(text.dropLast(suffix.count)).map { $0 * factor }
        }
        if let last = text.last, let factor = decimal[String(last)] {
            return Double(text.dropLast()).map { $0 * factor }
        }
        if let value = Double(text) { return value }
        return nil
    }

    public static func cores(_ value: JSONValue?) -> Double? {
        parse(value?.string)
    }

    public static func bytes(_ value: JSONValue?) -> Double? {
        parse(value?.string)
    }

    public static func formatCores(_ cores: Double) -> String {
        if cores < 1 { return "\(Int((cores * 1000).rounded()))m" }
        return String(format: cores < 10 ? "%.2f" : "%.1f", cores)
    }

    public static func formatBytes(_ bytes: Double) -> String {
        let units = ["B", "Ki", "Mi", "Gi", "Ti", "Pi"]
        var value = bytes
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return index == 0 ? "\(Int(value))B" : String(format: value < 10 ? "%.1f%@" : "%.0f%@", value, units[index])
    }
}
