import AppKit
import SwiftUI
import FujiBackupCore

/// C1–C7 of one backup, as cards that can be edited.
struct RecipesView: View {
    @Bindable var model: AppModel
    let item: BackupLibrary.Item
    let close: () -> Void
    private let backup: SettingsBackup?
    private let original: [RecipeRecord]
    private let editable: Bool
    @State private var recipes: [RecipeRecord]
    @State private var editing: Int?
    @State private var confirmingUpload = false
    @State private var confirmingDiscard = false

    init(model: AppModel, item: BackupLibrary.Item, close: @escaping () -> Void) {
        self.model = model
        self.item = item
        self.close = close
        let backup = (try? Data(contentsOf: item.url)).flatMap { try? SettingsBackup($0) }
        let records = backup?.recipeRecords ?? []
        self.backup = backup
        original = records
        editable = backup?.editableRecipes(firmware: item.firmware) != nil
        _recipes = State(initialValue: records)
        #if DEBUG
        _editing = State(initialValue: DebugSnapshot.env["FUJIBACKUP_CHECK"] == "edit" ? 1 : nil)
        #endif
    }

    private var changed: [RecipeRecord] {
        zip(recipes, original).filter { !$0.sameRecipe(as: $1) }.map(\.0)
    }

    private var busy: Bool { model.activity != nil }
    private var changedSlots: String { changed.map { "C\($0.slot)" }.formatted(.list(type: .and)) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recipes").font(.title2.weight(.semibold))
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done", action: finish)
                    .buttonStyle(.flat)
                    .keyboardShortcut(.defaultAction)
                // Escape closes too.
                Button("Close", action: finish).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            .disabled(busy)
            .padding(20)
            .alert("Discard Your Changes?", isPresented: $confirmingDiscard) {
                Button("Keep Editing", role: .cancel) {}
                Button("Discard", role: .destructive, action: close)
            } message: {
                Text("Your changes to \(changedSlots) haven’t been saved or uploaded.")
            }
            Divider()
            if recipes.isEmpty {
                ContentUnavailableView("Recipes Not Available", systemImage: "camera.filters",
                                       description: Text("This app can show recipes from X-T3 backups only, for now."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach($recipes) { $recipe in
                            RecipeCard(recipe: $recipe, editable: editable, editing: editing == recipe.slot,
                                       changed: changed.contains { $0.slot == recipe.slot },
                                       toggle: { editing = editing == recipe.slot ? nil : recipe.slot },
                                       revert: { recipe = original[recipe.slot - 1] })
                        }
                    }
                    .padding(20)
                }
                .disabled(busy)
            }
            if !changed.isEmpty { saveBar }
        }
        .onChange(of: changed.isEmpty) { _, none in model.hasUnsavedRecipes = !none }
        .onDisappear { model.hasUnsavedRecipes = false }
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Text("Changed: \(changedSlots)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if busy { ProgressView().controlSize(.small) }
                Button("Save Copy") {
                    if let backup, let firmware = item.firmware, model.saveCopy(of: backup, with: changed, firmware: firmware) { close() }
                }
                .buttonStyle(.flat)
                .help("Save the changes as a new backup. This backup stays as it is.")
                Button("Upload…") { confirmingUpload = true }
                    .buttonStyle(.flatProminent)
                    .disabled(!model.canBackUp)
                    .help(model.link.info == nil ? "Connect your camera to upload" : "Put the changed recipes on the camera")
            }
            .disabled(busy)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .alert("Upload \(changedSlots) to Your Camera?", isPresented: $confirmingUpload) {
            Button("Cancel", role: .cancel) {}
            Button("Upload") {
                let edits = changed
                Task { if let backup, await model.upload(edits, editedFrom: backup, firmware: item.firmware) { close() } }
            }
        } message: {
            Text("These recipes will replace the ones in the same slots on the camera. The camera’s current settings are backed up first, and its other settings stay as they are.\n\nUploading edited recipes is experimental. Keep the camera on and connected until it finishes.")
        }
    }

    private func finish() {
        if changed.isEmpty { close() } else { confirmingDiscard = true }
    }

    private var subtitle: String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return [f.string(from: item.date), item.model, item.firmware.map { "Firmware \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct RecipeCard: View {
    @Binding var recipe: RecipeRecord
    let editable: Bool
    let editing: Bool
    let changed: Bool
    let toggle: () -> Void
    let revert: () -> Void
    @State private var copied = false

    var body: some View {
        let setting = recipe.setting
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("C\(recipe.slot)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(changed ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint)))
                if editing {
                    TextField("Name", text: $recipe.name)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .help("Up to 25 plain letters, numbers and symbols")
                } else {
                    Text(setting.name.isEmpty ? "Unnamed" : setting.name)
                        .font(.headline)
                        .foregroundStyle(setting.name.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    if changed {
                        Button("Undo Changes", systemImage: "arrow.uturn.backward", action: revert).help("Undo Changes")
                    }
                    if editable {
                        Button(editing ? "Finish Editing" : "Edit", systemImage: editing ? "checkmark" : "pencil", action: toggle)
                            .help(editing ? "Finish Editing" : "Edit Recipe")
                    }
                    Button("Copy", systemImage: copied ? "checkmark.circle" : "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(setting.text, forType: .string)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                    }
                    .help("Copy Recipe as Text")
                }
                .buttonStyle(.flatIcon)
            }
            if editing {
                // As in System Settings: name on the left, choice on the right, a hairline between rows.
                VStack(spacing: 0) {
                    ForEach(fields) { field in
                        if field != fields.first { Divider() }
                        HStack {
                            Text(field.rawValue)
                            Spacer(minLength: 8)
                            Picker(field.rawValue, selection: $recipe[field]) {
                                ForEach(recipe.options(for: field), id: \.code) { Text($0.label).tag($0.code) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .buttonStyle(.borderless)
                            .tint(.secondary)
                            .fixedSize()
                        }
                        .frame(minHeight: 36)
                    }
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    ForEach(setting.rows, id: \.0) { label, value in
                        GridRow {
                            Text(label).foregroundStyle(.secondary)
                            Text(value).textSelection(.enabled)
                        }
                    }
                }
                .font(.callout)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.6)))
    }

    private var fields: [RecipeField] {
        let temperature = RecipeField.whiteBalance.options.last?.code
        return RecipeField.allCases.filter { $0 != .kelvin || recipe[.whiteBalance] == temperature }
    }
}
