import Foundation
import FujiBackupCore

@MainActor @Observable
final class AppModel {
    enum Activity: Equatable { case backingUp, restoring }

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    struct PendingRestore: Identifiable {
        let id = UUID()
        let url: URL
        let backup: SettingsBackup
        let firmware: String?
    }

    let link: CameraLink
    let library: BackupLibrary
    private(set) var activity: Activity?
    var notice: Notice?
    var pendingRestore: PendingRestore?
    var selection: BackupLibrary.Item.ID?
    var viewing: BackupLibrary.Item?
    /// The recipes panel has changes that aren't saved or uploaded.
    var hasUnsavedRecipes = false
    /// A backup waiting for the person to confirm deleting it.
    var pendingDelete: BackupLibrary.Item?

    var canBackUp: Bool { activity == nil && link.info != nil }

    init(library: BackupLibrary = BackupLibrary(), link: CameraLink = CameraLink()) {
        self.library = library
        self.link = link
        library.reload()
    }

    /// Step 1 of deleting: ask first.
    func askToDelete(_ item: BackupLibrary.Item) { pendingDelete = item }

    /// Step 2, after the person confirms: move the backup to the Trash, so it can be put back from there.
    func delete(_ item: BackupLibrary.Item) {
        if selection == item.id { selection = nil }
        if viewing == item { viewing = nil }
        library.trash(item)
    }

    func backUp() async {
        activity = .backingUp
        defer { activity = nil }
        do {
            let (info, backup) = try await link.readBackup()
            selection = try library.save(backup, firmware: info.firmware).id
        } catch {
            show("Couldn’t Back Up", error)
        }
    }

    /// Step 1: read and check the file, then ask.
    func askToRestore(_ url: URL) {
        do {
            let backup = try SettingsBackup(try Data(contentsOf: url))
            pendingRestore = PendingRestore(url: url, backup: backup, firmware: BackupName.firmware(in: url.lastPathComponent))
        } catch {
            show("Couldn’t Open Backup", error)
        }
    }

    /// Step 2, after the person confirms: back up what's on the camera now, check, then write.
    func restore(_ pending: PendingRestore) async {
        activity = .restoring
        defer { activity = nil }
        do {
            let (info, current) = try await link.readBackup()
            try pending.backup.checkRestore(onto: current, backupFirmware: pending.firmware, cameraFirmware: info.firmware)
            if current.data != pending.backup.data {
                try library.save(current, firmware: info.firmware)
            }
            try await link.writeBackup(pending.backup)
            selection = pending.url
            notice = Notice(title: "Settings Restored",
                            message: "The \(info.model)’s settings now match the backup. A copy of the settings it had before was saved to your backups.")
            await link.refresh()
        } catch {
            show("Couldn’t Restore", error)
        }
    }

    /// Saves edited recipes as a new backup. Returns whether it worked.
    func saveCopy(of backup: SettingsBackup, with recipes: [RecipeRecord], firmware: String) -> Bool {
        do {
            selection = try library.save(try backup.replacing(recipes), firmware: firmware, edited: true).id
            return true
        } catch {
            show("Couldn’t Save", error)
            return false
        }
    }

    /// Puts edited recipes on the camera: backs it up, changes only those recipes in that fresh backup, writes it,
    /// then reads the camera again to check. Returns whether the camera accepted the upload.
    func upload(_ recipes: [RecipeRecord], editedFrom source: SettingsBackup, firmware: String?) async -> Bool {
        guard canBackUp else { return false }
        activity = .restoring
        defer { activity = nil }
        do {
            let (info, current) = try await link.readBackup()
            try source.checkRestore(onto: current, backupFirmware: firmware, cameraFirmware: info.firmware)
            guard source.editableRecipes(firmware: info.firmware) != nil else { throw RecipeEditError.unsupported }
            let edited = try current.applying(recipes, editedFrom: source)
            try library.save(current, firmware: info.firmware)
            try await link.writeBackup(edited)
        } catch {
            show("Couldn’t Upload", error)
            return false
        }
        await checkUpload(recipes)
        return true
    }

    private func checkUpload(_ recipes: [RecipeRecord]) async {
        let undo = "A backup of the settings it had before is in your list."
        try? await Task.sleep(for: .seconds(2))
        guard let (_, after) = try? await link.readBackup(), let now = after.recipeRecords else {
            notice = Notice(title: "Uploaded, but Not Checked",
                            message: "The camera accepted the upload, but the app couldn’t read it back. Turn the camera off and on, then check the recipes on it. \(undo)")
            return
        }
        let wrong = recipes.filter { r in !now.contains { $0.slot == r.slot && $0.sameRecipe(as: r) } }
        if wrong.isEmpty {
            notice = Notice(title: "Recipes Uploaded",
                            message: "The app read the recipes back from the camera, and they match. \(undo)")
        } else {
            let slots = wrong.map { "C\($0.slot)" }.formatted(.list(type: .and))
            notice = Notice(title: "Recipes Don’t Match",
                            message: "The camera accepted the upload, but \(slots) came back different. Turn the camera off and on, and check there. \(undo) You can restore it to undo the upload.")
        }
    }

    private func show(_ title: String, _ error: Error) {
        let e = error as? LocalizedError
        let text = [e?.errorDescription ?? error.localizedDescription, e?.recoverySuggestion].compactMap { $0 }.joined(separator: "\n\n")
        notice = Notice(title: title, message: text)
    }
}
