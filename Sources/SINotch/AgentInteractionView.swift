import SwiftUI

struct AgentInteractionView: View {
    @ObservedObject var model: AppModel
    let request: AgentInteraction
    let providerName: String
    let canOpenAgent: Bool
    let openAgent: () -> Void
    @State private var answers: [String: String] = [:]
    @State private var ready = false
    private var sending: Bool { model.interactionSubmitting.contains(request.id) }
    private var failed: Bool { model.interactionErrors.contains(request.id) }
    private var blocked: Bool {
        failed || model.interactions(for: request.sessionID).contains { model.interactionSubmitting.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Label(L10n.tr(request.isApproval ? "interaction.approvalTitle" : "interaction.questionTitle"),
                      systemImage: request.isApproval ? "hand.raised" : "bubble.left")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(NotchPalette.attention)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let seconds = max(0, Int(ceil(request.expiresAt - ProcessInfo.processInfo.systemUptime)))
                    Label(String(format: "%d:%02d", seconds / 60, seconds % 60), systemImage: "timer")
                        .font(.system(size: 10)).monospacedDigit()
                        .foregroundStyle(seconds <= 15 ? NotchPalette.attention : NotchDesign.secondary)
                        .help(L10n.tr("attention.remaining"))
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !request.detail.isEmpty {
                        Text(request.detail).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(request.questions) { question in editor(question) }
                    if !canOpenAgent && failed {
                        Text(L10n.tr("interaction.openManually", providerName)).font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
                    }
                }.padding(.trailing, 4)
            }
            .frame(minHeight: 44, maxHeight: model.showingAttention ? .infinity : request.isApproval ? 200 : 300)
            .disabled(blocked)
            if request.questions.count == 1, let question = request.questions.first {
                answerField(question).disabled(blocked)
            }
            if failed {
                Text(L10n.tr("interaction.failed", providerName)).font(.system(size: 11)).foregroundStyle(.orange)
            } else if sending {
                Label(L10n.tr("interaction.sending", providerName), systemImage: "hourglass").font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
            }
            HStack(spacing: 8) {
                if canOpenAgent {
                    Button(action: openAgent) { Image(systemName: "arrow.up.forward.app").font(.system(size: 14)) }
                        .buttonStyle(.plain).foregroundStyle(NotchDesign.secondary)
                        .accessibilityLabel(L10n.tr("interaction.openAgent", providerName))
                        .help(L10n.tr("interaction.openAgent", providerName))
                }
                Spacer(minLength: 0)
                actions.disabled(blocked || !ready)
            }
        }
        .padding(12)
        .background(NotchPalette.attention.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(NotchPalette.attention.opacity(0.18)) }
        .task(id: request.id) {
            ready = false
            answers = model.interactionDrafts[request.id] ?? [:]
            // A double click on a disappearing button must not decide the next request.
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            if !Task.isCancelled { ready = true }
        }
    }

    private func editor(_ question: AgentInteraction.Question) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(question.title).font(.system(size: 12, weight: .medium)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                let selected = answers[question.id] == option
                Button { setAnswer(option, for: question.id) } label: {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected ? NotchDesign.accent : NotchDesign.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(option).fixedSize(horizontal: false, vertical: true)
                            if question.optionDescriptions.indices.contains(index), !question.optionDescriptions[index].isEmpty {
                                Text(question.optionDescriptions[index]).foregroundStyle(NotchDesign.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }.font(.system(size: 11)).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(selected ? NotchDesign.accent.opacity(0.12) : .white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("interaction-option-\(request.id)-\(question.id)-\(index)")
            }
            if request.questions.count > 1 { answerField(question) }
        }
    }

    @ViewBuilder private func answerField(_ question: AgentInteraction.Question) -> some View {
        if question.secret {
            SecureField(L10n.tr("Ваш ответ"), text: answer(question.id)).textFieldStyle(.roundedBorder)
        } else {
            TextField(L10n.tr("Ваш ответ"), text: answer(question.id), axis: .vertical)
                .lineLimit(1...4).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("interaction-answer-" + question.id)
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
                .buttonStyle(NotchActionButtonStyle(prominent: !action.destructive, destructive: action.destructive))
                .accessibilityIdentifier("interaction-action-" + request.id + "-" + action.id)
        }
        if !request.isApproval {
            Button(L10n.tr("Ответить")) { model.respondToInteraction(request, answers: answers) }
                .buttonStyle(NotchActionButtonStyle(prominent: true))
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
