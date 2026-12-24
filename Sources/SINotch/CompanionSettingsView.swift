import SwiftUI
import SINotchCore

struct CompanionSettingsView: View {
    @AppStorage("appLanguage") private var appLanguage = "auto"
    @AppStorage("companionStyle") private var savedStyle = CompanionStyle.robot.rawValue
    @AppStorage("showCompanion") private var showCompanion = true
    @ObservedObject private var library = CustomCompanionLibrary.shared
    @State private var previewStatus: AgentStatus = .working
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [GridItem(.adaptive(minimum: 105), spacing: 8)]
    private var selectedStyle: CompanionStyle { CompanionStyle(rawValue: savedStyle) ?? .robot }

    var body: some View {
        let _ = appLanguage
        let custom = library.selected(savedStyle)?.pet
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.tr("companion.description"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 20) {
                CompanionView(status: previewStatus, size: 94, style: selectedStyle, custom: custom)
                    .id(savedStyle)
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 12) {
                    Text(custom?.name ?? L10n.tr(selectedStyle.displayNameKey))
                        .font(.system(size: 17, weight: .medium))
                    Picker(L10n.tr("companion.previewStatus"), selection: $previewStatus) {
                        ForEach(AgentStatus.allCases, id: \.rawValue) { status in
                            Text(status.label).tag(status)
                        }
                    }.frame(maxWidth: 250)
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 8)

            CustomCompanionSettings(library: library, selection: $savedStyle, visible: $showCompanion)

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(CompanionStyle.allCases) { style in
                    let selected = custom == nil && selectedStyle == style
                    Button {
                        savedStyle = style.rawValue
                        showCompanion = true
                    } label: {
                        VStack(spacing: 8) {
                            CompanionView(status: selected ? previewStatus : .idle, size: 40,
                                          interactive: false, style: style, animated: selected)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                            HStack(spacing: 5) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(NotchDesign.accent)
                                        .font(.system(size: 10))
                                }
                                Text(L10n.tr(style.displayNameKey))
                                    .font(.system(size: 11, weight: selected ? .medium : .regular))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selected ? NotchDesign.accent.opacity(0.16) : Color.white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr(style.displayNameKey))
                    .accessibilityIdentifier("companion-option-" + style.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: savedStyle)
        }
        .font(.system(size: 12))
    }
}
