import SwiftUI
import SINotchCore

struct CompanionSettingsView: View {
    @AppStorage("appLanguage") private var appLanguage = "auto"
    @AppStorage("companionStyle") private var savedStyle = CompanionStyle.robot.rawValue
    @AppStorage("showCompanion") private var showCompanion = true
    @ObservedObject private var library = CustomCompanionLibrary.shared
    @State private var previewStatus: AgentStatus = .working
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = appLanguage
        let selected = CompanionStyle(rawValue: savedStyle) ?? .robot
        let custom = library.selected(savedStyle)?.pet
        let name = custom?.name ?? L10n.tr(selected.displayNameKey)
        VStack(alignment: .leading, spacing: 20) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    CompanionLandscape()
                    CompanionView(status: previewStatus, size: 120, style: selected, custom: custom)
                        .id(savedStyle)
                        .transition(.opacity)
                        .help(L10n.tr("Нажмите, чтобы поздороваться"))
                        .position(x: geometry.size.width * 0.72, y: 95)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.tr("pet.preview"))
                            .font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                        Text(name)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .lineLimit(2).minimumScaleFactor(0.55)
                            .foregroundStyle(.white)
                        statusMenu.padding(.top, 10)
                    }
                    .frame(width: geometry.size.width * 0.48, alignment: .leading)
                    .padding(.leading, 26)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .frame(height: 180)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: savedStyle)

            CustomCompanionSettings(library: library, selection: $savedStyle, visible: $showCompanion) {
                LazyVGrid(columns: CompanionTile.columns, spacing: 10) {
                    ForEach(CompanionStyle.allCases) { style in
                        CompanionTile(style: style, selected: custom == nil && selected == style) {
                            savedStyle = style.rawValue
                            showCompanion = true
                        }
                        .accessibilityIdentifier("companion-option-" + style.rawValue)
                    }
                }
            }
        }
    }

    private var statusMenu: some View {
        Menu {
            Picker(L10n.tr("companion.previewStatus"), selection: $previewStatus) {
                ForEach(AgentStatus.allCases, id: \.self) { status in
                    Label(status.label, systemImage: status.symbol).tag(status)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: previewStatus.symbol)
                    .foregroundStyle(previewStatus.tint)
                Text(previewStatus.label)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.callout.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 13).frame(height: 32)
            .background(.white.opacity(0.15), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(L10n.tr("companion.previewStatus"))
        .accessibilityValue(previewStatus.label)
        .accessibilityIdentifier("companion-preview-status")
        .help(L10n.tr("companion.previewStatus"))
    }
}

struct CompanionTile: View {
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)
    var style: CompanionStyle = .robot
    var custom: CustomCompanion?
    let selected: Bool
    let select: () -> Void

    var body: some View {
        let name = custom?.name ?? L10n.tr(style.displayNameKey)
        Button(action: select) {
            VStack(spacing: 5) {
                CompanionView(status: .idle, size: 60, interactive: false, style: style, animated: false, custom: custom)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Text(name)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.88)
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 108)
            .overlay(alignment: .topLeading) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .medium))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                        .padding(8)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(CompanionTileStyle(selected: selected))
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(name)
    }
}

private struct CompanionTileStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        configuration.label
            .background(SettingsPalette.card, in: shape)
            .background(Color.accentColor.opacity(selected ? 0.28 : 0), in: shape)
            .overlay(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.1 : hovered ? 0.045 : 0)))
            .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0)))
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.97 : hovered ? 1.025 : 1)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
