import SwiftUI

struct AgentInteractionView: View {
    @ObservedObject var model: AppModel
    let request: AgentInteraction
    let providerName: String
    let canOpenAgent: Bool
    let openAgent: () -> Void
    @State private var answers: [String: String] = [:]
    @State private var ready = false
    @State private var focusedAnswer: String?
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
                if request.questions.count > 1 {
                    let count = request.questions.filter { AgentInteraction.validAnswer(answers[$0.id] ?? "") }.count
                    Text("\(count)/\(request.questions.count)").monospacedDigit().font(.caption)
                        .foregroundStyle(count == request.questions.count ? NotchDesign.secondary : NotchDesign.attention)
                }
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
                            .background(.black.opacity(0.27), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    ForEach(request.questions) { question in editor(question) }
                    if !canOpenAgent && failed {
                        Text(L10n.tr("interaction.openManually", providerName)).font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minHeight: 38, maxHeight: model.showingAttention ? .infinity : request.isApproval ? 160 : 240)
            .disabled(sending)
            if failed {
                Text(L10n.tr("interaction.failed", providerName)).font(.system(size: 11)).foregroundStyle(.red)
            } else if sending {
                Label(L10n.tr("interaction.sending", providerName), systemImage: "hourglass").font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
            }
            if request.questions.count == 1, let question = request.questions.first {
                answerField(question)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if !request.isApproval && !blocked && request.questions.contains(where: { !$0.secret }) {
                    Text("⌘↩").font(.system(size: 11, weight: .medium)).foregroundStyle(NotchDesign.muted)
                }
                actions.layoutPriority(1).disabled(blocked || !ready)
            }
        }
        .padding(12)
        .background(NotchDesign.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                VStack(spacing: 3) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        let selected = answers[question.id] == option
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
                                .background(selected ? NotchDesign.attention.opacity(0.14) : .white.opacity(0.045),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(blocked).accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("interaction-option-\(request.id)-\(question.id)-\(index)")
                    }
                }

            }
            if request.questions.count > 1 { answerField(question) }
        }
    }

    private func answerField(_ question: AgentInteraction.Question) -> some View {
        let value = answers[question.id] ?? ""
        let tooLong = value.utf8.count > AgentInteraction.maxAnswerBytes
        let missing = request.questions.count > 1 && !AgentInteraction.validAnswer(value)
        return VStack(alignment: .leading, spacing: 4) {
            Group {
                if question.secret {
                    SecureField(L10n.tr("Ваш ответ"), text: answer(question.id))
                        .textFieldStyle(.plain).disabled(blocked)
                } else {
                    AnswerEditor(text: answer(question.id), id: question.id,
                                 maxLines: model.expandedPanelHeight < 410 ? 3 : 8, onFocus: { focused in
                        if focused { focusedAnswer = question.id }
                        else if focusedAnswer == question.id { focusedAnswer = nil }
                    }, submit: submit)
                    .disabled(blocked)
                    .overlay(alignment: .topLeading) {
                        if value.isEmpty {
                            Text(L10n.tr("Ваш ответ")).foregroundStyle(NotchDesign.muted)
                                .padding(.top, 2).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 11).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(tooLong ? NotchDesign.attention :
                        focusedAnswer == question.id ? NotchDesign.attention.opacity(0.7) : .clear, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            if tooLong || missing {
                Text(tooLong ? L10n.tr("answer.limit", AgentInteraction.maxAnswerBytes) : L10n.tr("answer.required"))
                    .font(.caption).foregroundStyle(NotchDesign.attention)
            }
        }
    }

    private func submit() {
        guard ready, !blocked, request.accepts(answers: answers) else { return }
        model.respondToInteraction(request, answers: answers)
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
                .buttonStyle(NotchActionButtonStyle(prominent: !action.destructive, size: .large))
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("interaction-action-" + request.id + "-" + action.id)
        }
        if !request.isApproval {
            Button(L10n.tr("Ответить"), action: submit)
                .buttonStyle(NotchActionButtonStyle(prominent: true, size: .large))
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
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
