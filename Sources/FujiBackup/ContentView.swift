import SwiftUI
import UniformTypeIdentifiers
import FujiBackupCore

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var choosingFile = false

    var body: some View {
        VStack(spacing: 0) {
            CameraHeader(model: model)
            Divider()
            BackupList(model: model)
                // On a different view from the notice alert: only one alert per view is shown.
                .alert(restoreTitle, isPresented: restoring, presenting: model.pendingRestore) { pending in
                    Button("Cancel", role: .cancel) {}
                    Button("Restore", role: .destructive) { Task { await model.restore(pending) } }
                } message: { pending in
                    Text("All camera settings, including custom settings C1–C7, will be replaced with “\(pending.url.deletingPathExtension().lastPathComponent)”. The camera’s current settings are backed up first.")
                }
        }
        .frame(minWidth: 440, minHeight: 440)
        .overlay { RecipesPanel(model: model) }
        .animation(.easeOut(duration: 0.18), value: model.viewing)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Show in Finder", systemImage: "folder") { model.library.reveal() }
                    .help("Show the backups folder in Finder")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Restore from File…", systemImage: "square.and.arrow.down") { choosingFile = true }
                    .help("Restore a backup saved somewhere else")
                    .disabled(!model.canBackUp)
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            if case let .success(url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                model.askToRestore(url)
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
        }
        .alert(model.notice?.title ?? "", isPresented: showingNotice, presenting: model.notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
    }

    private var restoreTitle: String {
        "Restore Settings to Your \(model.link.info?.model ?? model.pendingRestore?.backup.model ?? "Camera")?"
    }

    private var restoring: Binding<Bool> {
        Binding(get: { model.pendingRestore != nil }, set: { if !$0 { model.pendingRestore = nil } })
    }

    private var showingNotice: Binding<Bool> {
        Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
    }
}

// MARK: Header

private struct CameraHeader: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.linearGradient(colors: [Color(white: 0.32), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "camera.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)
            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                StatusLine(model: model)
            }
            Spacer()
            Button {
                Task { await model.backUp() }
            } label: {
                if model.activity == .backingUp {
                    ProgressView().controlSize(.small).tint(.white).frame(width: 74, height: 18)
                } else {
                    Text("Back Up").frame(width: 74)
                }
            }
            .buttonStyle(.flatProminent)
            .disabled(!model.canBackUp)
            .keyboardShortcut("b", modifiers: .command)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(.background.secondary)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let steps {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(i + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(.tint))
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator))
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .background(.background.secondary)
            }
        }
    }

    private var title: String {
        switch model.link.state {
        case .searching: "No Camera"
        case let .connecting(name), let .wrongMode(name), let .unavailable(name, _): name
        case let .ready(info): info.model
        }
    }

    private static let modeStep: AttributedString =
        try! AttributedString(markdown: "In **SET UP › CONNECTION SETTING**, set **PC CONNECTION MODE** to **USB RAW CONV./BACKUP RESTORE**.")

    private var steps: [AttributedString]? {
        switch model.link.state {
        case .searching:
            ["Turn on your camera.", Self.modeStep, "Connect it to this Mac with a USB cable."]
        case .wrongMode:
            [Self.modeStep, "Unplug the cable and plug it in again."]
        case let .unavailable(_, reason):
            [AttributedString(reason), "Turn the camera off and on, then reconnect the cable."]
        default:
            nil
        }
    }
}

private struct StatusLine: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private var text: String {
        switch (model.activity, model.link.state) {
        case (.backingUp?, _): "Backing up…"
        case (.restoring?, _): "Restoring…"
        case (nil, .searching): "Waiting for a Fujifilm camera"
        case (nil, .connecting): "Connecting…"
        case (nil, .wrongMode): "Not in backup mode"
        case (nil, .unavailable): "Can’t connect"
        case let (nil, .ready(info)): "Firmware \(info.firmware) · Ready"
        }
    }

    private var color: Color {
        switch (model.activity, model.link.state) {
        case (.some, _): .blue
        case (nil, .ready): .green
        case (nil, .wrongMode), (nil, .unavailable): .orange
        default: .secondary.opacity(0.5)
        }
    }
}

