import SwiftUI
import Combine

extension Notification.Name {
    static let ledgerDidBeginScrolling = Notification.Name("AIFinanceButler.ledgerDidBeginScrolling")
}

struct ComposerPanel: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focused: Bool

    let onPosted: (UUID?) -> Void
    @State private var text = ""
    @State private var expanded = false
    @State private var working = false
    @State private var status: ComposerStatus?
    @State private var pending: PendingAgentAction?
    @State private var undoToken: UndoToken?
    @State private var redoToken: RedoToken?
    @State private var retryText: String?
    @State private var retryDisplayInput: String?
    @State private var clarificationContext: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(spacing: LedgerTheme.Space.s) {
            if let status {
                DismissibleStatusCard(onDismiss: finishStatus) {
                    statusCard(status)
                }
                .id(status.id)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(alignment: .bottom, spacing: LedgerTheme.Space.s) {
                if expanded {
                    Button {
                        task?.cancel()
                        withAnimation(LedgerTheme.ease) { expanded = false; focused = false }
                    } label: {
                        Image(systemName: "xmark").frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起 AI 输入")
                }

                TextField("说说你刚花了什么……", text: $text, axis: .vertical)
                    .lineLimit(expanded ? 1...4 : 1...1)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .contentShape(Rectangle())
                    .focused($focused)
                    .submitLabel(.send)
                    .onTapGesture {
                        withAnimation(LedgerTheme.ease) { expanded = true }
                        focused = true
                    }
                    .onSubmit(submit)
                    .accessibilityLabel("AI 记账输入")

                if !text.isEmpty && expanded && !working {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("清空输入")
                }

                Button(action: submit) {
                    Group {
                        if working { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.up").fontWeight(.bold) }
                    }
                    .frame(width: 38, height: 38)
                    .background(canSubmit ? LedgerTheme.ColorToken.brand : Color.secondary.opacity(0.16), in: Circle())
                    .foregroundStyle(canSubmit ? Color.black : Color.secondary)
                }
                .disabled(!canSubmit)
                .accessibilityLabel(working ? "正在理解" : "发送")
            }
            .padding(.leading, LedgerTheme.Space.m)
            .padding(.trailing, 7)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: LedgerTheme.Radius.composer, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: LedgerTheme.Radius.composer).stroke(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
        }
        .animation(reduceMotion ? nil : LedgerTheme.ease, value: status?.id)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    guard status != nil,
                          value.translation.height >= 30,
                          abs(value.translation.height) > abs(value.translation.width) else { return }
                    finishStatus()
                }
        )
        .onReceive(NotificationCenter.default.publisher(for: .ledgerDidBeginScrolling)) { _ in
            focused = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { finishStatus() }
        }
        .onDisappear {
            task?.cancel()
            finishStatus()
        }
    }

    private var canSubmit: Bool { !working && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @ViewBuilder
    private func statusCard(_ status: ComposerStatus) -> some View {
        HStack(spacing: LedgerTheme.Space.m) {
            Image(systemName: status.icon)
                .foregroundStyle(status.tint)
                .symbolEffect(.pulse, isActive: working)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).font(.subheadline.weight(.semibold))
                if let detail = status.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            if pending != nil {
                Button("取消") { pending = nil; self.status = nil }.font(.caption)
                Button("确认", action: confirmPending).font(.caption.bold()).buttonStyle(.borderedProminent).tint(LedgerTheme.ColorToken.brand)
            } else if undoToken != nil || redoToken != nil {
                Button("完成", action: finishStatus)
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                    .accessibilityLabel("完成本次 AI 操作")
                if undoToken != nil {
                    Button("撤销", action: undo)
                        .font(.caption.bold())
                        .accessibilityLabel("撤销本次 AI 操作")
                } else {
                    Button("反撤销", action: redo)
                        .font(.caption.bold())
                        .accessibilityLabel("恢复刚撤销的 AI 操作")
                }
            } else if retryText != nil {
                Button("重试", action: retry).font(.caption.bold())
            }
        }
        .padding(LedgerTheme.Space.m)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(status.tint.opacity(0.25)))
        .accessibilityElement(children: .contain)
    }

    private func submit() {
        guard canSubmit else { return }
        let visibleText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = clarificationContext.map { "\($0)，补充：\(visibleText)" } ?? visibleText
        text = ""
        retryText = prompt
        retryDisplayInput = visibleText
        run(prompt, displayInput: visibleText)
    }

    private func retry() {
        guard let retryText else { return }
        run(retryText, displayInput: retryDisplayInput ?? retryText)
    }

    private func run(_ prompt: String, displayInput: String) {
        task?.cancel()
        working = true
        pending = nil
        undoToken = nil
        redoToken = nil
        status = ComposerStatus(icon: "sparkles", title: "正在理解", detail: "只会发送本次输入与少量必要上下文", tint: LedgerTheme.ColorToken.brand)
        let requestID = UUID()
        task = Task {
            do {
                let outcome = try await environment.agent.submit(
                    prompt,
                    displayInput: displayInput,
                    requestID: requestID
                )
                guard !Task.isCancelled else { return }
                handle(outcome, originalPrompt: prompt)
            } catch is CancellationError {
                status = nil
            } catch {
                focused = false
                status = ComposerStatus(icon: "exclamationmark.triangle.fill", title: "没有记账", detail: error.localizedDescription, tint: .orange)
            }
            working = false
        }
    }

    private func handle(_ outcome: AgentOutcome, originalPrompt: String) {
        switch outcome {
        case .posted(let items, let undo):
            focused = false
            clarificationContext = nil
            retryText = nil
            retryDisplayInput = nil
            undoToken = undo
            redoToken = nil
            let detail: String
            if let first = items.first {
                detail = "\(first.title) · \(MoneyCodec.currency(minor: first.amountMinor))"
                onPosted(first.id)
            } else {
                detail = "操作已完成"
                onPosted(nil)
            }
            status = ComposerStatus(icon: "checkmark.circle.fill", title: "已记账", detail: detail, tint: LedgerTheme.ColorToken.income)
        case .clarified(let question):
            clarificationContext = originalPrompt
            retryText = nil
            retryDisplayInput = nil
            status = ComposerStatus(icon: "questionmark.bubble.fill", title: "还差一点信息", detail: question, tint: .orange)
            expanded = true
            focused = true
        case .needsConfirmation(let pending):
            focused = false
            self.pending = pending
            status = ComposerStatus(icon: "checkmark.shield.fill", title: "请确认", detail: pending.summary, tint: .orange)
        case .noAction(let message):
            focused = false
            retryText = nil
            status = ComposerStatus(icon: "info.circle.fill", title: "没有执行操作", detail: message, tint: .secondary)
        }
    }

    private func confirmPending() {
        guard let pending else { return }
        do {
            let outcome = try environment.agent.confirm(pending)
            self.pending = nil
            handle(outcome, originalPrompt: pending.effectivePrompt)
        } catch {
            status = ComposerStatus(icon: "exclamationmark.triangle.fill", title: "操作失败", detail: error.localizedDescription, tint: .orange)
        }
    }

    private func undo() {
        guard let undoToken else { return }
        do {
            redoToken = try environment.agent.undo(undoToken)
            self.undoToken = nil
            status = ComposerStatus(icon: "arrow.uturn.backward.circle.fill", title: "已撤销", detail: nil, tint: .secondary)
        } catch {
            status = ComposerStatus(icon: "exclamationmark.triangle.fill", title: "撤销失败", detail: error.localizedDescription, tint: .orange)
        }
    }

    private func redo() {
        guard let redoToken else { return }
        do {
            undoToken = try environment.agent.redo(redoToken)
            self.redoToken = nil
            status = ComposerStatus(icon: "arrow.uturn.forward.circle.fill", title: "已恢复", detail: nil, tint: LedgerTheme.ColorToken.income)
            onPosted(nil)
        } catch {
            status = ComposerStatus(icon: "exclamationmark.triangle.fill", title: "恢复失败", detail: error.localizedDescription, tint: .orange)
        }
    }

    private func finishStatus() {
        task?.cancel()
        task = nil
        working = false
        status = nil
        pending = nil
        undoToken = nil
        redoToken = nil
        retryText = nil
        retryDisplayInput = nil
        clarificationContext = nil
        focused = false
        expanded = false
    }
}

