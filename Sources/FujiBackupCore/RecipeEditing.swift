import Foundation

/// One setting of a recipe that can be edited, with the codes the camera stores for it.
public enum RecipeField: String, CaseIterable, Identifiable, Sendable {
    case film = "Film Simulation", grain = "Grain Effect", colorChrome = "Color Chrome Effect"
    case whiteBalance = "White Balance", kelvin = "Color Temperature", dynamicRange = "Dynamic Range"
    case highlight = "Highlight", shadow = "Shadow", color = "Color", sharpness = "Sharpness", noiseReduction = "Noise Reduction"

    public var id: String { rawValue }

    public struct Option: Hashable, Sendable {
        public let code: UInt8
        public let label: String
    }

    var offset: Int {
        switch self {
        case .film: CustomSettings.Off.film
        case .grain: CustomSettings.Off.grain
        case .colorChrome: CustomSettings.Off.colorChrome
        case .whiteBalance: CustomSettings.Off.wb
        case .kelvin: CustomSettings.Off.kelvin
        case .dynamicRange: CustomSettings.Off.dynamicRange
        case .highlight: CustomSettings.Off.highlight
        case .shadow: CustomSettings.Off.shadow
        case .color: CustomSettings.Off.color
        case .sharpness: CustomSettings.Off.sharpness
        case .noiseReduction: CustomSettings.Off.noiseReduction
        }
    }

    /// The values the camera's own menu offers.
    public var options: [Option] {
        func named(_ table: [Int: String]) -> [Option] {
            table.sorted { $0.key < $1.key }.map { Option(code: UInt8($0.key), label: $0.value) }
        }
        func range(_ values: ClosedRange<Int>, _ code: (Int) -> Int) -> [Option] {
            values.reversed().map { Option(code: UInt8(code($0)), label: signed($0)) }
        }
        switch self {
        case .film: return named(CustomSettings.films)
        case .grain: return named(CustomSettings.grains).reversed()
        case .colorChrome: return named(CustomSettings.chromes)
        case .whiteBalance:
            return named(CustomSettings.wbModes) + [Option(code: UInt8(CustomSettings.kelvinWB), label: "Color Temperature")]
        case .kelvin: return CustomSettings.kelvins.enumerated().map { Option(code: UInt8($0.offset), label: "\($0.element)K") }
        case .dynamicRange: return named(CustomSettings.dynamicRanges)
        case .highlight, .shadow: return range(-2...4) { 4 - $0 }
        case .sharpness: return range(-4...4) { 4 - $0 }
        case .noiseReduction: return range(-4...4) { $0 + 4 }
        case .color:
            return CustomSettings.colors.sorted { $0.value > $1.value }.map { Option(code: UInt8($0.key), label: signed($0.value)) }
        }
    }
}

/// One custom setting's 256 bytes. Editing changes only the bytes of the edited fields.
public struct RecipeRecord: Equatable, Sendable, Identifiable {
    public static let maxNameLength = 25
    public let slot: Int
    public internal(set) var bytes: [UInt8]
    public var id: Int { slot }

    public subscript(field: RecipeField) -> UInt8 {
        get { bytes[field.offset] }
        set { bytes[field.offset] = newValue }
    }

    /// Setting it keeps only characters the camera can store (plain ASCII), up to 25.
    public var name: String {
        get { String(decoding: nameField.prefix { $0 != 0 }, as: UTF8.self) }
        set {
            let text = newValue.utf8.filter { (0x20...0x7E).contains($0) }.prefix(Self.maxNameLength)
            let at = CustomSettings.Off.name, length = CustomSettings.Off.nameLength
            bytes.replaceSubrange(at..<at + length, with: Array(text) + [UInt8](repeating: 0, count: length - text.count))
        }
    }

    private var nameField: ArraySlice<UInt8> {
        bytes[CustomSettings.Off.name..<CustomSettings.Off.name + CustomSettings.Off.nameLength]
    }

    /// Choices for a menu: the camera's values, plus the present one if the app doesn't know it.
    public func options(for field: RecipeField) -> [RecipeField.Option] {
        let known = field.options, now = self[field]
        return known.contains { $0.code == now } ? known : known + [.init(code: now, label: "Code \(now)")]
    }