// MARK: Backups

private struct BackupList: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.library.items.isEmpty {
            ContentUnavailableView("No Backups", systemImage: "clock.arrow.circlepath",
                                   description: Text("Backups of your camera’s settings appear here."))
                .frame(maxHeight: .infinity)
        } else {
            List(selection: $model.selection) {
                Section("Backups") {
                    ForEach(model.library.items) { item in
                        BackupRow(item: item, canRestore: model.canBackUp,
                                  showRecipes: { model.viewing = item },
                                  restore: { model.askToRestore(item.url) },
                                  delete: { model.askToDelete(item) })
                            .tag(item.id)
                    }
                }
            }
            .listStyle(.inset)
            .onDeleteCommand {                     // Delete key
                if model.viewing == nil, let item = item(model.selection.map { [$0] } ?? []) { model.askToDelete(item) }
            }
            // On the List, not BackupList: ContentView puts the restore alert on BackupList, and one view shows one alert.
            .alert("Delete This Backup?", isPresented: deleting, presenting: model.pendingDelete) { pending in
                Button("Cancel", role: .cancel) {}
                Button("Move to Trash", role: .destructive) { model.delete(pending) }
            } message: { pending in
                Text("“\(pending.url.deletingPathExtension().lastPathComponent)” will be moved to the Trash.")
            }
            .contextMenu(forSelectionType: BackupLibrary.Item.ID.self) { ids in
                if let item = item(ids) {
                    Button("Show Recipes") { model.viewing = item }
                    Button("Restore to Camera…") { model.askToRestore(item.url) }.disabled(!model.canBackUp)
                    Button("Show in Finder") { model.library.reveal(item) }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { model.askToDelete(item) }
                }
            } primaryAction: { ids in
                if model.viewing == nil { model.viewing = item(ids) }          // double-click or Return
            }
        }
    }

    private var deleting: Binding<Bool> {
        Binding(get: { model.pendingDelete != nil }, set: { if !$0 { model.pendingDelete = nil } })
    }

    private func item(_ ids: Set<BackupLibrary.Item.ID>) -> BackupLibrary.Item? {
        guard ids.count == 1 else { return nil }
        return model.library.items.first { $0.id == ids.first }
    }
}

private struct BackupRow: View {
    let item: BackupLibrary.Item
    let canRestore: Bool
    let showRecipes: () -> Void
    let restore: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.badge.gearshape")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.dateFormatter.string(from: item.date))
                    .font(.body.weight(.medium))
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 2) {
                Button("Recipes", systemImage: "camera.filters", action: showRecipes)
                    .help("Show Recipes")
                Button("Restore…", systemImage: "arrow.counterclockwise", action: restore)
                    .help("Restore to Camera…")
                    .disabled(!canRestore)
                Button("Delete", systemImage: "trash", action: delete)
                    .buttonStyle(.flatIconDestructive)
                    .help("Move to Trash…")
            }
            .buttonStyle(.flatIcon)
            .opacity(hovering ? 1 : 0)
        }
        .padding(.vertical, 4)
        .onHover { hovering = $0 }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private var details: String {
        [BackupName.isEdited(item.url.lastPathComponent) ? "Edited" : nil, item.model, item.firmware.map { "Firmware \($0)" }, item.size.formatted(.byteCount(style: .file))]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: Recipes panel

/// The recipes of `model.viewing`, centred over the window (a sheet would hang from the top).
private struct RecipesPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        if let item = model.viewing {
            ZStack {
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture { if !model.hasUnsavedRecipes { model.viewing = nil } }
                RecipesView(model: model, item: item) { model.viewing = nil }
                    .id(item.id)
                    .frame(maxWidth: 680, maxHeight: 720)
                    .background(.background, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.separator.opacity(0.6)))
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
                    .padding(20)
                    .accessibilityAddTraits(.isModal)
            }
            .transition(.opacity)
        }
    }
}
