// OffsetRegion holds the usual repeater offset for each band, for the operator's region.
// The editor uses it to fill in a suggested offset when a memory is set to plus or minus.
//
// It suggests only the size of the offset, never the direction. Direction depends on the
// band plan and on which way the repeater shifts, so the operator still chooses plus or
// minus. A suggestion is a default, not a rule: the radio does not check repeater pairs.
//
// The Custom region lets the operator change each band's usual offset, for splits the
// app does not know or that have changed. Custom values start from the North American
// values and are kept in the app's preferences, not in the radio.

import Foundation

enum OffsetRegion: Int, CaseIterable {
    case northAmerica = 0
    case europe = 1
    case none = 2
    case custom = 3

    /// The region the app uses. North America until the operator chooses another.
    static var current: OffsetRegion {
        get { OffsetRegion(rawValue: UserDefaults.standard.integer(forKey: "offsetRegion")) ?? .northAmerica }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "offsetRegion") }
    }

    var title: String {
        switch self {
        case .northAmerica: return "North America"
        case .europe: return "Europe (IARU Region 1)"
        case .none: return "No suggestion"
        case .custom: return "Custom"
        }
    }

    /// One band's usual offset in each region, in hertz. nil means no usual offset is set for that
    /// band in that region, so nothing is suggested.
    private struct Band {
        let name: String
        let hz: ClosedRange<UInt32>
        let northAmerica: UInt32?
        let europe: UInt32?
    }

    private static let bands: [Band] = [
        Band(name: "6 m", hz: 50_000_000...54_000_000, northAmerica: 1_000_000, europe: nil),
        Band(name: "2 m", hz: 144_000_000...148_000_000, northAmerica: 600_000, europe: 600_000),
        Band(name: "1.25 m", hz: 222_000_000...225_000_000, northAmerica: 1_600_000, europe: nil),
        Band(name: "70 cm", hz: 420_000_000...450_000_000, northAmerica: 5_000_000, europe: 7_600_000),
    ]

    /// The names of the bands the Custom region can change, in the order of `bands`.
    static var customBandNames: [String] { bands.map(\.name) }

    /// The usual offset the Custom region uses for band `index`, in hertz. The operator's
    /// own value if one is saved, otherwise the North American value.
    static func customOffsetHz(band index: Int) -> UInt32? {
        let key = "customOffset.\(index)"
        if UserDefaults.standard.object(forKey: key) != nil {
            let saved = UserDefaults.standard.integer(forKey: key)
            return saved > 0 ? UInt32(saved) : nil
        }
        return bands[index].northAmerica
    }

    /// Saves the Custom region's offset for band `index`. nil means no suggestion for that band.
    static func setCustomOffsetHz(_ hz: UInt32?, band index: Int) {
        // 0 is stored for "no suggestion", since a real offset is never zero.
        UserDefaults.standard.set(Int(hz ?? 0), forKey: "customOffset.\(index)")
    }

    /// The usual offset size for a repeater on `frequencyHz` in this region, or nil if none is set.
    func suggestedOffsetHz(for frequencyHz: UInt32) -> UInt32? {
        guard let index = OffsetRegion.bands.firstIndex(where: { $0.hz.contains(frequencyHz) }) else { return nil }
        switch self {
        case .northAmerica: return OffsetRegion.bands[index].northAmerica
        case .europe: return OffsetRegion.bands[index].europe
        case .none: return nil
        case .custom: return OffsetRegion.customOffsetHz(band: index)
        }
    }
}
