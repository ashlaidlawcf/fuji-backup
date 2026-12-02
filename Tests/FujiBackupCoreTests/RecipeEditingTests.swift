import Foundation
import Testing
@testable import FujiBackupCore

@Suite struct RecipeEditingTests {
    /// The shape of a real X-T3 backup: a checksum 343 below the payload's byte sum.
    static func backup() throws -> SettingsBackup {
        try CustomSettingsTests.backup { d, slot in
            d[0x200] = 0xFF; d[0x201] = 0x58                 // stands in for the part left out of the sum
            for n in 1...7 { d[slot(n) + 0x90] = 200 }       // a byte the app doesn't know
            let sum = d[0xA8...].reduce(0) { $0 + Int($1) } - 343
            d[0xB0] = UInt8(sum & 0xFF); d[0xB1] = UInt8(sum >> 8)
        }
    }

    @Test func noEditIsIdentical() throws {
        let b = try Self.backup()
        #expect(try b.replacing(try #require(b.editableRecipes(firmware: "5.11"))) == b)
    }

    @Test func changesOnlyTheEditAndChecksum() throws {
        let b = try Self.backup()
        var r = try #require(b.recipeRecords)[6]
        r.name = "Gold 200"; r[.film] = 13; r[.highlight] = 5
        let e = try b.replacing([r])
        let at = 0x7B7C + 6 * 0x100
        let allowed = Set([0xB0, 0xB1, at + 0x2E, at + 0x3A] + (0..<8).map { at + 0x71 + $0 })
        #expect((0..<b.data.count).allSatisfy { b.data[$0] == e.data[$0] || allowed.contains($0) })
        let delta = "Gold 200".utf8.reduce(0) { $0 + Int($1) } + 13 + 1
        #expect(e.storedChecksum == b.storedChecksum + delta)
        let c = try #require(CustomSettings.read(e))[6]
        #expect(c.name == "Gold 200")
        #expect(c.filmSimulation == "Classic Chrome")
        #expect(c.highlight == "−1")
        // Undoing the edit gives the original file back.
        #expect(try e.replacing(try #require(b.recipeRecords)) == b)
    }

    @Test func everyOptionReadsBackAsItsLabel() throws {
        var r = try #require(try Self.backup().recipeRecords)[0]
        for field in RecipeField.allCases where field != .whiteBalance && field != .kelvin {
            for o in field.options {
                r[field] = o.code
                #expect(r.setting.rows.first { $0.0 == field.rawValue }?.1 == o.label)
            }
        }
        r[.whiteBalance] = UInt8(CustomSettings.kelvinWB)
        for o in RecipeField.kelvin.options { r[.kelvin] = o.code; #expect(r.setting.whiteBalance == o.label) }
    }

    @Test func names() throws {
        var r = try #require(try Self.backup().recipeRecords)[0]
        r.name = String(repeating: "x", count: 40)
        #expect(r.name.count == 25)
        #expect(r.bytes[0x71 + 25] == 0)
        r.name = "Été 1"
        #expect(r.name == "t 1")
        r.name = ""
        #expect(r.bytes[0x71..<0x71 + 26].allSatisfy { $0 == 0 })
        #expect(r.bytes[0x90] == 200)
    }

    @Test func unknownCodeIsKept() throws {
        var r = try #require(try Self.backup().recipeRecords)[0]
        r[.film] = 20
        #expect(r.options(for: .film).last == .init(code: 20, label: "Code 20"))
    }

    @Test func refusals() throws {
        let b = try Self.backup()
        #expect(b.editableRecipes(firmware: "5.10") == nil)
        #expect(b.editableRecipes(firmware: nil) == nil)
        var bad = b.data; bad[0xB1] &+= 8
        let wrong = try SettingsBackup(bad)
        #expect(wrong.editableRecipes(firmware: "5.11") == nil)
        #expect(throws: RecipeEditError.unexpectedChecksum) { try wrong.replacing([]) }
        var other = b.data; other[0x34] = 9
        #expect(throws: RecipeEditError.otherCamera) { try SettingsBackup(other).applying([], editedFrom: b) }
    }

    @Test func editedNameKeepsFirmware() {
        let name = BackupName.make(model: "X-T3", firmware: "5.11", date: .now, edited: true)
        #expect(BackupName.firmware(in: name) == "5.11")
        #expect(BackupName.isEdited(name))
        #expect(!BackupName.isEdited(BackupName.make(model: "X-T3", firmware: "5.11", date: .now)))
    }
}
