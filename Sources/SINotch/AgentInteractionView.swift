import SwiftUI

struct AgentInteractionView: View {
    @ObservedObject var model: AppModel
    let request: AgentInteraction
    let providerName: String
    let canOpenAgent: Bool
    let openAgent: () -> Void
    @State private var answers: [String: String] = [:]
    @State private var ready = false
    @FocusState private var focusedAnswer: String?
    private var sending: Bool { model.interactionSubmitting.contains(request.id) }
    private var failed: Bool { model.interactionErrors.contains(request.id) }
    private var blocked: Bool {
        failed || model.interactions(for: request.sessionID).contains { model.interactionSubmitting.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: request.isApproval ? "hand.raised.fill" : "bubble.left.fill")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(NotchDesign.attention)
                Text(L10n.tr(request.isApproval ? "interaction.approvalTitle" : "interaction.questionTitle"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(NotchDesign.secondary)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let seconds = max(0, Int(ceil(request.expiresAt - ProcessInfo.processInfo.systemUptime)))
                    Label(String(format: "%d:%02d", seconds / 60, seconds % 60), systemImage: "timer")
                        .font(.system(size: 10)).monospacedDigit()
                        .foregroundStyle(seconds <= 15 ? NotchPalette.attention : NotchDesign.secondary)
                        .help(L10n.tr("attention.remaining"))
                }
                if canOpenAgent {
                    Button(action: openAgent) {
                        Image(systemName: "arrow.up.forward.app").font(.system(size: 12))
                            .frame(width: 20, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(NotchDesign.secondary)
                    .accessibilityLabel(L10n.tr("interaction.openAgent", providerName))
                    .help(L10n.tr("interaction.openAgent", providerName))
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !request.detail.isEmpty {
                        Text(request.detail).font(.system(size: 11, design: .monospaced)).lineSpacing(2)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                    }
                    ForEach(request.questions) { question in editor(question) }
                    if !canOpenAgent && failed {
                        Text(L10n.tr("interaction.openManually", providerName)).font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: 38, maxHeight: model.showingAttention ? .infinity : request.isApproval ? 160 : 240)
            .disabled(blocked)
            if failed {
                Text(L10n.tr("interaction.failed", providerName)).font(.system(size: 11)).foregroundStyle(.red)
            } else if sending {
                Label(L10n.tr("interaction.sending", providerName), systemImage: "hourglass").font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if request.questions.count == 1, let question = request.questions.first {
                    answerField(question).disabled(blocked)
                } else {
                    Spacer(minLength: 0)
                }
                actions.layoutPriority(1).disabled(blocked || !ready)
            }
        }
        .padding(12)
        .background(NotchDesign.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(NotchDesign.divider, lineWidth: 0.5) }
        .task(id: request.id) {
            ready = false
            answers = model.interactionDrafts[request.id] ?? [:]
            // A double click on a disappearing button must not decide the next request.
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            if !Task.isCancelled { ready = true }
        }
    }

    private func editor(_ question: AgentInteraction.Question) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(question.title).font(.system(size: 13, weight: .semibold)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !question.options.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        let selected = answers[question.id] == option
                        if index > 0 {
                            Rectangle().fill(NotchDesign.divider).frame(height: 0.5).padding(.leading, 32)
                        }
                        Button { setAnswer(option, for: question.id) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .symbolRenderingMode(.palette).foregroundStyle(.white, NotchDesign.control)
                                } else {
                                    Image(systemName: "circle").foregroundStyle(NotchDesign.muted)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                                    if question.optionDescriptions.indices.contains(index), !question.optionDescriptions[index].isEmpty {
                                        Text(question.optionDescriptions[index]).foregroundStyle(NotchDesign.secondary)
                                            .font(.system(size: 10.5)).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 0)
                            }.font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(selected ? NotchDesign.control.opacity(0.12) : .clear)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("interaction-option-\(request.id)-\(question.id)-\(index)")
                    }
                }
                .background(.white.opacity(0.045))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            if request.questions.count > 1 { answerField(question) }
        }
    }

    private func answerField(_ question: AgentInteraction.Question) -> some View {
        Group {
            if question.secret {
                SecureField(L10n.tr("Ваш ответ"), text: answer(question.id))
            } else {
                TextField(L10n.tr("Ваш ответ"), text: answer(question.id), axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("interaction-answer-" + question.id)
            }
        }.textFieldStyle(.plain).font(.system(size: 12))
            .focused($focusedAnswer, equals: question.id)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(
                    focusedAnswer == question.id ? NotchDesign.control : NotchDesign.divider, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private var actions: some View {
        // Keep persistent grants separate from one-time decisions.
        let primary = request.actions.filter { ["interaction.allowOnce", "interaction.deny"].contains($0.label) }
        let more = request.actions.filter { !primary.contains($0) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { controls(primary, more) }
            VStack(alignment: .trailing, spacing: 4) { controls(primary, more) }
        }
    }

    @ViewBuilder private func controls(_ primary: [AgentInteraction.Action], _ more: [AgentInteraction.Action]) -> some View {
        if !more.isEmpty {
            Menu {
                ForEach(more) { action in
                    Button(L10n.tr(action.label)) { model.respondToInteraction(request, action: action.id) }
                        .accessibilityIdentifier("interaction-action-" + request.id + "-" + action.id)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().help(L10n.tr("attention.more"))
        }
        ForEach(primary.sorted { $0.destructive && !$1.destructive }) { action in
            Button(L10n.tr(action.label)) { model.respondToInteraction(request, action: action.id) }
                .buttonStyle(InteractionButtonStyle(primary: !action.destructive))
                .accessibilityIdentifier("interaction-action-" + request.id + "-" + action.id)
        }
        if !request.isApproval {
            Button(L10n.tr("Ответить")) { model.respondToInteraction(request, answers: answers) }
                .buttonStyle(InteractionButtonStyle(primary: true))
                .disabled(!request.accepts(answers: answers))
                .accessibilityIdentifier("interaction-submit-" + request.id)
        }
    }

    private func setAnswer(_ value: String, for id: String) {
        answers[id] = value
        model.rememberDraft(answers, for: request)
    }

    private func answer(_ id: String) -> Binding<String> {
        Binding(get: { answers[id] ?? "" }, set: { setAnswer($0, for: id) })
    }
}

/// Identical metrics for all choices. Only the primary action uses the Mac's accent.
private struct InteractionButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(minHeight: 30)
            .foregroundStyle(.white)
            .background(primary ? NotchDesign.control : NotchDesign.selected, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.72 : 1)
    }
}
