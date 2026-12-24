import SwiftUI
import UniformTypeIdentifiers
import SINotchCore

struct CustomCompanionSettings<Collection: View>: View {
    @ObservedObject var library: CustomCompanionLibrary
    @Binding var selection: String
    @Binding var visible: Bool
    @ViewBuilder var collection: () -> Collection
    @State private var showingEditor = false
    @State private var idea = ""
    @State private var copied = false
    @State private var draft: CustomCompanion?
    @State private var replacing: UUID?
    @State private var deleting: CustomCompanionLibrary.Entry?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(L10n.tr("pet.collection")).font(.system(size: 17, weight: .semibold))
                Spacer()
                if !library.loadFailed {
                    importActions.labelStyle(.iconOnly)
                    Button {
                        error = nil
                        showingEditor = true
                    } label: {
                        Label(L10n.tr("pet.create"), systemImage: "plus")
                    }
                    .buttonStyle(NotchActionButtonStyle(prominent: true))
                    .accessibilityIdentifier("pet-create")
                }
            }
            .controlSize(.large)
            if library.loadFailed {
                Text(L10n.tr("pet.storage")).foregroundStyle(.orange)
            } else if let error, !showingEditor {
                Text(L10n.tr(error)).font(.callout).foregroundStyle(.orange)
            }
            collection()
            if !library.entries.isEmpty {
                Text(L10n.tr("pet.mine")).font(.system(size: 17, weight: .semibold)).padding(.top, 6)
                LazyVGrid(columns: CompanionTile.columns, spacing: 10) {
                    ForEach(library.entries) { entry in
                        CompanionTile(custom: entry.pet, selected: entry.selection == selection) {
                            selection = entry.selection
                            visible = true
                        }
                        .overlay(alignment: .topTrailing) {
                            Menu {
                                Button(L10n.tr("pet.edit")) { edit(entry.pet, id: entry.id) }
                                Button(L10n.tr("pet.replace")) { openFile(replacing: entry.id) }
                                Button(L10n.tr("pet.export")) { export(entry.pet) }
                                Divider()
                                Button(L10n.tr("pet.delete"), role: .destructive) { deleting = entry }
                            } label: { Image(systemName: "ellipsis.circle.fill") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(6)
                            .accessibilityLabel(entry.pet.name)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingEditor, onDismiss: {
            draft = nil
            replacing = nil
            error = nil
        }) { [draft] in
            // File and clipboard actions set the draft and present the sheet in the same update.
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.tr(draft == nil ? "pet.new" : "pet.editTitle")).font(.title2.bold())
                if let pet = draft {
                    editor(pet)
                } else {
                    Text(L10n.tr("pet.guide")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        TextField(L10n.tr("pet.idea"), text: $idea)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: idea) { copied = false }
                        Button {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            copied = pasteboard.setString(CustomCompanion.brief(idea), forType: .string)
                        } label: {
                            Label(L10n.tr(copied ? "pet.copied" : "pet.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        }.buttonStyle(NotchActionButtonStyle(prominent: true))
                    }
                }
                if let error {
                    Text(L10n.tr(error)).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(L10n.tr("task.cancelSelection")) { showingEditor = false }
                        .buttonStyle(NotchActionButtonStyle()).keyboardShortcut(.cancelAction)
                    Spacer()
                    if let pet = draft {
                        Button(L10n.tr("pet.save")) { save(pet) }
                            .buttonStyle(NotchActionButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                            .disabled((try? pet.validated()) == nil).accessibilityIdentifier("pet-save")
                    } else {
                        importActions
                    }
                }
            }
            .controlSize(.large)
            .frame(width: 500).padding(24)
        }
        .alert(L10n.tr("pet.confirm"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { entry in
            Button(L10n.tr("pet.delete"), role: .destructive) {
                do {
                    try library.remove(entry.id)
                    if selection == entry.selection { selection = CompanionStyle.robot.rawValue }
                    error = nil
                } catch { self.error = "pet.storage" }
            }
            Button(L10n.tr("task.cancelSelection"), role: .cancel) { }
        } message: { entry in Text(entry.pet.name) }
    }

    private var importActions: some View {
        Group {
            Button { openFile() } label: { Label(L10n.tr("pet.import"), systemImage: "square.and.arrow.down") }
                .buttonStyle(NotchActionButtonStyle()).accessibilityIdentifier("pet-import").help(L10n.tr("pet.import"))
            Button {
                guard let json = NSPasteboard.general.string(forType: .string),
                      json.utf8.count <= CustomCompanion.maxBytes,
                      let pet = try? CustomCompanion.parse(Data(json.utf8)) else {
                    error = "pet.invalid"
                    return
                }
                edit(pet)
            } label: { Label(L10n.tr("pet.paste"), systemImage: "doc.on.clipboard") }
                .buttonStyle(NotchActionButtonStyle()).accessibilityIdentifier("pet-paste").help(L10n.tr("pet.paste"))
        }
    }

    private func editor(_ pet: CustomCompanion) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField(L10n.tr("pet.name"), text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }))
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("pet-name")
            HStack(spacing: 6) {
                ForEach([AgentStatus.idle, .working, .waiting, .completed, .failed], id: \.self) { status in
                    VStack {
                        CompanionView(status: status, size: 60, interactive: false, animated: status == .working, custom: pet)
                        Text(status.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).help(status.label)
                }
            }
        }
    }

    private func save(_ pet: CustomCompanion) {
        do {
            let entry = try library.save(pet, replacing: replacing)
            selection = entry.selection
            visible = true
            showingEditor = false
            idea = ""
            copied = false
        } catch CustomCompanion.Problem.full { error = "pet.full" }
        catch { self.error = "pet.storage" }
    }

    private func edit(_ pet: CustomCompanion, id: UUID? = nil) {
        error = nil
        replacing = id
        draft = pet
        showingEditor = true
    }

    private func openFile(replacing id: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { edit(try CustomCompanion.read(url), id: id) }
            catch { self.error = "pet.invalid" }
        }
    }

    private func export(_ pet: CustomCompanion) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "pet.json"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try pet.exported().write(to: url, options: .atomic) }
            catch { self.error = "pet.storage" }
        }
    }
}
