// Units.swift
// Turns lengths in metres into text people read ("12' 6\"" or "3.81 m") and turns
// typed text back into metres. The project always STORES metres; this is display only.

import Foundation

public enum LengthFormatter {
    public static let metresPerInch = 0.0254
    public static let metresPerFoot = 0.3048

    /// Formats a length for display, e.g. 3.81 → `12' 6"` (imperial, nearest half inch) or `3.81 m` (metric).
    public static func string(_ metres: Double, units: UnitSystem) -> String {
        switch units {
        case .metric:
            return String(format: "%.2f m", metres)
        case .imperial:
            let sign = metres < 0 ? "-" : ""
            // Work in half-inches so rounding can never produce "11.5 + 0.5 = 12 inches".
            guard let halfInches = Int(exactly: (abs(metres) / metresPerInch * 2).rounded()) else { return "—" }
            let feet = halfInches / 24
            let wholeInches = (halfInches % 24) / 2
            let hasHalf = halfInches % 2 == 1
            let inchText = hasHalf ? (wholeInches == 0 ? "½" : "\(wholeInches)½") : "\(wholeInches)"
            return "\(sign)\(feet)' \(inchText)\""
        }
    }

    /// Reads a typed length and returns metres, or nil if it can't be understood.
    /// Accepts: `12' 6"`, `12ft 6in`, `12.5'`, `150"`, `3.2m`, `320cm`, `12 6` (feet then inches),
    /// or a bare number (feet in imperial projects, metres in metric projects).
    public static func parse(_ text: String, units: UnitSystem) -> Double? {
        // Reject non-finite and extreme coordinates before they reach canvas calculations.
        guard let value = parseMetres(text, units: units), abs(value) <= 1_000_000 else { return nil }
        return value
    }

    private static func parseMetres(_ text: String, units: UnitSystem) -> Double? {
        var s = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: "½", with: ".5")
            .replacingOccurrences(of: "feet", with: "'").replacingOccurrences(of: "foot", with: "'")
            .replacingOccurrences(of: "ft", with: "'")
            .replacingOccurrences(of: "inches", with: "\"").replacingOccurrences(of: "inch", with: "\"")
            .replacingOccurrences(of: "in", with: "\"")
            .replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "’", with: "'")

        if s.hasSuffix("cm"), let v = Double(s.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v / 100 }
        if s.hasSuffix("mm"), let v = Double(s.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v / 1000 }
        if s.hasSuffix("m"), let v = Double(s.dropLast(1).trimmingCharacters(in: .whitespaces)) { return v }

        if s.contains("'") || s.contains("\"") {
            var feet = 0.0, inches = 0.0
            var rest = Substring(s)
            if let q = rest.firstIndex(of: "'") {
                guard let f = Double(rest[..<q].trimmingCharacters(in: .whitespaces)) else { return nil }
                feet = f
                rest = rest[rest.index(after: q)...]
            }
            let inchText = rest.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespaces)
            if !inchText.isEmpty {
                guard let i = Double(inchText) else { return nil }
                inches = i
            }
            return feet * metresPerFoot + inches * metresPerInch
        }

        let parts = s.split(separator: " ").compactMap { Double($0) }
        if parts.count == 2, units == .imperial { return parts[0] * metresPerFoot + parts[1] * metresPerInch }
        if parts.count == 1, s.split(separator: " ").count == 1 {
            return units == .imperial ? parts[0] * metresPerFoot : parts[0]
        }
        return nil
    }

    /// Formats an area, e.g. `182 sq ft` or `16.9 m²`.
    public static func area(_ squareMetres: Double, units: UnitSystem) -> String {
        units == .metric
            ? String(format: "%.1f m²", squareMetres)
            : String(format: "%.0f sq ft", squareMetres / (metresPerFoot * metresPerFoot))
    }
}
