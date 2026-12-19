// Fields.swift
// Small reusable input controls for the inspector: a length box that understands feet/inches
// and metres, a plain number box, and a colour well bound to the model's RGBA colours.

import MapperCore
import SwiftUI

/// A text box for a length. Shows e.g. `12' 6"` and accepts anything LengthFormatter can parse.
/// The value is committed when you press Return or click elsewhere.
struct LengthField: View {
    let label: String
    let metres: Double
    let units: UnitSystem
    let onCommit: (Double) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(label) {
            TextField(label, text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 96)
                .focused($focused)
                .onSubmit { focused = false }
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        }
        .onAppear { text = LengthFormatter.string(metres, units: units) }
        .onChange(of: metres) { _, new in if !focused { text = LengthFormatter.string(new, units: units) } }
        .onChange(of: units) { _, new in text = LengthFormatter.string(metres, units: new) }
    }

    private func commit() {
        let displayed = LengthFormatter.string(metres, units: units)
        guard text != displayed else { return }
        let value = LengthFormatter.parse(text, units: units)
        text = displayed
        if let value, abs(value - metres) > 1e-6 { onCommit(value) }
    }
}

/// A text box for a plain number (degrees, pixels, …).
struct NumberField: View {
    let label: String
    let value: Double
    var suffix = ""
    let onCommit: (Double) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField(label, text: $text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 72)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
            }
        }
        .onAppear { text = format(value) }
        .onChange(of: value) { _, new in if !focused { text = format(new) } }
    }

    private func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
    private func commit() {
        if let v = Double(text.trimmingCharacters(in: .whitespaces)), abs(v - value) > 1e-9 { onCommit(v) }
        else { text = format(value) }
    }
}

/// A text box for names. Commits on Return or when focus leaves, so each rename is one Undo step.
struct NameField: View {
    let label: String
    let value: String
    var prompt = ""
    let onCommit: (String) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text, prompt: Text(prompt))
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onAppear { text = value }
            .onChange(of: value) { _, new in if !focused { text = new } }
    }

    private func commit() { if text != value { onCommit(text) } }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }
}

/// A colour picker row bound to an RGBA value, with a few quick-pick swatches.
struct ColorRow: View {
    let label: String
    let value: RGBA
    var swatches: [RGBA] = []
    var showSelection = true
    let onChange: (RGBA) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // A Binding is a two-way link: SwiftUI reads the colour through `get` and reports changes through `set`.
            ColorPicker(label, selection: Binding(get: { value.color }, set: { onChange(RGBA($0)) }), supportsOpacity: false)
            if !swatches.isEmpty {
                HStack(spacing: 5) {
                    ForEach(swatches, id: \.self) { swatch in
                        let active = showSelection && value == swatch
                        Button { onChange(swatch) } label: {
                            RoundedRectangle(cornerRadius: 4).fill(swatch.color)
                                .frame(maxWidth: 32).frame(height: 24)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.35)))
                                .overlay {
                                    if active {
                                        Image(systemName: "checkmark").font(.caption.bold())
                                            .foregroundStyle(swatch.r * 0.3 + swatch.g * 0.6 + swatch.b * 0.1 > 0.6 ? Color.black : Color.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: "Colour #%02X%02X%02X", Int(swatch.r * 255), Int(swatch.g * 255), Int(swatch.b * 255)))
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
        }
    }
}

enum Palette {
    static let walls: [RGBA] = [0xF4F1EA, 0xFFFFFF, 0xE4D8C8, 0xA8B8A0, 0xC9D6DE, 0x8FA3B5, 0xD8B4A0, 0x5E6B73].map { RGBA(hex: $0) }
    static let floors: [RGBA] = [0xC49A6C, 0x9C6B43, 0xE3CFA8, 0x5B4636, 0xD9DCDD, 0xCDBFAE, 0x9AA0A6, 0x6E7B85].map { RGBA(hex: $0) }
    static let labels: [RGBA] = [0x1F2937, 0x6B7280, 0xB91C1C, 0xC2410C, 0x15803D, 0x1D4ED8, 0x7E22CE, 0xFFFFFF].map { RGBA(hex: $0) }
    static let zones: [RGBA] = [0xFFC53D, 0xFF8A3D, 0xFF5C5C, 0x5CC8FF, 0x6BE08A, 0xC28BFF, 0xFFFFFF, 0xFF7AC6].map { RGBA(hex: $0) }
    static let furniture: [RGBA] = [0x8E9AA6, 0xB9A58C, 0xA9805A, 0x6B5846, 0xE6E2DA, 0x3F4650, 0x7C8FA8, 0x9FAE9A].map { RGBA(hex: $0) }
}