private struct ComposerStatus: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let detail: String?
    let tint: Color
}

private struct DismissibleStatusCard<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onDismiss: () -> Void
    @ViewBuilder let content: Content

    @State private var offset: CGSize = .zero

    private var distance: CGFloat {
        max(abs(offset.width), max(0, offset.height))
    }

    private var cardOpacity: Double {
        Double(max(CGFloat(0.25), CGFloat(1) - distance / CGFloat(180)))
    }

    var body: some View {
        content
            .offset(offset)
            .opacity(cardOpacity)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        offset = trackedOffset(for: value.translation)
                    }
                    .onEnded { value in
                        let translation = trackedOffset(for: value.translation)
                        let projected = trackedOffset(for: value.predictedEndTranslation)
                        if shouldDismiss(translation) || shouldDismiss(projected) {
                            let destination = dismissalDestination(from: projected == .zero ? translation : projected)
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                offset = destination
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.14)) {
                                onDismiss()
                            }
                        } else {
                            withAnimation(reduceMotion ? nil : LedgerTheme.ease) {
                                offset = .zero
                            }
                        }
                    }
            )
            .accessibilityAction(named: "结束本轮") { onDismiss() }
    }

    private func trackedOffset(for translation: CGSize) -> CGSize {
        if abs(translation.width) >= abs(translation.height) {
            return CGSize(width: translation.width, height: 0)
        }
        guard translation.height > 0 else { return .zero }
        return CGSize(width: 0, height: translation.height)
    }

    private func shouldDismiss(_ translation: CGSize) -> Bool {
        abs(translation.width) >= 72 || translation.height >= 30
    }

    private func dismissalDestination(from translation: CGSize) -> CGSize {
        if abs(translation.width) >= abs(translation.height) {
            return CGSize(width: translation.width >= 0 ? 420 : -420, height: 0)
        }
        return CGSize(width: 0, height: 220)
    }
}
