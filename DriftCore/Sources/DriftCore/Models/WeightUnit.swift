import Foundation

public enum WeightUnit: String, CaseIterable, Codable, Sendable {
    case kg
    case lbs

    public var displayName: String {
        switch self {
        case .kg: "kg"
        case .lbs: "lbs"
        }
    }

    public func convert(fromKg kg: Double) -> Double {
        switch self {
        case .kg: kg
        case .lbs: kg * 2.20462
        }
    }

    public func convertToKg(_ value: Double) -> Double {
        switch self {
        case .kg: value
        case .lbs: value / 2.20462
        }
    }

    /// Convert exercise weight from storage (lbs) to display unit
    public func convertFromLbs(_ lbs: Double) -> Double {
        switch self {
        case .lbs: lbs
        case .kg: lbs / 2.20462
        }
    }

    /// Convert exercise weight from user input to storage (lbs)
    public func convertToLbs(_ value: Double) -> Double {
        switch self {
        case .lbs: value
        case .kg: value * 2.20462
        }
    }

    /// The dashboard WEIGHT card's caption: a signed weekly rate in this unit,
    /// e.g. `-0.35 kg/wk`. nil when there is no usable trend (missing,
    /// non-finite, or effectively zero) — both platforms then show no caption
    /// rather than a "+0.00/wk" that reads as a measurement.
    ///
    /// Built by concatenation rather than `String(format: "%+.2f %@/wk", …)`:
    /// `%@` is an ObjC bridge specifier and Skip's Foundation is not a place to
    /// gamble on format-specifier parity (#1202).
    public func weeklyRateLine(fromKg rate: Double?) -> String? {
        guard let rate, rate.isFinite, abs(rate) > 0.001 else { return nil }
        return String(format: "%+.2f", convert(fromKg: rate)) + " \(displayName)/wk"
    }

    // MARK: - Weigh-in field

    /// Stored kg → weigh-in field text in this unit.
    public func weighInText(fromKg kg: Double) -> String {
        String(format: "%.1f", convert(fromKg: kg))
    }

    /// Field text after the user flips the weigh-in sheet's unit from this unit
    /// to `newUnit`. An untouched prefill is a known weight, so it converts
    /// (from the stored kg, not the rounded text). A typed number stays as
    /// typed: the user is correcting the unit, not asking for a conversion.
    public func weighInText(_ text: String, switchingTo newUnit: WeightUnit, prefillKg: Double?) -> String {
        guard let prefillKg, text == weighInText(fromKg: prefillKg) else { return text }
        return newUnit.weighInText(fromKg: prefillKg)
    }

    // MARK: - Set-weight field round-trip

    /// The two halves of a typed set-weight field. Storage is always lbs
    /// (`WorkoutSet.weightLbs`); the field carries the user's unit.
    ///
    /// They are inverses and MUST be used as a pair. The prefill once wrote
    /// the raw *stored lbs* number into a kg-labelled field while the reader
    /// converted that text as kg — so every kg user's log grew 2.20462x per
    /// save, silently, with no user input (#1084). Keeping both directions
    /// here means a later caller cannot convert one way and forget the other.

    /// Field text in this unit → stored lbs. Accepts comma decimals (#1022).
    /// nil for blank, non-numeric, or non-positive input.
    public func entryTextToLbs(_ text: String) -> Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        return convertToLbs(v)
    }

    /// Stored lbs → field text in this unit. Inverse of `entryTextToLbs`.
    public func entryText(fromLbs lbs: Double) -> String {
        WeightFormatter.plain(convertFromLbs(lbs))
    }
}
