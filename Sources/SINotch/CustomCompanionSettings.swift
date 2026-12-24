import SwiftUI
import UniformTypeIdentifiers
import SINotchCore

struct CustomCompanionSettings: View {
    @ObservedObject var library: CustomCompanionLibrary
    @Binding var selection: String
    @Binding var visible: Bool
    @State private var idea = ""
    @State private var copied = false
    @State private var draft: CustomCompanion?
    @State private var replacing: UUID?
    @State private var deleting: CustomCompanionLibrary.Entry?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.tr("pet.mine"), systemImage: "pawprint.fill").font(.headline)
            Text(L10n.tr("pet.guide")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField(L10n.tr("pet.idea"), text: $idea).textFieldStyle(.roundedBorder)
                    .onChange(of: idea) { copied = false }
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    copied = pasteboard.setString(CustomCompanion.brief(idea), forType: .string)
                } label: {
                    Label(L10n.tr(copied ? "pet.copied" : "pet.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }.buttonStyle(NotchActionButtonStyle())
            }
            if library.loadFailed {
                Text(L10n.tr("pet.storage")).foregroundStyle(.orange)
            } else {
                if let pet = draft {
                    editor(pet)
                } else {
                    HStack {
                        Button { openFile() } label: { Label(L10n.tr("pet.import"), systemImage: "square.and.arrow.down") }
                            .buttonStyle(NotchActionButtonStyle(prominent: true)).accessibilityIdentifier("pet-import")
                        Button(L10n.tr("pet.paste")) {
                            guard let json = NSPasteboard.general.string(forType: .string),
                                  json.utf8.count <= CustomCompanion.maxBytes,
                                  let pet = try? CustomCompanion.parse(Data(json.utf8)) else {
                                error = "pet.invalid"
                                return
                            }
                            edit(pet)
                        }.buttonStyle(NotchActionButtonStyle()).accessibilityIdentifier("pet-paste")
                    }
                }
                if let error { Text(L10n.tr(error)).font(.caption).foregroundStyle(.orange) }
                ForEach(library.entries) { entry in
                    HStack {
                        Button {
                            selection = entry.selection
                            visible = true
                        } label: {
                            HStack(spacing: 10) {
                                CompanionView(status: .idle, size: 40, interactive: false, animated: false, custom: entry.pet)
                                Text(entry.pet.name).lineLimit(1)
                                if entry.selection == selection { Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint) }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Menu {
                            Button(L10n.tr("pet.edit")) { edit(entry.pet, id: entry.id) }
                            Button(L10n.tr("pet.replace")) { openFile(replacing: entry.id) }
                            Button(L10n.tr("pet.export")) { export(entry.pet) }
                            Divider()
                            Button(L10n.tr("pet.delete"), role: .destructive) { deleting = entry }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L10n.tr("pet.mine"))
                    }.disabled(draft != nil)
                }
            }
        }
        .padding(16).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 16))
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

    private func editor(_ pet: CustomCompanion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(L10n.tr("pet.name"), text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }))
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("pet-name")
            HStack(spacing: 6) {
                ForEach([AgentStatus.idle, .working, .waiting, .completed, .failed], id: \.self) { status in
                    CompanionView(status: status, size: 60, interactive: false, animated: status == .working, custom: pet)
                        .frame(maxWidth: .infinity).help(status.label)
                }
            }
            HStack {
                Button(L10n.tr("pet.save")) {
                    do {
                        let entry = try library.save(pet, replacing: replacing)
                        selection = entry.selection
                        visible = true
                        draft = nil
                        error = nil
                    } catch CustomCompanion.Problem.full { error = "pet.full" }
                    catch { self.error = "pet.storage" }
                }.buttonStyle(NotchActionButtonStyle(prominent: true)).disabled((try? pet.validated()) == nil)
                    .accessibilityIdentifier("pet-save")
                Button(L10n.tr("task.cancelSelection")) { draft = nil; error = nil }.buttonStyle(NotchActionButtonStyle())
            }
        }
    }

    private func edit(_ pet: CustomCompanion, id: UUID? = nil) {
        error = nil
        replacing = id
        draft = pet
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