    public var setting: CustomSetting { CustomSettings.decode(bytes, at: 0, slot: slot) }

    /// Whether the name and every editable field are the same.
    public func sameRecipe(as other: RecipeRecord) -> Bool {
        name == other.name && RecipeField.allCases.allSatisfy { self[$0] == other[$0] }
    }
}

public enum RecipeEditError: Error, Equatable, LocalizedError {
    case unsupported, unexpectedChecksum, otherCamera

    public var errorDescription: String? {
        switch self {
        case .unsupported: "Recipes can’t be edited in this backup."
        case .unexpectedChecksum: "This backup’s checksum isn’t what the app expects."
        case .otherCamera: "This backup is from a different camera."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .unsupported: "Editing works with X-T3 backups made by this app on firmware 5.11."
        case .unexpectedChecksum: "Nothing was changed, because the camera might not accept the edited file."
        case .otherCamera: "Back up the connected camera, and edit that backup."
        }
    }
}

extension SettingsBackup {
    static let payloadStart = 0xA8
    static let checksumRange = 0xB0..<0xB4

    /// C1–C7 for editing, or nil when the app can't safely write this backup.
    public func editableRecipes(firmware: String?) -> [RecipeRecord]? {
        guard firmware == "5.11", checksumIsExpected else { return nil }
        return recipeRecords
    }

    /// C1–C7, or nil when the app doesn't know this model's layout.
    public var recipeRecords: [RecipeRecord]? {
        guard let layout = CustomSettings.Layout.all[model], data.count == layout.size else { return nil }
        let d = [UInt8](data)
        return (0..<7).map { i in
            let at = layout.firstSlot + i * 0x100
            return RecipeRecord(slot: i + 1, bytes: Array(d[at..<at + 0x100]))
        }
    }

    /// A copy with these recipes put in and the checksum moved by the same amount. Every other byte stays the same.
    public func replacing(_ recipes: [RecipeRecord]) throws(RecipeEditError) -> SettingsBackup {
        guard let layout = CustomSettings.Layout.all[model], data.count == layout.size else { throw .unsupported }
        guard checksumIsExpected else { throw .unexpectedChecksum }
        var d = [UInt8](data)
        let before = Self.byteSum(d)
        for r in recipes {
            guard (1...7).contains(r.slot), r.bytes.count == 0x100 else { throw .unsupported }
            let at = layout.firstSlot + (r.slot - 1) * 0x100
            d.replaceSubrange(at..<at + 0x100, with: r.bytes)
        }
        let sum = storedChecksum + Self.byteSum(d) - before
        guard (0...0xFFFF).contains(sum) else { throw .unexpectedChecksum }
        d[Self.checksumRange.lowerBound] = UInt8(sum & 0xFF)
        d[Self.checksumRange.lowerBound + 1] = UInt8(sum >> 8)
        guard let edited = try? SettingsBackup(Data(d)) else { throw .unsupported }
        return edited
    }

    /// Puts edited recipes into the camera's own, just-read backup, so nothing else on the camera changes.
    public func applying(_ recipes: [RecipeRecord], editedFrom source: SettingsBackup) throws(RecipeEditError) -> SettingsBackup {
        // The header holds the model and serial number.
        guard data.prefix(Self.payloadStart).elementsEqual(source.data.prefix(Self.payloadStart)) else { throw .otherCamera }
        return try replacing(recipes)
    }

    /// The checksum is the sum of the payload's bytes, less a small region not yet identified: it adds up to 343 in the
    /// X-T3 5.11 backup this was worked out from. Every custom setting adds 600 or more, so none can be in that region.
    var checksumIsExpected: Bool {
        guard data.count > Self.checksumRange.upperBound else { return false }
        return (0..<600).contains(Self.byteSum([UInt8](data)) - storedChecksum)
    }

    var storedChecksum: Int {
        Self.checksumRange.reversed().reduce(0) { $0 << 8 | Int(data[data.startIndex + $1]) }
    }

    private static func byteSum(_ d: [UInt8]) -> Int {
        d.indices.reduce(0) { $1 < payloadStart || checksumRange.contains($1) ? $0 : $0 + Int(d[$1]) }
    }
}
