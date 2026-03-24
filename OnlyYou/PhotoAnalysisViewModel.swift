import Foundation
import UIKit

@MainActor
final class PhotoAnalysisViewModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isLoading = false
    @Published var pendingImage: UIImage? = nil
    @Published var chatInput = ""
    private let maxConversationTurns = 24
    private var conversationHistory: [ConversationTurn] = []
    private var pendingConfirmation: PendingConfirmation?
    private var declinedProposalKeys: Set<String> = []
    private var completedProposalKeys: Set<String> = []
    private var currentLanguageCode: String = "en"

    init() {}

    func startSession(sections: [HealthSection], profile: UserProfile?, languageCode: String) async {
        pendingImage = nil
        chatInput = ""
        isLoading = false
        conversationHistory = []
        pendingConfirmation = nil
        declinedProposalKeys = []
        completedProposalKeys = []
        currentLanguageCode = languageCode

        if let prompt = GeminiService.configurationPromptIfNeeded() {
            messages = [ChatMessage(role: .assistant, text: prompt.text)]
            return
        }

        let isZh = languageCode == "zh"
        let typingID = UUID()
        messages = [ChatMessage(id: typingID, role: .assistant, text: "", isTyping: true)]
        isLoading = true

        var reminder: String? = nil
        var dynamicSuggestions: [String] = []
        do {
            let result = try await GeminiService.generateScanLogStarterReminder(
                sections: sections,
                profile: profile,
                healthHistory: HealthMemoryStore.shared.formattedHistoryMultiTimeframe(),
                language: languageCode
            )
            reminder = result.reminder
            dynamicSuggestions = result.suggestions
        } catch {
            reminder = nil
        }

        messages = [sessionWelcomeMessage(profile: profile, isZh: isZh, reminder: reminder, dynamicSuggestions: dynamicSuggestions)]
        isLoading = false
    }

    // MARK: - Send

    func send(text: String, image: UIImage?, sections: [HealthSection],
              profile: UserProfile?,
              onDashboardAction: @escaping () -> Void,
              onContextSave: @escaping (String) -> Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty || image != nil, !isLoading else { return }

        chatInput = ""
        pendingImage = nil

        // Add user message
        messages.append(ChatMessage(role: .user, text: trimmed, image: image))

        if let prompt = GeminiService.configurationPromptIfNeeded() {
            messages.append(ChatMessage(role: .assistant, text: prompt.text))
            return
        }

        if let pendingReply = resolvePendingConfirmationReply(userText: trimmed, image: image) {
            switch pendingReply {
            case .cancel(let pending):
                rememberDeclinedProposals(for: pending)
                let reply = cancellationMessage(for: pending)
                messages.append(reply)
                appendConversationTurn(ConversationTurn(role: "user", text: historyText(for: trimmed, image: image)))
                appendConversationTurn(ConversationTurn(role: "model", text: reply.text))
                return

            case .confirm(let pending):
                let typingID = UUID()
                messages.append(ChatMessage(id: typingID, role: .assistant, text: "", isTyping: true))

                Task {
                    isLoading = true
                    let didChangeDashboard = pending.dashboardAction.map { performAction($0, onContextSave: onContextSave) } ?? false
                    if didChangeDashboard {
                        rememberCompletedDashboardAction(pending.dashboardAction)
                        onDashboardAction()
                    }
                    let didChangeContext = pending.contextUpdate.map { onContextSave($0.proposedText) } ?? false
                    if didChangeContext {
                        rememberCompletedContextUpdate(pending.contextUpdate)
                    }

                    let responseMessage = await confirmationResultMessage(
                        for: pending,
                        didChangeDashboard: didChangeDashboard,
                        didChangeContext: didChangeContext,
                        sections: sections,
                        profile: profile
                    )

                    if let idx = messages.firstIndex(where: { $0.id == typingID }) {
                        messages[idx] = responseMessage
                    }
                    appendConversationTurn(ConversationTurn(role: "user", text: historyText(for: trimmed, image: image)))
                    appendConversationTurn(ConversationTurn(role: "model", text: responseMessage.text))
                    isLoading = false
                }
                return
            }
        }

        let typingID = UUID()
        messages.append(ChatMessage(id: typingID, role: .assistant, text: "", isTyping: true))

        Task {
            isLoading = true
            let history  = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()
            let todayLog = formattedTodayActionLog()
            let outgoingHistory = preparedConversationHistory()
            do {
                let result = try await GeminiService.healthAssistantChat(
                    message: trimmed,
                    image: image,
                    sections: sections,
                    profile: profile,
                    healthHistory: history,
                    todayLog: todayLog,
                    conversationHistory: outgoingHistory
                )

                let effectiveAction = dashboardAction(from: result.action)
                let inferredContextItems = inferredContextItems(from: result, userMessage: trimmed)
                let rawContextDecision = await personalContextDecision(
                    proposedItems: inferredContextItems,
                    currentMessage: trimmed,
                    existingContext: profile?.userContext ?? "",
                    conversationHistory: outgoingHistory,
                    userName: profile?.name
                )
                let (contextDecision, contextSuppressionNote) = suppressedContextDecision(
                    rawContextDecision,
                    currentMessage: trimmed
                )
                let responseMessage: ChatMessage
                pendingConfirmation = nil

                let enrichedDashboardAction = await enrichedAction(from: effectiveAction, message: trimmed, image: image)
                let (candidateAction, dashboardSuppressionNote) = suppressedDashboardAction(
                    enrichedDashboardAction,
                    currentMessage: trimmed
                )
                let suppressDashboardProposal = dashboardSuppressionNote != nil
                let suppressContextProposal = contextSuppressionNote != nil
                    || shouldSuppressResidualContextProposalText(
                        currentMessage: trimmed,
                        contextDecision: contextDecision
                    )
                let passiveContextMeta = passiveContextMetaText(
                    currentMessage: trimmed,
                    contextDecision: contextDecision,
                    suppressionNote: contextSuppressionNote
                )
                let defaultSuggestions = filteredSuggestions(
                    result.suggestions,
                    suppressDashboardProposal: suppressDashboardProposal,
                    suppressContextProposal: suppressContextProposal
                )

                if case .question(let text, let suggestions) = contextDecision {
                    responseMessage = ChatMessage(
                        id: typingID,
                        role: .assistant,
                        text: mergedAssistantText(
                            primary: text,
                            secondaryMeta: combinedPlainText(primary: passiveContextMeta, secondary: dashboardSuppressionNote)
                        ) ?? text,
                        suggestions: filteredSuggestions(
                            suggestions,
                            suppressDashboardProposal: suppressDashboardProposal,
                            suppressContextProposal: suppressContextProposal
                        )
                    )
                } else if let action = candidateAction {
                    switch await dashboardDecision(
                        for: action,
                        currentMessage: trimmed,
                        sections: sections,
                        todayLog: todayLog,
                        conversationHistory: outgoingHistory,
                        assistantDraft: result.text,
                        userName: profile?.name
                    ) {
                    case .askConfirmation(let proposedAction, let preface):
                        let pending = PendingConfirmation(
                            dashboardAction: proposedAction,
                            contextUpdate: contextProposal(from: contextDecision)
                        )
                        pendingConfirmation = pending
                        responseMessage = confirmationPromptMessage(
                            for: pending,
                            preface: combinedConfirmationPreface(
                                dashboardPreface: preface,
                                contextPreface: contextPreface(from: contextDecision),
                                contextInfo: combinedPlainText(primary: passiveContextMeta, secondary: dashboardSuppressionNote)
                            )
                        )

                    case .askQuestion(let text, let suggestions):
                        responseMessage = ChatMessage(
                            id: typingID,
                            role: .assistant,
                            text: mergedAssistantText(
                                primary: text,
                                secondaryMeta: combinedPlainText(primary: passiveContextMeta, secondary: dashboardSuppressionNote)
                            ) ?? text,
                            suggestions: filteredSuggestions(
                                suggestions,
                                suppressDashboardProposal: suppressDashboardProposal,
                                suppressContextProposal: suppressContextProposal
                            )
                        )

                    case .applyNow(let approvedAction):
                        let didChangeDashboard = performAction(approvedAction, onContextSave: onContextSave)
                        if didChangeDashboard {
                            rememberCompletedDashboardAction(approvedAction)
                            onDashboardAction()
                        }

                        let dashboardMessage = await dashboardResultMessage(
                            for: approvedAction,
                            didApply: didChangeDashboard,
                            sections: sections,
                            profile: profile,
                            conversationHistory: outgoingHistory
                        )

                        if let contextUpdate = contextProposal(from: contextDecision) {
                            let pending = PendingConfirmation(dashboardAction: nil, contextUpdate: contextUpdate)
                            pendingConfirmation = pending
                            responseMessage = confirmationPromptMessage(
                                for: pending,
                                preface: combinedPlainText(
                                    primary: dashboardMessage.text,
                                    secondary: contextPreface(from: contextDecision)
                                )
                            )
                        } else {
                            let mergedText = mergedAssistantText(
                                primary: dashboardMessage.text,
                                secondaryMeta: combinedPlainText(primary: passiveContextMeta, secondary: dashboardSuppressionNote)
                            ) ?? dashboardMessage.text
                            responseMessage = ChatMessage(
                                id: typingID,
                                role: .assistant,
                                text: mergedText,
                                suggestions: filteredSuggestions(
                                    dashboardMessage.suggestions,
                                    suppressDashboardProposal: suppressDashboardProposal,
                                    suppressContextProposal: suppressContextProposal
                                )
                            )
                        }
                    }
                } else {
                    switch contextDecision {
                    case .proposal(let contextUpdate, let preface):
                        let pending = PendingConfirmation(dashboardAction: nil, contextUpdate: contextUpdate)
                        pendingConfirmation = pending
                        responseMessage = confirmationPromptMessage(for: pending, preface: preface)

                    case .noChange(let note, let suggestions):
                        let sanitizedText = sanitizedAssistantDraft(
                            result.text,
                            userMessage: trimmed,
                            suggestions: result.suggestions,
                            suppressDashboardProposal: suppressDashboardProposal,
                            suppressContextProposal: suppressContextProposal
                        )
                        responseMessage = ChatMessage(
                            id: typingID,
                            role: .assistant,
                            text: mergedAssistantText(
                                primary: sanitizedText,
                                secondaryMeta: combinedPlainText(primary: passiveContextMeta ?? note, secondary: dashboardSuppressionNote)
                            ) ?? sanitizedText,
                            suggestions: filteredSuggestions(
                                suggestions.isEmpty ? result.suggestions : suggestions,
                                suppressDashboardProposal: suppressDashboardProposal,
                                suppressContextProposal: suppressContextProposal
                            )
                        )

                    case .question(let text, let suggestions):
                        responseMessage = ChatMessage(
                            id: typingID,
                            role: .assistant,
                            text: mergedAssistantText(
                                primary: text,
                                secondaryMeta: combinedPlainText(primary: passiveContextMeta, secondary: dashboardSuppressionNote)
                            ) ?? text,
                            suggestions: filteredSuggestions(
                                suggestions,
                                suppressDashboardProposal: suppressDashboardProposal,
                                suppressContextProposal: suppressContextProposal
                            )
                        )

                    case nil:
                        let sanitizedText = sanitizedAssistantDraft(
                            result.text,
                            userMessage: trimmed,
                            suggestions: result.suggestions,
                            suppressDashboardProposal: suppressDashboardProposal,
                            suppressContextProposal: suppressContextProposal
                        )
                        responseMessage = ChatMessage(
                            id: typingID,
                            role: .assistant,
                            text: mergedAssistantText(
                                primary: sanitizedText,
                                secondaryMeta: combinedPlainText(primary: passiveContextMeta, secondary: dashboardSuppressionNote)
                            ) ?? sanitizedText,
                            suggestions: defaultSuggestions
                        )
                    }
                }

                let displayMessage = await finalizedAssistantMessage(responseMessage)
                if let idx = messages.firstIndex(where: { $0.id == typingID }) {
                    messages[idx] = displayMessage
                }
                appendConversationTurn(ConversationTurn(role: "user", text: historyText(for: trimmed, image: image)))
                appendConversationTurn(ConversationTurn(role: "model", text: displayMessage.text))

            } catch {
                if let idx = messages.firstIndex(where: { $0.id == typingID }) {
                    messages[idx] = ChatMessage(id: typingID, role: .assistant,
                                                text: "Sorry, something went wrong. Please try again.")
                }
            }
            isLoading = false
        }
    }

    // MARK: - Actions

    private enum PendingDashboardResolution {
        case proposal(ChatLogAction, preface: String?)
        case question(text: String, suggestions: [String])
    }

    private struct PendingContextUpdate {
        let existingText: String
        let proposedText: String
    }

    private struct PendingConfirmation {
        let dashboardAction: ChatLogAction?
        let contextUpdate: PendingContextUpdate?

        var hasDashboardAction: Bool { dashboardAction != nil }
        var hasContextUpdate: Bool { contextUpdate != nil }
    }

    private enum PendingConfirmationReply {
        case confirm(PendingConfirmation)
        case cancel(PendingConfirmation)
    }

    private enum DashboardApplyDecision {
        case askConfirmation(ChatLogAction, preface: String?)
        case askQuestion(String, suggestions: [String])
        case applyNow(ChatLogAction)
    }

    private enum PersonalContextDecision {
        case proposal(PendingContextUpdate, preface: String?)
        case question(String, suggestions: [String])
        case noChange(String?, suggestions: [String])
    }

    private enum ProposalSuppressionReason {
        case declined
        case alreadyHandled
    }

    private func requiresDashboardConfirmation(for action: ChatLogAction) -> Bool {
        switch action {
        case .log, .delete, .update, .refine:
            return true
        case .saveUserContext:
            return false
        }
    }

    private func resolvePendingConfirmationReply(userText: String, image: UIImage?) -> PendingConfirmationReply? {
        guard let pendingConfirmation else { return nil }

        if image != nil {
            self.pendingConfirmation = nil
            return nil
        }

        if isConfirmationReply(userText) {
            self.pendingConfirmation = nil
            return .confirm(pendingConfirmation)
        }

        if isCancellationReply(userText) {
            self.pendingConfirmation = nil
            return .cancel(pendingConfirmation)
        }

        return nil
    }

    private func shouldApplyImmediately(_ action: ChatLogAction, userText: String) -> Bool {
        switch action {
        case .log, .refine:
            return isExplicitLogAuthorization(userText)
        case .delete, .update, .saveUserContext:
            return false
        }
    }

    private func rememberDeclinedProposals(for pending: PendingConfirmation) {
        proposalKeys(for: pending).forEach { key in
            declinedProposalKeys.insert(key)
            completedProposalKeys.remove(key)
        }
    }

    private func rememberCompletedDashboardAction(_ action: ChatLogAction?) {
        guard let key = proposalKey(for: action) else { return }
        completedProposalKeys.insert(key)
        declinedProposalKeys.remove(key)
    }

    private func rememberCompletedContextUpdate(_ update: PendingContextUpdate?) {
        guard let key = proposalKey(for: update) else { return }
        completedProposalKeys.insert(key)
        declinedProposalKeys.remove(key)
    }

    private func proposalKeys(for pending: PendingConfirmation) -> [String] {
        [proposalKey(for: pending.dashboardAction), proposalKey(for: pending.contextUpdate)].compactMap { $0 }
    }

    private func proposalKey(for action: ChatLogAction?) -> String? {
        guard let action else { return nil }

        func entrySignature(_ entry: CustomHealthEntry) -> String {
            [
                normalizedSearchText(entry.category),
                normalizedSearchText(entry.title),
                normalizedSearchText(entry.value),
                normalizedSearchText(entry.normalRange ?? "")
            ].joined(separator: "|")
        }

        switch action {
        case .log(let entries):
            let payload = entries.map(entrySignature(_:)).sorted().joined(separator: "||")
            return payload.isEmpty ? nil : "dashboard|log|\(payload)"
        case .delete(let entryRefs, let matchTitle):
            let refs = entryRefs.map { $0.uppercased() }.sorted().joined(separator: ",")
            let title = normalizedSearchText(matchTitle ?? "")
            return "dashboard|delete|\(refs)|\(title)"
        case .update(let entryRef, let matchTitle, let newValue):
            return "dashboard|update|\((entryRef ?? "").uppercased())|\(normalizedSearchText(matchTitle ?? ""))|\(normalizedSearchText(newValue))"
        case .refine(let entryRefs, let matchTitle, let entries):
            let refs = entryRefs.map { $0.uppercased() }.sorted().joined(separator: ",")
            let payload = entries.map(entrySignature(_:)).sorted().joined(separator: "||")
            return "dashboard|refine|\(refs)|\(normalizedSearchText(matchTitle ?? ""))|\(payload)"
        case .saveUserContext:
            return nil
        }
    }

    private func proposalKey(for update: PendingContextUpdate?) -> String? {
        guard let update else { return nil }
        let normalized = normalizedContextBlock(update.proposedText)
        guard !normalized.isEmpty else { return nil }
        return "context|\(normalizedContextKey(normalized))"
    }

    private func suppressedDashboardAction(
        _ action: ChatLogAction?,
        currentMessage: String
    ) -> (ChatLogAction?, String?) {
        guard let action, let key = proposalKey(for: action) else { return (action, nil) }

        if completedProposalKeys.contains(key) {
            return (nil, proposalSuppressionNote(forDashboard: true, reason: .alreadyHandled))
        }

        if declinedProposalKeys.contains(key), !isExplicitLogAuthorization(currentMessage) {
            return (nil, proposalSuppressionNote(forDashboard: true, reason: .declined))
        }

        return (action, nil)
    }

    private func suppressedContextDecision(
        _ decision: PersonalContextDecision?,
        currentMessage: String
    ) -> (PersonalContextDecision?, String?) {
        guard let decision else { return (nil, nil) }
        guard case .proposal(let update, let preface) = decision,
              let key = proposalKey(for: update)
        else { return (decision, nil) }

        if completedProposalKeys.contains(key) {
            return (.noChange(nil, suggestions: []), proposalSuppressionNote(forDashboard: false, reason: .alreadyHandled))
        }

        if declinedProposalKeys.contains(key), !isExplicitContextAuthorization(currentMessage) {
            return (.noChange(nil, suggestions: []), proposalSuppressionNote(forDashboard: false, reason: .declined))
        }

        return (.proposal(update, preface: preface), nil)
    }

    private func proposalSuppressionNote(forDashboard: Bool, reason: ProposalSuppressionReason) -> String {
        let isZh = currentLanguageCode == "zh"
        switch (forDashboard, reason) {
        case (true, .alreadyHandled):
            return isZh
                ? "这件事已经在今天的记录里了，我就不再重复询问你要不要再记一次。"
                : "This is already reflected in today's log, so I won't ask you to add it again."
        case (true, .declined):
            return isZh
                ? "你刚才已经说过先不记这条了，我先尊重这个决定；如果你改主意，再直接跟我说就好。"
                : "You already said not to log this for now, so I'll leave it alone unless you want to revisit it."
        case (false, .alreadyHandled):
            return isZh
                ? "这点背景已经在你的个人资料里了，我就不再重复问你要不要保存。"
                : "That point is already covered in your profile, so I won't ask you to save it again."
        case (false, .declined):
            return isZh
                ? "你刚才已经说过先不更新这条个人背景，我就先保持现状；如果你想记住它，再告诉我。"
                : "You already said not to update your profile with that for now, so I'll leave it unchanged unless you want it remembered later."
        }
    }

    private func dashboardDecision(
        for action: ChatLogAction,
        currentMessage: String,
        sections: [HealthSection],
        todayLog: String,
        conversationHistory: [ConversationTurn],
        assistantDraft: String,
        userName: String?
    ) async -> DashboardApplyDecision {
        let shouldApplyNow = shouldApplyImmediately(action, userText: currentMessage)

        if let polished = await polishedDashboardAction(
            from: action,
            currentMessage: currentMessage,
            sections: sections,
            todayLog: todayLog,
            conversationHistory: conversationHistory,
            userName: userName
        ) {
            switch polished {
            case .proposal(let proposedAction, let preface):
                let normalizedAction = normalizedProposalAction(proposedAction, sourceText: currentMessage)
                if shouldApplyNow {
                    return .applyNow(normalizedAction)
                }
                return .askConfirmation(
                    normalizedAction,
                    preface: mergedProposalPreface(
                        assistantDraft: assistantDraft,
                        polishedPreface: preface,
                        action: normalizedAction
                    )
                )

            case .question(let text, let suggestions):
                return .askQuestion(sanitizedAssistantDraft(text, userMessage: currentMessage, suggestions: suggestions), suggestions: suggestions)
            }
        }

        let normalizedAction = normalizedProposalAction(action, sourceText: currentMessage)
        if shouldApplyNow {
            return .applyNow(normalizedAction)
        }
        return .askConfirmation(
            normalizedAction,
            preface: mergedProposalPreface(
                assistantDraft: assistantDraft,
                polishedPreface: nil,
                action: normalizedAction
            )
        )
    }

    private func polishedDashboardAction(
        from action: ChatLogAction,
        currentMessage: String,
        sections: [HealthSection],
        todayLog: String,
        conversationHistory: [ConversationTurn],
        userName: String?
    ) async -> PendingDashboardResolution? {
        do {
            let result = try await GeminiService.polishTodayLogChange(
                currentMessage: currentMessage,
                todayLog: todayLog,
                sections: sections,
                conversationHistory: conversationHistory,
                proposedAction: action,
                userName: userName
            )

            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let polishedAction = result.action {
                return .proposal(polishedAction, preface: text.isEmpty ? nil : text)
            }
            guard !text.isEmpty else { return nil }
            return .question(text: text, suggestions: result.suggestions)
        } catch {
            return nil
        }
    }

    private func normalizedProposalAction(_ action: ChatLogAction, sourceText: String) -> ChatLogAction {
        switch action {
        case .log(let entries):
            return .log(sanitizedAIEntries(entries, sourceText: sourceText))
        case .refine(let entryRefs, let matchTitle, let entries):
            return .refine(
                entryRefs: entryRefs,
                matchTitle: matchTitle,
                entries: sanitizedAIEntries(entries, sourceText: sourceText)
            )
        default:
            return action
        }
    }

    private func sanitizedPreSavePreface(_ preface: String?, for action: ChatLogAction) -> String? {
        guard let raw = preface?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if containsPrematureSaveClaim(raw) {
            return nil
        }
        if containsDoubleConfirmationLanguage(raw) {
            return nil
        }
        return raw
    }

    private func sanitizedAssistantDraft(
        _ text: String,
        userMessage: String,
        suggestions: [String],
        suppressDashboardProposal: Bool = false,
        suppressContextProposal: Bool = false
    ) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }

        if suppressDashboardProposal || suppressContextProposal {
            trimmed = strippedProposalSections(
                from: trimmed,
                suppressDashboardProposal: suppressDashboardProposal,
                suppressContextProposal: suppressContextProposal
            )
        }
        guard !trimmed.isEmpty else { return trimmed }

        guard containsPrematureSaveClaim(trimmed),
              responseImpliesPendingLogDecision(trimmed, suggestions: suggestions) || isExplicitLogAuthorization(userMessage)
        else { return trimmed }

        let isZh = currentLanguageCode == "zh"
        return isZh
            ? "这件事我还没有正式写进今日记录。我可以先按你的描述整理好，再由你确认是否保存。"
            : "I haven't officially added this to today's log yet. I can clean it up into a log entry first, then you can confirm whether to save it."
    }

    private func strippedProposalSections(
        from text: String,
        suppressDashboardProposal: Bool,
        suppressContextProposal: Bool
    ) -> String {
        var markers: [(String, String.CompareOptions)] = []

        if suppressDashboardProposal {
            let dashboardMarkers: [(String, String.CompareOptions)] = [
                ("Here's what I'll log:", .caseInsensitive),
                ("Here’s what I’ll log:", .caseInsensitive),
                ("Here's what I'm adding:", .caseInsensitive),
                ("Here’s what I’m adding:", .caseInsensitive),
                ("Does this look right?", .caseInsensitive),
                ("Want me to log", .caseInsensitive),
                ("Do you want me to log", .caseInsensitive),
                ("Do you want me to save", .caseInsensitive),
                ("Should I log", .caseInsensitive),
                ("I can add this to today's log", .caseInsensitive),
                ("我准备记录以下内容：", []),
                ("我新增的内容：", []),
                ("这样记录可以吗？", []),
                ("要我帮你记", []),
                ("要不要我记录", []),
                ("需要我为你记录", [])
            ]
            markers.append(contentsOf: dashboardMarkers)
        }

        if suppressContextProposal {
            let contextMarkers: [(String, String.CompareOptions)] = [
                ("Should I remember", .caseInsensitive),
                ("Want me to remember", .caseInsensitive),
                ("Should I keep that in your profile", .caseInsensitive),
                ("Should I save that to your profile", .caseInsensitive),
                ("By the way, should I remember", .caseInsensitive),
                ("我也可以记进你的个人背景", []),
                ("要我把这点记到你的个人背景里吗", []),
                ("要不要我把这点记住", []),
                ("要我记到你的个人资料里吗", [])
            ]
            markers.append(contentsOf: contextMarkers)
        }

        var earliestRange: Range<String.Index>?
        for (marker, options) in markers {
            if let range = text.range(of: marker, options: options) {
                if let current = earliestRange {
                    if range.lowerBound < current.lowerBound {
                        earliestRange = range
                    }
                } else {
                    earliestRange = range
                }
            }
        }

        guard let earliestRange else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return String(text[..<earliestRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func dashboardAction(from action: ChatLogAction?) -> ChatLogAction? {
        guard let action else { return nil }
        if case .saveUserContext = action {
            return nil
        }
        return action
    }

    private func inferredContextItems(from result: HealthChatResult, userMessage: String) -> [String] {
        var items = result.contextSaves
        if case .saveUserContext(let text)? = result.action {
            items.append(text)
        }

        var seen = Set<String>()
        var unique: [String] = []

        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard isUsefulPersonalContextItem(trimmed, userMessage: userMessage) else { continue }
            let key = normalizedContextKey(trimmed)
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            unique.append(trimmed)
        }

        return unique
    }

    private func isUsefulPersonalContextItem(_ item: String, userMessage: String) -> Bool {
        let normalizedItem = normalizedContextKey(item)
        guard !normalizedItem.isEmpty else { return false }

        let hardRejectPhrases = [
            "proactive about hydration",
            "cares about hydration",
            "mindful about hydration",
            "asks about hydration",
            "health conscious",
            "cares about health",
            "asks good health questions",
            "engaged in the conversation",
            "thoughtful about logging",
            "wants to drink more water right now",
            "很重视补水",
            "关心补水",
            "现在想多喝水",
            "很关注健康",
            "很会提问",
            "很投入这次对话"
        ]
        if hardRejectPhrases.contains(where: { normalizedItem.contains($0) }) {
            return false
        }

        let genericTraitSignals = [
            "user is proactive",
            "user is mindful",
            "user cares about",
            "user is interested in",
            "user asks about",
            "user wants to know",
            "user is curious about",
            "user thinks about",
            "user is thoughtful",
            "user is engaged"
        ]
        let behavioralPatternSignals = [
            "pattern", "trigger", "tends to", "linked to", "associated with",
            "correlates with", "worsens", "improves", "contributes to", "predicts",
            "模式", "触发", "往往", "容易", "导致", "加重", "改善", "相关", "关联"
        ]
        let preferenceStyleSignals = [
            "preference", "prefers", "likes", "enjoys", "favors",
            "diet preference", "food preference", "restriction", "avoid",
            "low purine", "low-purine", "light meals", "mild food",
            "偏好", "喜欢", "更喜欢", "爱吃", "饮食偏好", "忌口", "低嘌呤", "清淡"
        ]
        let behavioralOutcomeSignals = [
            "stress", "sleep", "energy", "mood", "anxiety", "recovery",
            "fatigue", "burnout", "crash", "focus", "appetite", "digestion",
            "压力", "睡眠", "精力", "情绪", "焦虑", "恢复", "疲劳", "专注", "食欲", "消化"
        ]
        let durableAnchorSignals = [
            "occupation", "role", "work pattern", "routine", "preference", "goal",
            "diagnosis", "condition", "chronic", "allergy", "contraindication",
            "medication", "takes ", "daily", "regularly", "caregiver", "procedure",
            "history", "teacher", "lecturer", "professor", "tutor", "student",
            "manager", "parent", "mother", "father", "pregnan", "vegan", "vegetarian",
            "pattern", "trigger",
            "职业", "角色", "工作模式", "习惯", "偏好", "目标", "诊断", "情况", "慢性",
            "过敏", "禁忌", "药物", "每天", "规律", "照护", "手术", "病史", "老师",
            "教授", "学生", "经理", "父母", "怀孕", "素食", "模式", "触发"
        ]
        let looksLikeBehavioralPattern =
            behavioralPatternSignals.contains(where: { normalizedItem.contains($0) })
            && behavioralOutcomeSignals.contains(where: { normalizedItem.contains($0) })
        let looksLikePreferenceMemory = preferenceStyleSignals.contains(where: { normalizedItem.contains($0) })

        if genericTraitSignals.contains(where: { normalizedItem.contains($0) })
            && !durableAnchorSignals.contains(where: { normalizedItem.contains($0) }) {
            return false
        }

        let normalizedMessage = normalizedContextKey(userMessage)
        let questionLikeSignals = [" do we ", " should i ", " should we ", " can i ", " can we ", " need to ", " want to know "]
        let isQuestionLikeMessage =
            userMessage.contains("?")
            || userMessage.contains("？")
            || questionLikeSignals.contains(where: { normalizedMessage.contains($0.trimmingCharacters(in: .whitespaces)) })
        if isQuestionLikeMessage {
            if looksLikePreferenceMemory
                && !messageStatesStablePreferenceOrRestriction(userMessage)
                && !isExplicitContextAuthorization(userMessage) {
                return false
            }
            if !durableAnchorSignals.contains(where: { normalizedItem.contains($0) }) && !looksLikeBehavioralPattern {
                return false
            }
        }

        let lowValueMomentSignals = [
            "hydration", "drink water", "logging", "today", "right now", "this conversation"
        ]
        if lowValueMomentSignals.contains(where: { normalizedItem.contains($0) })
            && !durableAnchorSignals.contains(where: { normalizedItem.contains($0) })
            && !looksLikeBehavioralPattern {
            return false
        }

        return true
    }

    private func messageStatesStablePreferenceOrRestriction(_ text: String) -> Bool {
        let normalized = normalizedContextKey(text)
        let englishSignals = [
            "i prefer", "i usually", "i always", "i avoid", "i cant eat", "i cannot eat",
            "i need", "i should avoid", "i am following", "im following",
            "my diet is", "i stick to", "i only eat", "i dont eat", "i do not eat"
        ]
        if englishSignals.contains(where: { normalized.contains($0.replacingOccurrences(of: " ", with: "")) }) {
            return true
        }

        let chineseSignals = [
            "我偏好", "我比较喜欢", "我平时", "我一直", "我通常", "我习惯",
            "我不能吃", "我不吃", "我需要", "我在遵循", "我要低嘌呤", "我得低嘌呤",
            "我忌口", "我饮食上", "我平常都吃得清淡"
        ]
        return chineseSignals.contains(where: { text.contains($0) })
    }

    private func normalizedContextKey(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func normalizedContextBlock(_ text: String) -> String {
        var seen = Set<String>()
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { line in
                let key = normalizedContextKey(line)
                guard !key.isEmpty, !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }

        return lines.joined(separator: "\n")
    }

    private func personalContextDecision(
        proposedItems: [String],
        currentMessage: String,
        existingContext: String,
        conversationHistory: [ConversationTurn],
        userName: String?
    ) async -> PersonalContextDecision? {
        guard !proposedItems.isEmpty else { return nil }

        do {
            let result = try await GeminiService.polishPersonalContextUpdate(
                currentMessage: currentMessage,
                existingContext: existingContext,
                conversationHistory: conversationHistory,
                proposedContextItems: proposedItems,
                userName: userName
            )

            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch result.status {
            case .proposal:
                guard let contextText = result.contextText else {
                    return text.isEmpty ? nil : .question(text, suggestions: result.suggestions)
                }

                let normalizedExisting = normalizedContextBlock(existingContext)
                let normalizedProposed = normalizedContextBlock(contextText)
                if normalizedProposed.isEmpty || normalizedProposed == normalizedExisting {
                    return .noChange(text.isEmpty ? nil : text, suggestions: result.suggestions)
                }

                return .proposal(
                    PendingContextUpdate(
                        existingText: existingContext,
                        proposedText: contextText
                    ),
                    preface: text.isEmpty ? nil : text
                )

            case .question:
                guard !text.isEmpty else { return nil }
                return .question(text, suggestions: result.suggestions)

            case .noChange:
                return .noChange(text.isEmpty ? nil : text, suggestions: result.suggestions)
            }
        } catch {
            return nil
        }
    }

    private func contextProposal(from decision: PersonalContextDecision?) -> PendingContextUpdate? {
        if case .proposal(let update, _) = decision {
            return update
        }
        return nil
    }

    private func contextPreface(from decision: PersonalContextDecision?) -> String? {
        if case .proposal(_, let preface) = decision {
            return preface
        }
        return nil
    }

    private func contextInfoText(from decision: PersonalContextDecision?) -> String? {
        if case .noChange(let text, _) = decision {
            return text
        }
        return nil
    }

    private func combinedPlainText(primary: String?, secondary: String?) -> String? {
        let text = [primary, secondary]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        return text.isEmpty ? nil : text
    }

    private func mergedAssistantText(primary: String?, secondaryMeta: String?) -> String? {
        let trimmedPrimary = primary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecondary = secondaryMeta?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let trimmedPrimary, !trimmedPrimary.isEmpty else { return trimmedSecondary }
        guard let trimmedSecondary, !trimmedSecondary.isEmpty else { return trimmedPrimary }

        if shouldPreservePrimaryTone(trimmedPrimary) {
            return trimmedPrimary
        }

        return combinedPlainText(primary: trimmedPrimary, secondary: trimmedSecondary)
    }

    private func shouldPreservePrimaryTone(_ text: String) -> Bool {
        let sentenceCount = text.split(whereSeparator: { ".!?。！？\n".contains($0) }).count
        return text.count >= 120 || sentenceCount >= 3 || text.contains("\n")
    }

    private func combinedConfirmationPreface(
        dashboardPreface: String?,
        contextPreface: String?,
        contextInfo: String?
    ) -> String? {
        combinedPlainText(primary: combinedPlainText(primary: contextInfo, secondary: dashboardPreface), secondary: contextPreface)
    }

    private func mergedProposalPreface(
        assistantDraft: String,
        polishedPreface: String?,
        action: ChatLogAction
    ) -> String? {
        let proposalText = [polishedPreface, assistantDraft]
            .compactMap { sanitizedPreSavePreface($0, for: action) }
            .first

        let leadText = strippedProposalSections(
            from: assistantDraft.trimmingCharacters(in: .whitespacesAndNewlines),
            suppressDashboardProposal: true,
            suppressContextProposal: false
        )
        if let proposalText {
            return proposalText
        }
        return leadText.isEmpty ? nil : leadText
    }

    private func containsPrematureSaveClaim(_ text: String) -> Bool {
        let lower = text.lowercased()
        let englishSignals = [
            "i already recorded", "i've already recorded", "ive already recorded",
            "i recorded", "i've recorded", "ive recorded",
            "i already logged", "i've already logged", "ive already logged",
            "i logged", "i've logged", "ive logged",
            "i already saved", "i've already saved", "ive already saved",
            "i saved", "i've saved", "ive saved",
            "i added it to today's log", "i've added it to today's log", "ive added it to today's log",
            "i updated today's log", "i've updated today's log", "ive updated today's log"
        ]
        if englishSignals.contains(where: { lower.contains($0) }) {
            return true
        }

        let chineseSignals = [
            "我已记录", "我已经记录", "我已为你记录", "我已经为你记录",
            "我已记下", "我已经记下", "已记录下", "已经记录下",
            "我已经更新今日记录", "我已更新今日记录", "已成功更新记录",
            "我已经帮你记", "我已帮你记"
        ]
        return chineseSignals.contains(where: { text.contains($0) })
    }

    private func responseImpliesPendingLogDecision(_ text: String, suggestions: [String]) -> Bool {
        let lower = text.lowercased()
        let englishSignals = [
            "want me to log", "want me to record", "want me to save",
            "should i log", "should i record", "do you want me to log",
            "do you want me to record", "do you want me to save"
        ]
        if englishSignals.contains(where: { lower.contains($0) }) {
            return true
        }

        let chineseSignals = [
            "要我记录", "要我帮你记录", "需要我为你记录", "要我现在记",
            "要不要我记下来", "你要我记录", "你要我帮你记录"
        ]
        if chineseSignals.contains(where: { text.contains($0) }) {
            return true
        }

        return suggestions.contains(where: { isExplicitLogAuthorization($0) })
    }

    private func containsDoubleConfirmationLanguage(_ text: String) -> Bool {
        let lower = text.lowercased()
        let englishSignals = [
            "want me to save it", "want me to record it", "want me to log it",
            "do you want me to save it", "do you want me to record it",
            "confirm this update", "confirm this save"
        ]
        if englishSignals.contains(where: { lower.contains($0) }) {
            return true
        }

        let chineseSignals = [
            "要我保存", "要我记录", "要我帮你保存", "还要确认", "确认这次更新"
        ]
        return chineseSignals.contains(where: { text.contains($0) })
    }

    private func isExplicitLogAuthorization(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("?"), !trimmed.contains("？") else { return false }

        let normalized = normalizedReply(trimmed)
        let englishSignals = [
            "log", "record", "save", "add", "track",
            "log this", "record this", "save this", "add this",
            "log it", "record it", "save it", "add it",
            "please log", "please record", "please save", "please add",
            "help me log", "help me record", "help me save",
            "yes log", "yes record", "yes save", "yes add"
        ]
        if englishSignals.contains(where: {
            normalized == $0 || normalized.hasPrefix($0 + " ") || normalized.contains(" " + $0 + " ") || normalized.hasSuffix(" " + $0)
        }) {
            return true
        }

        let chineseSignals = [
            "记录", "记下", "保存", "加到记录", "帮我记录", "请记录",
            "帮我记下", "请帮我记录", "是的帮我记录", "记进去", "存一下"
        ]
        return chineseSignals.contains(where: { trimmed.contains($0) })
    }

    private func isExplicitContextAuthorization(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("?"), !trimmed.contains("？") else { return false }

        let normalized = normalizedReply(trimmed)
        let englishSignals = [
            "remember", "remember this", "remember that", "save this to my profile",
            "add this to my profile", "keep this in mind", "note this in my profile",
            "save this to my personal context", "remember this about me"
        ]
        if englishSignals.contains(where: {
            normalized == $0 || normalized.hasPrefix($0 + " ") || normalized.contains(" " + $0 + " ") || normalized.hasSuffix(" " + $0)
        }) {
            return true
        }

        let chineseSignals = [
            "记住", "记下来", "记到个人背景", "记到个人资料", "存到个人背景",
            "存到个人资料", "加到个人背景", "加到个人资料", "以后记得"
        ]
        return chineseSignals.contains(where: { trimmed.contains($0) })
    }

    private func filteredSuggestions(
        _ suggestions: [String],
        suppressDashboardProposal: Bool,
        suppressContextProposal: Bool
    ) -> [String] {
        suggestions.filter { suggestion in
            if suppressDashboardProposal, isExplicitLogAuthorization(suggestion) {
                return false
            }
            if suppressContextProposal, isExplicitContextAuthorization(suggestion) {
                return false
            }
            return true
        }
    }

    private func shouldSuppressResidualContextProposalText(
        currentMessage: String,
        contextDecision: PersonalContextDecision?
    ) -> Bool {
        if isExplicitContextAuthorization(currentMessage) {
            return false
        }

        if case .proposal = contextDecision {
            return false
        }
        if case .question = contextDecision {
            return false
        }
        return true
    }

    private func passiveContextMetaText(
        currentMessage: String,
        contextDecision: PersonalContextDecision?,
        suppressionNote: String?
    ) -> String? {
        guard isExplicitContextAuthorization(currentMessage) else { return nil }
        return combinedPlainText(primary: contextInfoText(from: contextDecision), secondary: suppressionNote)
    }

    private func performAction(_ action: ChatLogAction, onContextSave: (String) -> Bool) -> Bool {
        let today = todayEntriesForAssistant()
        let refMap = todayEntryRefMap(entries: today)

        switch action {
        case .log(let entries):
            return insertEntries(entries)

        case .delete(let entryRefs, let matchTitle):
            var idsToRemove = resolvedEntryIDs(entryRefs: entryRefs, matchTitle: matchTitle, in: today, refMap: refMap)
            idsToRemove = expandedGroupEntryIDs(for: idsToRemove, in: today)
            guard !idsToRemove.isEmpty else { return false }
            idsToRemove.forEach { CustomHealthStore.shared.remove(id: $0) }
            return true

        case .update(let entryRef, let matchTitle, let newValue):
            let match: CustomHealthEntry?
            if let entryRef, let id = refMap[entryRef.uppercased()] {
                match = today.first(where: { $0.id == id })
            } else if let matchTitle, let id = matchingEntryIDs(for: matchTitle, in: today).first {
                match = today.first(where: { $0.id == id })
            } else {
                match = nil
            }

            if var match {
                match.value = newValue
                CustomHealthStore.shared.update(match)
                return true
            }

            return false

        case .refine(let entryRefs, let matchTitle, let entries):
            var idsToReplace = resolvedEntryIDs(entryRefs: entryRefs, matchTitle: matchTitle, in: today, refMap: refMap)
            idsToReplace = expandedGroupEntryIDs(for: idsToReplace, in: today)
            guard !idsToReplace.isEmpty else { return false }

            let targetEntries = today.filter { idsToReplace.contains($0.id) }
            let anchorDate = targetEntries.map(\.date).min() ?? Date()
            let existingGroupIDs = Set(targetEntries.compactMap(\.groupID))
            let preferredGroupID = existingGroupIDs.count == 1 ? existingGroupIDs.first : nil

            if let appendOnlyEntries = appendOnlyEntries(from: entries, preserving: targetEntries) {
                let groupAnchor = preferredGroupID ?? targetEntries.sorted { $0.date < $1.date }.first?.id
                guard !appendOnlyEntries.isEmpty else { return true }
                return insertEntries(appendOnlyEntries, anchorDate: Date(), groupID: groupAnchor)
            }

            idsToReplace.forEach { CustomHealthStore.shared.remove(id: $0) }
            return insertEntries(entries, anchorDate: anchorDate, groupID: preferredGroupID)

        case .saveUserContext(let text):
            _ = onContextSave(text)
            return false
        }
    }

    private func resolvedEntryIDs(
        entryRefs: [String],
        matchTitle: String?,
        in entries: [CustomHealthEntry],
        refMap: [String: UUID]
    ) -> Set<UUID> {
        var ids = Set(entryRefs.compactMap { refMap[$0.uppercased()] })
        if ids.isEmpty, let matchTitle {
            ids.formUnion(matchingEntryIDs(for: matchTitle, in: entries))
        }
        return ids
    }

    private func insertEntries(
        _ entries: [CustomHealthEntry],
        anchorDate: Date? = nil,
        groupID: UUID? = nil
    ) -> Bool {
        let today = todayEntriesForAssistant()
        let inheritedGroupID = inheritedGroupAnchor(for: entries, in: today)
        let effectiveGroupID = groupID ?? inheritedGroupID ?? (entries.count > 1 ? UUID() : nil)
        let baseDate = anchorDate ?? canonicalBaseDate(for: entries)
        var didInsert = false

        for (offset, original) in entries.enumerated() {
            let shiftedDate = entries.count > 1
                ? baseDate.addingTimeInterval(TimeInterval(offset))
                : (anchorDate ?? original.date)
            var entry = CustomHealthEntry(
                id: original.id,
                date: shiftedDate,
                groupID: original.groupID,
                category: original.category,
                title: original.title,
                value: original.value,
                notes: original.notes,
                source: original.source,
                normalRange: original.normalRange,
                parentTitle: original.parentTitle,
                nodeType: original.nodeType
            )
            if let effectiveGroupID { entry.groupID = effectiveGroupID }
            didInsert = CustomHealthStore.shared.add(entry) || didInsert
        }

        return didInsert
    }

    private func appendOnlyEntries(
        from replacementEntries: [CustomHealthEntry],
        preserving existingEntries: [CustomHealthEntry]
    ) -> [CustomHealthEntry]? {
        guard !existingEntries.isEmpty else { return nil }

        for existing in existingEntries {
            guard replacementEntries.contains(where: { storedEntryEquivalent($0, existing) }) else {
                return nil
            }
        }

        return replacementEntries.filter { candidate in
            !existingEntries.contains(where: { storedEntryEquivalent($0, candidate) })
        }
    }

    private func storedEntryEquivalent(_ lhs: CustomHealthEntry, _ rhs: CustomHealthEntry) -> Bool {
        sameSemanticEntry(lhs, rhs)
            && normalizedSearchText(lhs.value) == normalizedSearchText(rhs.value)
            && normalizedSearchText(lhs.normalRange ?? "") == normalizedSearchText(rhs.normalRange ?? "")
            && normalizedSearchText(lhs.notes ?? "") == normalizedSearchText(rhs.notes ?? "")
    }

    private func inheritedGroupAnchor(
        for entries: [CustomHealthEntry],
        in today: [CustomHealthEntry]
    ) -> UUID? {
        let anchors = Set(entries.compactMap { inheritedGroupAnchor(for: $0, in: today) })
        guard anchors.count == 1 else { return nil }
        return anchors.first
    }

    private func inheritedGroupAnchor(
        for entry: CustomHealthEntry,
        in today: [CustomHealthEntry]
    ) -> UUID? {
        guard let parentTitle = entry.parentTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !parentTitle.isEmpty else {
            return nil
        }

        return today
            .sorted { $0.date > $1.date }
            .first(where: { normalizedSearchText($0.title) == normalizedSearchText(parentTitle) })
            .map { $0.groupID ?? $0.id }
    }

    private func canonicalBaseDate(for entries: [CustomHealthEntry]) -> Date {
        entries.map(\.date).min() ?? Date()
    }

    // MARK: - Helpers

    func clearPendingImage() { pendingImage = nil }

    // MARK: - Quick Log

    func logQuickSuggestion(_ suggestion: QuickLogSuggestion, count: Int = 1, onDashboardAction: @escaping () -> Void) {
        // Log `count` servings with fresh UUIDs and spaced-out timestamps to bypass the 5-sec anti-spam filter
        let clampedCount = max(1, count)
        let now = Date()
        for serving in 0..<clampedCount {
            let newGroupID: UUID? = suggestion.entries.count > 1 ? UUID() : nil
            let baseOffset = TimeInterval(serving) * 6.0
            for (idx, e) in suggestion.entries.enumerated() {
                let entry = CustomHealthEntry(
                    id: UUID(),
                    date: now.addingTimeInterval(baseOffset + TimeInterval(idx) * 0.001),
                    groupID: newGroupID,
                    category: e.category,
                    title: e.title,
                    value: e.value,
                    notes: e.notes,
                    source: "quicklog",
                    normalRange: e.normalRange,
                    parentTitle: e.parentTitle,
                    nodeType: e.nodeType
                )
                CustomHealthStore.shared.add(entry)
            }
        }
        onDashboardAction()
        let isZh = (UserDefaults.standard.string(forKey: "appLanguage") ?? "en") == "zh"
        let valueStr = suggestion.entries.first?.value ?? ""
        let countSuffix = clampedCount > 1 ? " ×\(clampedCount)" : ""
        // Only append nutrition summary if it adds info beyond the value already shown
        let summaryLine: String = {
            let s = suggestion.nutritionSummary
            guard !s.isEmpty, s != valueStr else { return "" }
            return "\n\(s)"
        }()
        let confirmText = isZh
            ? "✅ 已快捷记录：\(suggestion.emoji) **\(suggestion.title)** \(valueStr)\(countSuffix)\(summaryLine)"
            : "✅ Quick logged: \(suggestion.emoji) **\(suggestion.title)** \(valueStr)\(countSuffix)\(summaryLine)"
        messages.append(ChatMessage(id: UUID(), role: .assistant, text: confirmText, suggestions: []))
    }

    private func sessionWelcomeMessage(profile: UserProfile?, isZh: Bool, reminder: String?, dynamicSuggestions: [String] = []) -> ChatMessage {
        let name = profile?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let aiName = AIPersonalityStore.shared.aiName
        let greeting = name.isEmpty
            ? (isZh ? "你好！我是\(aiName)。" : "Hey! I'm \(aiName).")
            : (isZh ? "你好，\(name)！我是\(aiName)。" : "Hey, \(name)! I'm \(aiName).")
        let trimmedReminder = normalizedWelcomeReminder(reminder)

        let text: String
        let suggestions: [String]

        if isZh {
            text = greeting
                + "\n\n把你今天在吃什么、喝什么、在做什么、感觉怎样、发生了什么都告诉我。我可以一边聊天一边帮你整理记录，比如食物、补剂、药物、课程、工作强度、运动、治疗、症状、情绪或其他重要事件。"
                + (trimmedReminder.isEmpty ? "" : "\n\n现在先提醒你一件事：\(trimmedReminder)")
            // Use AI-generated suggestions if available, otherwise fallback
            suggestions = dynamicSuggestions.isEmpty ? [
                "我正在上课",
                "我今天记了什么？",
                "记住：我想减脂"
            ] : dynamicSuggestions
        } else {
            text = greeting
                + "\n\nTell me what you're eating, drinking, doing, feeling, or dealing with today. I can chat through it with you and help turn it into a clean log — meals, supplements, medications, teaching, work stress, exercise, treatments, symptoms, mood, or other important events."
                + (trimmedReminder.isEmpty ? "" : "\n\nOne thing worth flagging right now: \(trimmedReminder)")
            // Use AI-generated suggestions if available, otherwise fallback
            suggestions = dynamicSuggestions.isEmpty ? [
                "I'm teaching a class now",
                "What did I log today?",
                "Remember that I want to lose weight"
            ] : dynamicSuggestions
        }

        return ChatMessage(role: .assistant, text: text, suggestions: suggestions)
    }

    private func normalizedWelcomeReminder(_ reminder: String?) -> String {
        let text = reminder?
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return "" }

        let sentence = text.components(separatedBy: "---").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
        let limit = currentLanguageCode == "zh" ? 60 : 100
        guard sentence.count > limit else { return sentence }
        let prefix = sentence.prefix(limit)
        return String(prefix).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private func confirmationPromptMessage(for pending: PendingConfirmation, preface: String? = nil) -> ChatMessage {
        if let dashboardAction = pending.dashboardAction, pending.contextUpdate == nil {
            return confirmationPromptMessage(for: dashboardAction, preface: preface)
        }

        let isZh = currentLanguageCode == "zh"
        let trimmedPreface = preface?.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedPreface?.isEmpty == false {
            return ChatMessage(
                role: .assistant,
                text: trimmedPreface ?? "",
                suggestions: isZh ? ["确认", "取消"] : ["Confirm", "Cancel"]
            )
        }

        var parts: [String] = []
        if pending.hasDashboardAction && pending.hasContextUpdate {
            parts.append(
                isZh
                    ? "我可以同时更新今天的记录和你的个人背景。你确认的话，我就一起保存。"
                    : "I can update today's log and your personal context together. If this looks right, I'll save both."
            )
        } else if pending.hasContextUpdate {
            parts.append(
                isZh
                    ? "我整理了一版更准确、不重复的个人背景记忆。你确认的话，我就按这个版本更新。"
                    : "I cleaned up your personal context into a more precise, non-duplicate version. If this looks right, I'll update it."
            )
        }

        if let dashboardAction = pending.dashboardAction {
            parts.append(dashboardActionSummary(for: dashboardAction, isZh: isZh))
        }

        if let contextUpdate = pending.contextUpdate {
            parts.append(contextConfirmationSummary(for: contextUpdate, isZh: isZh))
        }

        return ChatMessage(
            role: .assistant,
            text: parts.joined(separator: "\n\n"),
            suggestions: isZh ? ["确认", "取消"] : ["Confirm", "Cancel"]
        )
    }

    private func confirmationPromptMessage(for action: ChatLogAction, preface: String? = nil) -> ChatMessage {
        let isZh = currentLanguageCode == "zh"
        let trimmedPreface = preface?.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedPreface?.isEmpty == false {
            return ChatMessage(
                role: .assistant,
                text: trimmedPreface ?? "",
                suggestions: isZh ? ["确认", "取消"] : ["Confirm", "Cancel"]
            )
        }

        let summary = dashboardActionSummary(for: action, isZh: isZh)
        let fallbackLead: String
        switch action {
        case .log:
            fallbackLead = isZh ? "我可以这样写进今天的记录。你确认的话，我就帮你保存。" : "I can add it to today's log like this. If this looks right, I'll save it."
        case .delete:
            fallbackLead = isZh ? "我准备这样删掉相关记录，可以吗？" : "I can remove these related entries if you want."
        case .update:
            fallbackLead = isZh ? "我准备这样更新这条记录，可以吗？" : "I can update the log like this if you want."
        case .refine:
            fallbackLead = isZh ? "我把这条记录整理得更清楚了。你确认的话，我就按这个版本更新。" : "I cleaned this entry up into a clearer version. If this looks right, I'll update it."
        case .saveUserContext:
            fallbackLead = ""
        }

        let text = [fallbackLead, summary]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")

        return ChatMessage(
            role: .assistant,
            text: text,
            suggestions: isZh ? ["确认", "取消"] : ["Confirm", "Cancel"]
        )
    }

    private func contextConfirmationSummary(for update: PendingContextUpdate, isZh: Bool) -> String {
        let existingLines = contextLines(from: update.existingText)
        let proposedLines = contextLines(from: update.proposedText)
        let existingKeys = Set(existingLines.map(normalizedContextKey))
        let addedOrImproved = proposedLines.filter { !existingKeys.contains(normalizedContextKey($0)) }
        let displayLines = addedOrImproved.isEmpty ? proposedLines : addedOrImproved
        let bulletList = displayLines.map { "- \($0)" }.joined(separator: "\n")

        if addedOrImproved.isEmpty {
            return isZh
                ? "个人背景将整理为这个更清晰的版本：\n\(bulletList)"
                : "Personal context would be tightened into this cleaner version:\n\(bulletList)"
        }

        let cleanupNote = proposedLines.count != addedOrImproved.count
            ? (isZh ? "\n\n我也会顺手清理掉重叠或较旧的表述。" : "\n\nI’d also clean up overlapping or older wording.")
            : ""

        return isZh
            ? "个人背景更新：\n\(bulletList)\(cleanupNote)"
            : "Personal context update:\n\(bulletList)\(cleanupNote)"
    }

    private func contextLines(from text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { line in
                let key = normalizedContextKey(line)
                guard !key.isEmpty, !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }
    }

    private func dashboardConfirmationResultMessage(didApply: Bool) -> ChatMessage {
        let isZh = currentLanguageCode == "zh"
        let text = didApply
            ? (isZh ? "已确认。我已经更新今日记录。" : "Confirmed. I updated today's log.")
            : (isZh ? "我没能更新今日记录，因为没有找到匹配的项目。" : "I couldn't update today's log because I couldn't find a matching item.")
        let suggestions = isZh ? ["我今天记了什么？"] : ["What did I log today?"]
        return ChatMessage(role: .assistant, text: text, suggestions: didApply ? suggestions : [])
    }

    private func dashboardActionFailureMessage(for action: ChatLogAction) -> ChatMessage {
        let isZh = currentLanguageCode == "zh"
        switch action {
        case .log:
            return ChatMessage(
                role: .assistant,
                text: isZh
                    ? "我这次没有重复写入新记录，因为今日记录里已经有很接近的内容了。要不要我把你今天的记录列出来，我们一起确认是不是同一件事？"
                    : "I didn't add a duplicate this time because today's log already has something very close to it. Do you want me to show today's log so we can check whether it's the same item?",
                suggestions: isZh ? ["我今天记了什么？", "那就更新现有记录"] : ["What did I log today?", "Then update the existing entry"]
            )
        case .refine, .update:
            return ChatMessage(
                role: .assistant,
                text: isZh
                    ? "我还没更新成功，因为我暂时没找到足够明确的对应记录。你可以让我先列出今天的相关条目，我再帮你改。"
                    : "I haven't updated it yet because I couldn't match the right existing entry with enough confidence. I can list today's relevant items first, then help you edit the right one.",
                suggestions: isZh ? ["我今天记了什么？", "列出相关记录"] : ["What did I log today?", "Show related entries"]
            )
        case .delete:
            return ChatMessage(
                role: .assistant,
                text: isZh
                    ? "我还没删除任何内容，因为我没找到足够明确的匹配项目。你可以让我先列出今天的记录，我们再删对那一条。"
                    : "I haven't deleted anything yet because I couldn't find a confident match. I can list today's entries first so we delete the right one.",
                suggestions: isZh ? ["我今天记了什么？", "列出相关记录"] : ["What did I log today?", "Show related entries"]
            )
        case .saveUserContext:
            return ChatMessage(
                role: .assistant,
                text: isZh
                    ? "这条个人背景我这次没有新增保存，因为我这里已经记着很接近的信息了。"
                    : "I didn't add a new personal-context note this time because I already had something very close to that remembered."
            )
        }
    }

    private func dashboardPostConfirmationFallbackMessage(appliedAction: ChatLogAction, didApply: Bool) -> ChatMessage {
        guard didApply else { return dashboardActionFailureMessage(for: appliedAction) }
        let isZh = currentLanguageCode == "zh"
        let category = primaryCategory(for: appliedAction)

        let text: String
        let suggestions: [String]

        switch category {
        case "food", "water":
            text = isZh
                ? "已记录。我会继续把这件事放进你今天的整体状态里一起看。你接下来想继续补充今天吃喝了什么，还是想让我看看它和你今天的数据合不合拍？"
                : "Recorded. I'll keep it in context with the rest of your day. Do you want to keep logging what you've had, or do you want me to look at how it fits your numbers today?"
            suggestions = isZh
                ? ["我今天记了什么？", "这对我今天合适吗？", "提醒我补水"]
                : ["What did I log today?", "Does this fit my health today?", "Remind me to hydrate"]

        case "supplements", "medications", "injections", "wellness":
            text = isZh
                ? "已记录。我会把这条内容继续放进你今天的治疗和恢复背景里一起参考。你还想补充剂量、时间，还是继续记今天别的事情？"
                : "Recorded. I'll keep it in the context of today's treatment and recovery picture. Do you want to add timing or dosage detail, or keep logging what else happened today?"
            suggestions = isZh
                ? ["我今天记了什么？", "补充一下时间", "继续记录今天的事"]
                : ["What did I log today?", "Add timing detail", "Keep logging today's events"]

        default:
            text = isZh
                ? "已记录。我会把这件事放进你今天的节奏、状态和恢复背景里一起看。你想继续补充今天还发生了什么，还是让我先总结一下今天的记录？"
                : "Recorded. I'll keep it in the context of your energy, recovery, and the shape of today. Do you want to keep adding what else happened, or do you want me to summarise today's log first?"
            suggestions = isZh
                ? ["我今天记了什么？", "继续记录今天的事", "看看今天整体状态"]
                : ["What did I log today?", "Keep logging today's events", "Show me the bigger picture for today"]
        }

        return ChatMessage(role: .assistant, text: text, suggestions: suggestions)
    }

    private func dashboardPostConfirmationMessage(
        appliedAction: ChatLogAction,
        sections: [HealthSection],
        profile: UserProfile?,
        healthHistory: String,
        todayLog: String,
        conversationHistory: [ConversationTurn]
    ) async -> ChatMessage {
        do {
            let response = try await GeminiService.generatePostLogFollowUp(
                appliedAction: appliedAction,
                sections: sections,
                profile: profile,
                healthHistory: healthHistory,
                todayLog: todayLog,
                conversationHistory: conversationHistory
            )
            return ChatMessage(role: .assistant, text: response.text, suggestions: response.suggestions)
        } catch {
            return dashboardPostConfirmationFallbackMessage(appliedAction: appliedAction, didApply: true)
        }
    }

    private func dashboardResultMessage(
        for action: ChatLogAction,
        didApply: Bool,
        sections: [HealthSection],
        profile: UserProfile?,
        conversationHistory: [ConversationTurn]
    ) async -> ChatMessage {
        if didApply {
            return await dashboardPostConfirmationMessage(
                appliedAction: action,
                sections: sections,
                profile: profile,
                healthHistory: HealthMemoryStore.shared.formattedHistoryMultiTimeframe(),
                todayLog: formattedTodayActionLog(),
                conversationHistory: conversationHistory
            )
        }
        return dashboardActionFailureMessage(for: action)
    }

    private func confirmationResultMessage(
        for pending: PendingConfirmation,
        didChangeDashboard: Bool,
        didChangeContext: Bool,
        sections: [HealthSection],
        profile: UserProfile?
    ) async -> ChatMessage {
        if let dashboardAction = pending.dashboardAction {
            let baseMessage = await dashboardResultMessage(
                for: dashboardAction,
                didApply: didChangeDashboard,
                sections: sections,
                profile: profile,
                conversationHistory: preparedConversationHistory()
            )

            let mergedText = mergedAssistantText(
                primary: baseMessage.text,
                secondaryMeta: contextPostConfirmationNote(didApply: didChangeContext, hasPendingContext: pending.hasContextUpdate)
            ) ?? baseMessage.text

            return ChatMessage(role: .assistant, text: mergedText, suggestions: baseMessage.suggestions)
        }

        if pending.hasContextUpdate {
            return personalContextResultMessage(didApply: didChangeContext)
        }

        return ChatMessage(role: .assistant, text: "")
    }

    private func contextPostConfirmationNote(didApply: Bool, hasPendingContext: Bool) -> String? {
        guard hasPendingContext else { return nil }
        let isZh = currentLanguageCode == "zh"
        return didApply
            ? (isZh ? "我也已经更新了你的个人背景记忆。" : "I also updated your personal context.")
            : (isZh ? "你的个人背景这次没有改动，因为当前版本已经一致或没有新增内容。" : "I didn't change your personal context this time because the current version already matched or there wasn't anything new to add.")
    }

    private func personalContextResultMessage(didApply: Bool) -> ChatMessage {
        let isZh = currentLanguageCode == "zh"
        return ChatMessage(
            role: .assistant,
            text: didApply
                ? (isZh ? "已确认。我已经更新你的个人背景记忆。以后我会把这部分背景一起带进对话里。" : "Confirmed. I updated your personal context, and I'll carry that background forward in future chats.")
                : (isZh ? "我这次没有改动你的个人背景，因为当前版本已经和拟更新内容一致了。" : "I didn't change your personal context this time because it already matched the version we were considering."),
            suggestions: isZh
                ? ["你现在记得我什么？", "继续记录今天的事"]
                : ["What do you remember about me now?", "Keep logging today's events"]
        )
    }

    private func cancellationMessage(for pending: PendingConfirmation) -> ChatMessage {
        let isZh = currentLanguageCode == "zh"
        let text: String

        switch (pending.hasDashboardAction, pending.hasContextUpdate) {
        case (true, true):
            text = isZh ? "好，我没有更改今日记录，也没有更新你的个人背景。" : "Okay, I didn't change today's log or update your personal context."
        case (true, false):
            text = isZh ? "好，我没有更改今日记录。" : "Okay, I didn't change today's log."
        case (false, true):
            text = isZh ? "好，我没有更新你的个人背景。" : "Okay, I didn't update your personal context."
        case (false, false):
            text = isZh ? "好，这次我先不改。" : "Okay, I won't change anything this time."
        }

        return ChatMessage(role: .assistant, text: text)
    }

    private func dashboardCancellationMessage() -> ChatMessage {
        let isZh = currentLanguageCode == "zh"
        return ChatMessage(
            role: .assistant,
            text: isZh ? "好，我没有更改今日记录。" : "Okay, I didn't change today's log."
        )
    }

    private func dashboardActionSummary(for action: ChatLogAction, isZh: Bool) -> String {
        switch action {
        case .log(let entries):
            return entries
                .map { "- \($0.category): \($0.title) \($0.value)" }
                .joined(separator: "\n")

        case .delete(let entryRefs, let matchTitle):
            let today = todayEntriesForAssistant()
            let refMap = todayEntryRefMap(entries: today)
            var ids = resolvedEntryIDs(entryRefs: entryRefs, matchTitle: matchTitle, in: today, refMap: refMap)
            ids = expandedGroupEntryIDs(for: ids, in: today)
            let matches = today
                .filter { ids.contains($0.id) }
                .sorted { $0.date < $1.date }

            if !matches.isEmpty {
                return matches
                    .map { "- \($0.category): \($0.title) \($0.value)" }
                    .joined(separator: "\n")
            }
            if let matchTitle, !matchTitle.isEmpty {
                return "- \(matchTitle)"
            }
            return isZh ? "- 匹配的今日记录项目" : "- Matching item(s) from today's log"

        case .update(let entryRef, let matchTitle, let newValue):
            let today = todayEntriesForAssistant()
            let refMap = todayEntryRefMap(entries: today)
            let match: CustomHealthEntry?
            if let entryRef, let id = refMap[entryRef.uppercased()] {
                match = today.first(where: { $0.id == id })
            } else if let matchTitle, let id = matchingEntryIDs(for: matchTitle, in: today).first {
                match = today.first(where: { $0.id == id })
            } else {
                match = nil
            }

            if let match {
                return "- \(match.category): \(match.title) \(match.value) → \(newValue)"
            }
            if let matchTitle, !matchTitle.isEmpty {
                return "- \(matchTitle) → \(newValue)"
            }
            return "- \(newValue)"

        case .refine(let entryRefs, let matchTitle, let entries):
            let today = todayEntriesForAssistant()
            let refMap = todayEntryRefMap(entries: today)
            var ids = resolvedEntryIDs(entryRefs: entryRefs, matchTitle: matchTitle, in: today, refMap: refMap)
            ids = expandedGroupEntryIDs(for: ids, in: today)
            let currentSummary = today
                .filter { ids.contains($0.id) }
                .sorted { $0.date < $1.date }
                .map { "- \($0.category): \($0.title) \($0.value)" }
                .joined(separator: "\n")
            let replacementSummary = entries
                .map { "- \($0.category): \($0.title) \($0.value)" }
                .joined(separator: "\n")

            if isZh {
                return """
                当前：
                \(currentSummary.isEmpty ? "- 现有条目" : currentSummary)

                更新后：
                \(replacementSummary)
                """
            }

            return """
            Current:
            \(currentSummary.isEmpty ? "- Existing item" : currentSummary)

            Updated:
            \(replacementSummary)
            """

        case .saveUserContext:
            return ""
        }
    }

    private func isConfirmationReply(_ text: String) -> Bool {
        let normalized = normalizedReply(text)
        let confirmations = [
            "confirm", "yes", "ok", "okay", "sure", "go ahead", "do it", "apply", "save", "log it",
            "确认", "确定", "好的", "好", "可以", "行", "是", "保存", "记录"
        ]
        return confirmations.contains { normalized == $0 || normalized.hasPrefix($0 + " ") || normalized.contains(" " + $0 + " ") || normalized.hasSuffix(" " + $0) }
    }

    private func isCancellationReply(_ text: String) -> Bool {
        let normalized = normalizedReply(text)
        let cancellations = [
            "cancel", "no", "stop", "dont", "don't", "leave it", "skip", "not now",
            "取消", "不用", "不要", "先不要", "算了", "不"
        ]
        return cancellations.contains { normalized == $0 || normalized.hasPrefix($0 + " ") || normalized.contains(" " + $0 + " ") || normalized.hasSuffix(" " + $0) }
    }

    private func normalizedReply(_ text: String) -> String {
        let punctuation = CharacterSet.punctuationCharacters
            .union(.symbols)
            .subtracting(CharacterSet(charactersIn: "'"))
        return text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: punctuation)
            .joined()
    }

    private func preparedConversationHistory() -> [ConversationTurn] {
        return Array(conversationHistory.suffix(maxConversationTurns))
    }

    private func enrichedAction(from action: ChatLogAction?, message: String, image: UIImage?) async -> ChatLogAction? {
        switch action {
        case .log(let entries):
            let enriched = await enrichedEntries(entries, message: message, image: image)
            return .log(enriched)
        case .refine(let entryRefs, let matchTitle, let entries):
            let today = todayEntriesForAssistant()
            let refMap = todayEntryRefMap(entries: today)
            var targetIDs = resolvedEntryIDs(entryRefs: entryRefs, matchTitle: matchTitle, in: today, refMap: refMap)
            targetIDs = expandedGroupEntryIDs(for: targetIDs, in: today)
            let existingEntries = today
                .filter { targetIDs.contains($0.id) }
                .sorted { $0.date < $1.date }
            let enriched = await enrichedRefineEntries(
                existingEntries: existingEntries,
                newEntries: entries,
                message: message,
                image: image
            )
            if let appendOnly = appendOnlyEntries(from: enriched, preserving: existingEntries),
               !appendOnly.isEmpty {
                return .log(appendOnly)
            }
            return .refine(entryRefs: entryRefs, matchTitle: matchTitle, entries: enriched)
        default:
            return action
        }
    }

    private func enrichedEntries(_ entries: [CustomHealthEntry], message: String, image: UIImage?) async -> [CustomHealthEntry] {
        guard let image else {
            if let analysis = try? await GeminiService.analyzeHealthText(message) {
                return mergedLogEntries(primary: entries, analysis: analysis, sourceText: message)
            }
            return entries
        }

        guard let analysis = try? await GeminiService.analyzeHealthImage(image) else {
            return entries
        }
        return mergedLogEntries(primary: entries, analysis: analysis, sourceText: message)
    }

    private func enrichedRefineEntries(
        existingEntries: [CustomHealthEntry],
        newEntries: [CustomHealthEntry],
        message: String,
        image: UIImage?
    ) async -> [CustomHealthEntry] {
        let anchorDate = existingEntries.map(\.date).min() ?? newEntries.first?.date ?? Date()
        let sourceText = refinementSourceText(existingEntries: existingEntries, message: message)
        var result = mergedEntriesPreferSpecific(base: existingEntries, additions: newEntries)

        if let image {
            guard let analysis = try? await GeminiService.analyzeHealthImage(image) else {
                return sanitizedAIEntries(result, sourceText: sourceText)
            }
            let derivedEntries = analysisDerivedEntries(from: analysis, anchorDate: anchorDate)
            result = mergedEntriesPreferSpecific(base: result, additions: derivedEntries)
            return sanitizedAIEntries(result, sourceText: sourceText)
        }

        if let analysis = try? await GeminiService.analyzeHealthText(sourceText) {
            let derivedEntries = analysisDerivedEntries(from: analysis, anchorDate: anchorDate)
            result = mergedEntriesPreferSpecific(base: result, additions: derivedEntries)
            return sanitizedAIEntries(result, sourceText: sourceText)
        }

        return sanitizedAIEntries(result, sourceText: sourceText)
    }

    private func mergedLogEntries(
        primary: [CustomHealthEntry],
        analysis: HealthImageAnalysis,
        sourceText: String
    ) -> [CustomHealthEntry] {
        let anchorDate = primary.first?.date ?? Date()
        var analysisEntries = analysisDerivedEntries(from: analysis, anchorDate: anchorDate)

        // If primary already has specific exercise entries, drop generic analysis placeholders
        let hasSpecificExercise = primary.contains {
            $0.category.lowercased() == "exercise" && !isGenericActivityEntry($0)
        }
        if hasSpecificExercise {
            analysisEntries = analysisEntries.filter { !isGenericActivityEntry($0) }
        }

        if !containsFoodMicronutrientEntries(in: primary + analysisEntries) {
            analysisEntries.append(contentsOf: inferredFoodMicronutrientEntries(from: sourceText, anchorDate: anchorDate))
        }

        // Keep all primary entries and merge in analyzer-derived facts.
        return sanitizedAIEntries(
            mergedEntriesPreferSpecific(base: primary, additions: analysisEntries),
            sourceText: sourceText
        )
    }

    private func mergedEntriesPreferSpecific(
        base: [CustomHealthEntry],
        additions: [CustomHealthEntry]
    ) -> [CustomHealthEntry] {
        var result = base

        for candidate in additions {
            if let existingIndex = result.firstIndex(where: { sameSemanticEntry($0, candidate) }) {
                if entrySpecificity(candidate) > entrySpecificity(result[existingIndex]) {
                    let existing = result[existingIndex]
                    result[existingIndex] = CustomHealthEntry(
                        id: existing.id,
                        date: existing.date,
                        groupID: existing.groupID,
                        category: candidate.category,
                        title: candidate.title,
                        value: candidate.value,
                        notes: candidate.notes ?? existing.notes,
                        source: candidate.source,
                        normalRange: candidate.normalRange ?? existing.normalRange,
                        parentTitle: candidate.parentTitle ?? existing.parentTitle,
                        nodeType: candidate.nodeType ?? existing.nodeType
                    )
                }
            } else {
                result.append(candidate)
            }
        }

        return result
    }

    /// Returns true if this entry is a generic exercise container (not a specific activity)
    private func isGenericActivityEntry(_ entry: CustomHealthEntry) -> Bool {
        let t = entry.title.lowercased().trimmingCharacters(in: .whitespaces)
        return t == "activity" || t == "exercise" || t == "workout" || t == "sport"
    }

    /// Returns true if this entry is a nutrition macro (calories/protein/etc.) not a food name.
    /// Uses exact matching so food names containing "protein" (e.g. "Protein Shake") are not matched.
    private func isFoodNutritionEntry(_ entry: CustomHealthEntry) -> Bool {
        canonicalFoodNutritionKey(for: entry.title) != nil
    }

    private func analysisDerivedEntries(from analysis: HealthImageAnalysis, anchorDate: Date) -> [CustomHealthEntry] {
        var entries = analysis.customEntries.map { item in
            CustomHealthEntry(
                date: anchorDate,
                category: item.category,
                title: item.title,
                value: item.value,
                notes: item.notes,
                source: "analysis",
                normalRange: item.normalRange,
                parentTitle: item.parentTitle,
                nodeType: item.nodeType
            )
        }

        let hasExplicitFoodNutritionEntries = entries.contains {
            canonicalEntryCategoryKey($0.category) == "food" && canonicalFoodNutritionKey(for: $0.title) != nil
        }

        func appendMetric(category: String, title: String, value: String, normalRange: String? = nil) {
            entries.append(
                CustomHealthEntry(
                    date: anchorDate,
                    category: category,
                    title: title,
                    value: value,
                    source: "analysis",
                    normalRange: normalRange,
                    parentTitle: nil,
                    nodeType: nil
                )
            )
        }

        if !hasExplicitFoodNutritionEntries {
            if let energy = analysis.dietaryEnergy {
                appendMetric(category: "Food", title: "Calories", value: "\(Int(energy.rounded())) kcal")
            }
            if let protein = analysis.dietaryProtein {
                appendMetric(category: "Food", title: "Protein", value: formattedNumber(protein) + " g")
            }
            if let carbs = analysis.dietaryCarbohydrates {
                appendMetric(category: "Food", title: "Carbs", value: formattedNumber(carbs) + " g")
            }
            if let fat = analysis.dietaryFatTotal {
                appendMetric(category: "Food", title: "Fat", value: formattedNumber(fat) + " g")
            }
            if let fiber = analysis.dietaryFiber {
                appendMetric(category: "Food", title: "Fiber", value: formattedNumber(fiber) + " g")
            }
            if let sugar = analysis.dietarySugar {
                appendMetric(category: "Food", title: "Sugar", value: formattedNumber(sugar) + " g")
            }
            if let saturatedFat = analysis.dietaryFatSaturated {
                appendMetric(category: "Food", title: "Saturated Fat", value: formattedNumber(saturatedFat) + " g")
            }
            if let sodium = analysis.dietarySodium {
                appendMetric(category: "Food", title: "Sodium", value: "\(Int(sodium.rounded())) mg")
            }
            if let cholesterol = analysis.dietaryCholesterol {
                appendMetric(category: "Food", title: "Cholesterol", value: "\(Int(cholesterol.rounded())) mg")
            }
        }
        if let water = analysis.dietaryWater {
            appendMetric(category: "Water", title: "Water", value: "\(Int(water.rounded())) mL", normalRange: "2,000–3,000 mL/day")
        }
        if let weight = analysis.bodyMass {
            appendMetric(category: "Body", title: "Weight", value: formattedNumber(weight) + " kg")
        }
        if let bodyFat = analysis.bodyFatPercentage {
            appendMetric(category: "Body", title: "Body Fat", value: formattedNumber(bodyFat) + "%")
        }
        if let glucose = analysis.bloodGlucose {
            appendMetric(category: "Lab Results", title: "Blood Glucose", value: "\(Int(glucose.rounded())) mg/dL")
        }
        if let systolic = analysis.bloodPressureSystolic, let diastolic = analysis.bloodPressureDiastolic {
            appendMetric(category: "Lab Results", title: "Blood Pressure", value: "\(Int(systolic.rounded()))/\(Int(diastolic.rounded())) mmHg")
        }

        return entries
    }

    private func ensuredSummaryEntries(
        in entries: [CustomHealthEntry],
        analysis: HealthImageAnalysis,
        sourceText: String,
        anchorDate: Date
    ) -> [CustomHealthEntry] {
        var result = entries

        if shouldBackfillFoodSummary(from: result, analysis: analysis),
           let summary = synthesizedFoodSummaryEntry(from: sourceText, analysis: analysis, anchorDate: anchorDate) {
            result.insert(summary, at: 0)
        }

        if shouldBackfillSupplementSummary(from: result, analysis: analysis),
           let summary = synthesizedSupplementSummaryEntry(from: sourceText, analysis: analysis, anchorDate: anchorDate) {
            result.insert(summary, at: 0)
        }

        return result
    }

    private func normalizedSmartEntries(
        _ entries: [CustomHealthEntry],
        sourceText: String,
        analysis: HealthImageAnalysis,
        anchorDate: Date
    ) -> [CustomHealthEntry] {
        normalizedFoodEntries(entries, sourceText: sourceText, analysis: analysis, anchorDate: anchorDate)
    }

    private func normalizedFoodEntries(
        _ entries: [CustomHealthEntry],
        sourceText: String,
        analysis: HealthImageAnalysis,
        anchorDate: Date
    ) -> [CustomHealthEntry] {
        let hasFoodSignals = analysis.imageType == .foodPhoto
            || analysis.imageType == .nutritionLabel
            || entries.contains { $0.category.lowercased() == "food" }
        guard hasFoodSignals else { return entries }

        let foodEntries = entries.filter { $0.category.lowercased() == "food" }
        guard !foodEntries.isEmpty else { return entries }

        let nonFoodEntries = entries.filter { $0.category.lowercased() != "food" }
        let structuredFoodEntries = hierarchicallyStructuredFoodEntries(
            foodEntries,
            sourceText: sourceText,
            analysisDescription: analysis.description,
            anchorDate: anchorDate
        )

        let result = structuredFoodEntries + nonFoodEntries

        return result.isEmpty ? entries : result
    }

    private func hierarchicallyStructuredFoodEntries(
        _ entries: [CustomHealthEntry],
        sourceText: String,
        analysisDescription: String? = nil,
        anchorDate: Date? = nil
    ) -> [CustomHealthEntry] {
        let foodEntries = entries.filter { canonicalEntryCategoryKey($0.category) == "food" }
        guard !foodEntries.isEmpty else { return entries }

        let effectiveAnchor = anchorDate ?? foodEntries.map(\.date).min() ?? Date()
        let descriptiveEntries = foodEntries.filter { !isFoodNutritionEntry($0) }
        let nutritionEntries = foodEntries.filter { isFoodNutritionEntry($0) }
        let combinedTexts = descriptiveEntries.map(\.title)
            + [analysisDescription, sourceText].compactMap { $0 }
        let meal = resolvedMealLabel(from: combinedTexts)
        let extractedNames = collectedFoodNames(
            from: descriptiveEntries.map(\.title) + [analysisDescription, sourceText].compactMap { $0 },
            mealLabel: meal
        )

        let explicitItemEntries = descriptiveEntries.filter {
            let type = normalizedFoodNodeType(for: $0)
            return type == "food_item"
        }
        let existingMealEntry = descriptiveEntries.first { normalizedFoodNodeType(for: $0) == "meal" }

        let itemTitles: [String] = {
            if !explicitItemEntries.isEmpty {
                return explicitItemEntries.map(\.title)
            }
            if !extractedNames.isEmpty {
                return extractedNames
            }
            if let firstSpecific = descriptiveEntries.first(where: { !isGenericFoodSummaryTitle($0.title) }) {
                return [firstSpecific.title]
            }
            if let fallback = synthesizedFoodSummaryEntry(
                from: sourceText.isEmpty ? (analysisDescription ?? "") : sourceText,
                analysis: HealthImageAnalysis(
                    imageType: .foodPhoto,
                    description: analysisDescription ?? "",
                    confidence: "low",
                    notes: nil
                ),
                anchorDate: effectiveAnchor
            ) {
                return [fallback.title]
            }
            return []
        }()

        let shouldCreateMealRoot = meal != nil
        let mealTitle = meal ?? existingMealEntry?.title

        func matchingDescriptiveEntry(for title: String) -> CustomHealthEntry? {
            let needle = normalizedSearchText(title)
            return descriptiveEntries
                .sorted {
                    let lhsSpecific = (!isGenericFoodSummaryTitle($0.title) && mealLabel(from: $0.title) == nil) ? 0 : 1
                    let rhsSpecific = (!isGenericFoodSummaryTitle($1.title) && mealLabel(from: $1.title) == nil) ? 0 : 1
                    if lhsSpecific != rhsSpecific { return lhsSpecific < rhsSpecific }
                    return $0.date < $1.date
                }
                .first {
                let haystack = normalizedSearchText($0.title)
                return haystack == needle || haystack.contains(needle) || needle.contains(haystack)
            }
        }

        func itemValue(for title: String) -> String {
            if let exact = matchingDescriptiveEntry(for: title),
               !exact.value.isEmpty,
               !isGenericFoodSummaryTitle(exact.title),
               mealLabel(from: exact.title) == nil {
                return exact.value
            }
            return containsChinese(title) ? "1 份" : "1 serving"
        }

        func makeEntry(
            title: String,
            value: String,
            parentTitle: String?,
            nodeType: String,
            template: CustomHealthEntry? = nil
        ) -> CustomHealthEntry {
            CustomHealthEntry(
                id: template?.id ?? UUID(),
                date: template?.date ?? effectiveAnchor,
                groupID: template?.groupID,
                category: "Food",
                title: title,
                value: value,
                notes: template?.notes,
                source: template?.source ?? "analysis",
                normalRange: template?.normalRange,
                parentTitle: parentTitle,
                nodeType: nodeType
            )
        }

        var ordered: [CustomHealthEntry] = []
        var knownParentTitles: Set<String> = []

        if shouldCreateMealRoot, let mealTitle {
            let template = existingMealEntry ?? descriptiveEntries.first(where: { normalizedSearchText($0.title) == normalizedSearchText(mealTitle) })
            let mealEntry = makeEntry(
                title: mealTitle,
                value: template?.value ?? mealValue(for: mealTitle),
                parentTitle: nil,
                nodeType: "meal",
                template: template
            )
            ordered.append(mealEntry)
            knownParentTitles.insert(normalizedSearchText(mealTitle))
        }

        let itemEntries: [CustomHealthEntry] = itemTitles.enumerated().map { index, title in
            let template = explicitItemEntries.first(where: { normalizedSearchText($0.title) == normalizedSearchText(title) })
                ?? matchingDescriptiveEntry(for: title)
            let parent = mealTitle
            let entry = makeEntry(
                title: title,
                value: template?.value ?? itemValue(for: title),
                parentTitle: shouldCreateMealRoot ? parent : nil,
                nodeType: "food_item",
                template: template
            )
            if template == nil {
                return CustomHealthEntry(
                    id: entry.id,
                    date: effectiveAnchor.addingTimeInterval(TimeInterval(index + 1)),
                    groupID: entry.groupID,
                    category: entry.category,
                    title: entry.title,
                    value: entry.value,
                    notes: entry.notes,
                    source: entry.source,
                    normalRange: entry.normalRange,
                    parentTitle: entry.parentTitle,
                    nodeType: entry.nodeType
                )
            }
            return entry
        }

        let singleItemTitle = itemEntries.count == 1 ? itemEntries.first?.title : nil
        ordered.append(contentsOf: itemEntries)
        itemEntries.forEach { knownParentTitles.insert(normalizedSearchText($0.title)) }

        let normalizedMealTitle = mealTitle.map(normalizedSearchText)
        let nutritionNodes = nutritionEntries.enumerated().map { index, entry -> CustomHealthEntry in
            let existingParent = entry.parentTitle.flatMap { normalizedSearchText($0).isEmpty ? nil : $0 }
            let resolvedParent: String? = {
                if let existingParent,
                   knownParentTitles.contains(normalizedSearchText(existingParent)) {
                    return existingParent
                }
                if let singleItemTitle { return singleItemTitle }
                if let mealTitle, itemEntries.count > 1 { return mealTitle }
                return mealTitle ?? existingMealEntry?.title
            }()

            return CustomHealthEntry(
                id: entry.id,
                date: entry.date == effectiveAnchor ? effectiveAnchor.addingTimeInterval(TimeInterval(itemEntries.count + index + 1)) : entry.date,
                groupID: entry.groupID,
                category: "Food",
                title: entry.title,
                value: entry.value,
                notes: entry.notes,
                source: entry.source,
                normalRange: entry.normalRange,
                parentTitle: resolvedParent,
                nodeType: "nutrition"
            )
        }

        if !itemEntries.isEmpty {
            for item in itemEntries {
                let itemKey = normalizedSearchText(item.title)
                ordered.append(contentsOf: nutritionNodes.filter { normalizedSearchText($0.parentTitle ?? "") == itemKey })
            }
        }

        if let normalizedMealTitle {
            ordered.append(contentsOf: nutritionNodes.filter { normalizedSearchText($0.parentTitle ?? "") == normalizedMealTitle })
        }

        let appendedIDs = Set(ordered.map(\.id))
        let orphans = nutritionNodes.filter { !appendedIDs.contains($0.id) }
        ordered.append(contentsOf: orphans)

        return ordered.isEmpty ? entries : ordered
    }

    private func synthesizedNormalizedFoodSummaryEntry(
        from descriptiveEntries: [CustomHealthEntry],
        sourceText: String,
        analysis: HealthImageAnalysis,
        anchorDate: Date
    ) -> CustomHealthEntry? {
        let meal = resolvedMealLabel(from: descriptiveEntries.map(\.title) + [sourceText, analysis.description])
        let candidateTexts = descriptiveEntries.map(\.title)
            + [analysis.description]
            + [cleanedFoodNameCandidate(sourceText)].compactMap { $0 }
        let foodNames = collectedFoodNames(
            from: candidateTexts,
            mealLabel: meal
        )

        let title: String
        if let meal {
            if foodNames.isEmpty {
                title = meal
            } else if containsChinese(meal) {
                title = "\(meal) - \(joinedChineseFoodNames(foodNames))"
            } else {
                title = "\(meal) - \(joinedEnglishFoodNames(foodNames))"
            }
        } else if !foodNames.isEmpty {
            title = containsChinese(foodNames.joined())
                ? joinedChineseFoodNames(foodNames)
                : joinedEnglishFoodNames(foodNames)
        } else if let existing = descriptiveEntries.first {
            title = existing.title
        } else {
            return synthesizedFoodSummaryEntry(from: sourceText, analysis: analysis, anchorDate: anchorDate)
        }

        let value: String
        if let meal {
            value = mealValue(for: meal)
        } else if let existing = descriptiveEntries.first(where: { !isGenericFoodSummaryTitle($0.title) && !$0.value.isEmpty }) {
            value = existing.value
        } else {
            value = containsChinese(title) ? "1 份" : "1 serving"
        }

        return CustomHealthEntry(
            date: anchorDate,
            category: "Food",
            title: title,
            value: value,
            source: "analysis",
            parentTitle: nil,
            nodeType: meal == nil ? "food_item" : "meal"
        )
    }

    private func aggregatedFoodNutritionEntries(
        from entries: [CustomHealthEntry],
        anchorDate: Date
    ) -> [CustomHealthEntry] {
        struct Aggregate {
            var total: Double
            var unit: String
            var template: CustomHealthEntry
        }

        var aggregates: [String: Aggregate] = [:]
        let orderedKeys = [
            "calories", "protein", "carbs", "fat", "fiber",
            "sugar", "saturated-fat", "sodium", "cholesterol", "water",
            "vitamin-c", "vitamin-a", "vitamin-d", "vitamin-b6", "vitamin-b12",
            "potassium", "calcium", "iron", "magnesium"
        ]

        for entry in entries where isFoodNutritionEntry(entry) {
            guard let key = canonicalFoodNutritionKey(for: entry.title),
                  let parsed = parsedNumericValueAndUnit(from: entry.value) else {
                continue
            }

            if var existing = aggregates[key] {
                guard normalizedSearchText(existing.unit) == normalizedSearchText(parsed.unit) else { continue }
                existing.total += parsed.value
                if entry.normalRange != nil { existing.template.normalRange = entry.normalRange }
                aggregates[key] = existing
            } else {
                aggregates[key] = Aggregate(total: parsed.value, unit: parsed.unit, template: entry)
            }
        }

        return orderedKeys.compactMap { key in
            guard let aggregate = aggregates[key] else { return nil }
            return CustomHealthEntry(
                id: aggregate.template.id,
                date: anchorDate,
                groupID: aggregate.template.groupID,
                category: "Food",
                title: displayFoodNutritionTitle(for: key),
                value: formattedAggregatedNutritionValue(aggregate.total, unit: aggregate.unit),
                notes: aggregate.template.notes,
                source: aggregate.template.source,
                normalRange: aggregate.template.normalRange,
                parentTitle: aggregate.template.parentTitle,
                nodeType: aggregate.template.nodeType
            )
        }
    }

    private func canonicalFoodNutritionKey(for title: String) -> String? {
        let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["calories", "calorie", "energy", "dietary energy", "热量", "卡路里", "能量"].contains(t) { return "calories" }
        if ["protein", "dietary protein", "蛋白质", "蛋白"].contains(t) { return "protein" }
        if ["carbs", "carb", "carbohydrates", "carbohydrate", "total carbohydrates", "total carbs", "碳水", "碳水化合物"].contains(t) { return "carbs" }
        if ["fat", "total fat", "dietary fat", "dietary fat total", "脂肪", "总脂肪"].contains(t) { return "fat" }
        if ["fiber", "fibre", "dietary fiber", "dietary fibre", "total fiber", "膳食纤维", "纤维"].contains(t) { return "fiber" }
        if ["sugar", "total sugar", "added sugar", "糖"].contains(t) { return "sugar" }
        if ["saturated fat", "sat fat", "饱和脂肪"].contains(t) { return "saturated-fat" }
        if ["sodium", "钠"].contains(t) { return "sodium" }
        if ["cholesterol", "胆固醇"].contains(t) { return "cholesterol" }
        if ["water", "water intake", "饮水", "饮水量", "水"].contains(t) { return "water" }
        if ["vitamin c", "维生素c", "维生素 c"].contains(t) { return "vitamin-c" }
        if ["vitamin a", "维生素a", "维生素 a"].contains(t) { return "vitamin-a" }
        if ["vitamin d", "vitamin d3", "维生素d", "维生素d3", "维生素 d", "维生素 d3"].contains(t) { return "vitamin-d" }
        if ["vitamin b6", "维生素b6", "维生素 b6"].contains(t) { return "vitamin-b6" }
        if ["vitamin b12", "维生素b12", "维生素 b12"].contains(t) { return "vitamin-b12" }
        if ["potassium", "钾"].contains(t) { return "potassium" }
        if ["calcium", "钙"].contains(t) { return "calcium" }
        if ["iron", "铁"].contains(t) { return "iron" }
        if ["magnesium", "镁"].contains(t) { return "magnesium" }
        return nil
    }

    private func displayFoodNutritionTitle(for key: String) -> String {
        switch key {
        case "calories": return "Calories"
        case "protein": return "Protein"
        case "carbs": return "Carbs"
        case "fat": return "Fat"
        case "fiber": return "Fiber"
        case "sugar": return "Sugar"
        case "saturated-fat": return "Saturated Fat"
        case "sodium": return "Sodium"
        case "cholesterol": return "Cholesterol"
        case "water": return "Water"
        case "vitamin-c": return "Vitamin C"
        case "vitamin-a": return "Vitamin A"
        case "vitamin-d": return "Vitamin D"
        case "vitamin-b6": return "Vitamin B6"
        case "vitamin-b12": return "Vitamin B12"
        case "potassium": return "Potassium"
        case "calcium": return "Calcium"
        case "iron": return "Iron"
        case "magnesium": return "Magnesium"
        default: return key.capitalized
        }
    }

    private func containsFoodMicronutrientEntries(in entries: [CustomHealthEntry]) -> Bool {
        let micronutrientKeys: Set<String> = [
            "vitamin-c", "vitamin-a", "vitamin-d", "vitamin-b6", "vitamin-b12",
            "potassium", "calcium", "iron", "magnesium"
        ]
        return entries.contains { entry in
            guard let key = canonicalFoodNutritionKey(for: entry.title) else { return false }
            return micronutrientKeys.contains(key)
        }
    }

    private func inferredFoodMicronutrientEntries(from sourceText: String, anchorDate: Date) -> [CustomHealthEntry] {
        let lower = sourceText.lowercased()

        func entry(_ title: String, _ value: String, _ range: String? = nil) -> CustomHealthEntry {
            CustomHealthEntry(
                date: anchorDate,
                category: "Food",
                title: title,
                value: value,
                source: "analysis",
                normalRange: range
            )
        }

        if lower.contains("orange") || lower.contains("mandarin") || lower.contains("clementine")
            || sourceText.contains("橙") || sourceText.contains("橘") {
            return [
                entry("Vitamin C", "70 mg", "75–90 mg/day"),
                entry("Potassium", "240 mg", "2,600–3,400 mg/day")
            ]
        }

        if lower.contains("banana") || sourceText.contains("香蕉") {
            return [
                entry("Potassium", "420 mg", "2,600–3,400 mg/day"),
                entry("Vitamin B6", "0.4 mg", "1.3–1.7 mg/day")
            ]
        }

        if lower.contains("kiwi") || sourceText.contains("奇异果") || sourceText.contains("猕猴桃") {
            return [
                entry("Vitamin C", "64 mg", "75–90 mg/day"),
                entry("Potassium", "215 mg", "2,600–3,400 mg/day")
            ]
        }

        return []
    }

    private func parsedNumericValueAndUnit(from value: String) -> (value: Double, unit: String)? {
        let pattern = #"([0-9]+(?:\.[0-9]+)?)\s*([A-Za-z%]+|kcal|mg|mcg|g|mL|ml|IU|iu)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let numberRange = Range(match.range(at: 1), in: value),
              let unitRange = Range(match.range(at: 2), in: value),
              let number = Double(value[numberRange]) else { return nil }
        return (number, String(value[unitRange]))
    }

    private func formattedAggregatedNutritionValue(_ value: Double, unit: String) -> String {
        let lowerUnit = unit.lowercased()
        let shouldRoundToInt = ["kcal", "mg", "ml", "iu"].contains(lowerUnit) || value.rounded() == value
        if shouldRoundToInt {
            return "\(Int(value.rounded())) \(unit)"
        }
        return "\(formattedNumber(value)) \(unit)"
    }

    private func resolvedMealLabel(from texts: [String]) -> String? {
        for text in texts {
            if let meal = mealLabel(from: text) {
                return meal
            }
        }
        return nil
    }

    private func collectedFoodNames(from texts: [String], mealLabel: String?) -> [String] {
        var names: [String] = []
        var seen: Set<String> = []

        for text in texts {
            for candidate in extractedFoodNames(from: text, mealLabel: mealLabel) {
                let normalized = normalizedSearchText(candidate)
                guard !normalized.isEmpty, !seen.contains(normalized) else { continue }
                seen.insert(normalized)
                names.append(candidate)
            }
        }

        return names
    }

    private func extractedFoodNames(from text: String, mealLabel: String?) -> [String] {
        var working = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let mealLabel, !mealLabel.isEmpty {
            working = working.replacingOccurrences(of: mealLabel, with: "", options: [.caseInsensitive])
        }

        let separators = [
            " - ", " – ", " — ", "+", "＋", "/", "、", "，", ",", ";",
            " with ", " and ", "配", "加", "跟", "和", "与"
        ]
        for separator in separators {
            working = working.replacingOccurrences(of: separator, with: "|", options: [.caseInsensitive])
        }

        return working
            .split(separator: "|")
            .compactMap { cleanedFoodNameCandidate(String($0)) }
            .filter { !isGenericFoodSummaryTitle($0) && canonicalFoodNutritionKey(for: $0) == nil }
    }

    private func isGenericFoodSummaryTitle(_ title: String) -> Bool {
        let normalized = normalizedSearchText(title)
        let generic: Set<String> = [
            "meal", "food", "breakfast", "lunch", "dinner", "snack",
            "早餐", "午餐", "晚餐", "加餐", "餐食", "食物"
        ]
        return generic.contains(normalized)
    }

    private func cleanedFoodNameCandidate(_ text: String) -> String? {
        var candidate = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        let updateMarkers = ["User update:", "Current user message:", "用户更新：", "当前用户消息："]
        for marker in updateMarkers {
            if let range = candidate.range(of: marker, options: [.caseInsensitive]) {
                candidate = String(candidate[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        candidate = strippingLeadingPhrases(candidate, phrases: [
            "food:", "meal:", "dish:", "item:", "summary:",
            "食物：", "食物:", "餐食：", "餐食:", "菜品：", "菜品:", "摘要：", "摘要:"
        ])

        candidate = strippingLeadingPhrases(candidate, phrases: [
            "yes, please log", "yes please log", "please log", "please record", "please save",
            "yes, add", "yes add", "add", "log", "record", "save", "confirm",
            "and", "plus", "with", "i also had", "also had", "also ate", "i had", "i ate", "had", "ate",
            "it was", "there was", "my breakfast was", "my lunch was", "my dinner was", "my snack was",
            "for breakfast", "for lunch", "for dinner", "for snack",
            "是的，请记录", "是的请记录", "请记录", "请帮我记录", "帮我记录", "记录一下", "保存一下",
            "确认", "是的", "好的", "还有", "外加", "我还吃了", "我又吃了", "还吃了", "我吃了", "吃了",
            "早餐是", "午餐是", "晚餐是", "加餐是"
        ])

        candidate = strippingTrailingPhrases(candidate, phrases: [
            "as breakfast", "as lunch", "as dinner", "as a snack",
            "for breakfast", "for lunch", "for dinner", "for a snack",
            "当早餐", "当午餐", "当晚餐", "当加餐", "作为早餐", "作为午餐", "作为晚餐", "作为加餐"
        ])

        candidate = candidate
            .replacingOccurrences(of: #"(?i)\b(?:yes|yeah|yep|sure|ok|okay|please|confirm)\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:log|record|save)\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'()[]{}:;,.!?+-| "))

        let lower = candidate.lowercased()
        let blockedFragments = [
            "please log", "please record", "please save", "confirm", "record this", "save this",
            "请记录", "帮我记录", "保存一下", "确认一下"
        ]
        guard !candidate.isEmpty,
              candidate.count <= 60,
              !blockedFragments.contains(where: { lower.contains($0.lowercased()) || candidate.contains($0) })
        else { return nil }
        return candidate
    }

    private func joinedEnglishFoodNames(_ names: [String]) -> String {
        if names.count <= 1 { return names.first ?? "" }
        if names.count == 2 { return "\(names[0]) with \(names[1])" }
        return names.dropLast().joined(separator: ", ") + ", with " + (names.last ?? "")
    }

    private func joinedChineseFoodNames(_ names: [String]) -> String {
        if names.count <= 1 { return names.first ?? "" }
        if names.count == 2 { return "\(names[0])和\(names[1])" }
        return names.dropLast().joined(separator: "、") + "和" + (names.last ?? "")
    }

    private func strippingLeadingPhrases(_ text: String, phrases: [String]) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var didStrip = true
        while didStrip {
            didStrip = false
            for phrase in phrases.sorted(by: { $0.count > $1.count }) {
                if result.range(of: phrase, options: [.anchored, .caseInsensitive]) != nil {
                    result = String(result.dropFirst(phrase.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    didStrip = true
                }
            }
        }
        return result
    }

    private func strippingTrailingPhrases(_ text: String, phrases: [String]) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var didStrip = true
        while didStrip {
            didStrip = false
            for phrase in phrases.sorted(by: { $0.count > $1.count }) {
                if result.range(of: phrase, options: [.anchored, .backwards, .caseInsensitive]) != nil {
                    result = String(result.dropLast(phrase.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    didStrip = true
                }
            }
        }
        return result
    }

    private func shouldBackfillFoodSummary(from entries: [CustomHealthEntry], analysis: HealthImageAnalysis) -> Bool {
        let hasFoodSignals = analysis.imageType == .foodPhoto
            || analysis.imageType == .nutritionLabel
            || entries.contains { $0.category.lowercased() == "food" }
        guard hasFoodSignals else { return false }

        return !entries.contains {
            $0.category.lowercased() == "food" && !isFoodNutritionEntry($0)
        }
    }

    private func shouldBackfillSupplementSummary(from entries: [CustomHealthEntry], analysis: HealthImageAnalysis) -> Bool {
        guard analysis.imageType == .supplementLabel else { return false }

        let supplementEntries = entries.filter { isSupplementCategory($0.category) }
        guard supplementEntries.count >= 2 else { return false }

        return !supplementEntries.contains { !isLikelySupplementIngredientTitle($0.title) }
    }

    private func sanitizedAIEntries(_ entries: [CustomHealthEntry], sourceText: String = "") -> [CustomHealthEntry] {
        let hasIngredientSubentries = entries.contains {
            isSupplementCategory($0.category) && isLikelySupplementIngredientTitle($0.title)
        }

        let canonicalized = entries.map { entry in
            var updated = entry

            if isSupplementCategory(updated.category), !isLikelySupplementIngredientTitle(updated.title) {
                let cleanedTitle = cleanedSupplementSummaryTitle(updated.title, hasIngredientSubentries: hasIngredientSubentries)
                if cleanedTitle != updated.title, !cleanedTitle.isEmpty {
                    updated = CustomHealthEntry(
                        id: updated.id,
                        date: updated.date,
                        groupID: updated.groupID,
                        category: updated.category,
                        title: cleanedTitle,
                        value: updated.value,
                        notes: updated.notes,
                        source: updated.source,
                        normalRange: updated.normalRange,
                        parentTitle: updated.parentTitle,
                        nodeType: updated.nodeType
                    )
                }
            }

            return canonicalizedNutritionLikeEntry(updated)
        }

        let foodEntries = canonicalized.filter { canonicalEntryCategoryKey($0.category) == "food" }
        let nonFoodEntries = canonicalized.filter { canonicalEntryCategoryKey($0.category) != "food" }
        guard !foodEntries.isEmpty else { return canonicalized }
        return hierarchicallyStructuredFoodEntries(foodEntries, sourceText: sourceText) + nonFoodEntries
    }

    private func canonicalizedNutritionLikeEntry(_ entry: CustomHealthEntry) -> CustomHealthEntry {
        let titleKey = canonicalEntryTitleKey(category: entry.category, title: entry.title)
        let categoryKey = canonicalEntryCategoryKey(entry.category)

        var category = entry.category
        var title = entry.title
        var normalRange = entry.normalRange

        if titleKey == "water" || categoryKey == "water" {
            category = "Water"
            title = "Water"
            normalRange = normalRange ?? "2,000–3,000 mL/day"
        } else if let nutrientKey = canonicalFoodNutritionKey(for: entry.title),
                  categoryKey == "food" || nutrientKey == titleKey {
            if categoryKey == "food" {
                category = "Food"
            }
            title = displayFoodNutritionTitle(for: nutrientKey)
        } else if isSupplementCategory(entry.category),
                  let nutrientKey = canonicalFoodNutritionKey(for: entry.title) {
            title = displayFoodNutritionTitle(for: nutrientKey)
        }

        guard category != entry.category || title != entry.title || normalRange != entry.normalRange else {
            return entry
        }

        return CustomHealthEntry(
            id: entry.id,
            date: entry.date,
            groupID: entry.groupID,
            category: category,
            title: title,
            value: entry.value,
            notes: entry.notes,
            source: entry.source,
            normalRange: normalRange,
            parentTitle: entry.parentTitle,
            nodeType: entry.nodeType
        )
    }

    private func cleanedSupplementSummaryTitle(_ title: String, hasIngredientSubentries: Bool) -> String {
        var cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return title }

        let ingredientSignal = #"(vitamin|b-?12|zinc|magnesium|omega|folate|biotin|iron|calcium|selenium|iodine|copper|chromium|manganese|molybdenum|锌|维生素|镁|叶酸|生物素|铁|钙|硒|碘|铜|铬|锰|钼)"#
        let parentheticalPattern = #"\s*[\(\（][^)\）]*(?:"# + ingredientSignal + #")[^)\）]*[\)\）]\s*$"#
        cleaned = cleaned.replacingOccurrences(of: parentheticalPattern, with: "", options: .regularExpression)

        if hasIngredientSubentries {
            let suffixPattern = #"\s*(?:(?i:with|including|contains)|含有|含)\s+.*$"#
            cleaned = cleaned.replacingOccurrences(of: suffixPattern, with: "", options: .regularExpression)
        }

        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? title : cleaned
    }

    private func synthesizedFoodSummaryEntry(
        from sourceText: String,
        analysis: HealthImageAnalysis,
        anchorDate: Date
    ) -> CustomHealthEntry? {
        guard let title =
            mealLabel(from: sourceText)
            ?? cleanedSummaryTitle(from: sourceText)
            ?? cleanedSummaryTitle(from: analysis.description)
            ?? fallbackFoodTitle(for: sourceText)
        else { return nil }

        return CustomHealthEntry(
            date: anchorDate,
            category: "Food",
            title: title,
            value: mealValue(for: title),
            source: "analysis",
            parentTitle: nil,
            nodeType: "food_item"
        )
    }

    private func synthesizedSupplementSummaryEntry(
        from sourceText: String,
        analysis: HealthImageAnalysis,
        anchorDate: Date
    ) -> CustomHealthEntry? {
        guard let title =
            supplementLabel(from: sourceText)
            ?? cleanedSummaryTitle(from: analysis.description)
            ?? cleanedSummaryTitle(from: sourceText)
            ?? fallbackSupplementTitle(for: sourceText)
        else { return nil }

        return CustomHealthEntry(
            date: anchorDate,
            category: "Supplements",
            title: title,
            value: supplementServingValue(from: sourceText),
            source: "analysis",
            parentTitle: nil,
            nodeType: "product"
        )
    }

    private func mealLabel(from text: String) -> String? {
        let lower = text.lowercased()
        if text.contains("早餐") { return "早餐" }
        if text.contains("午餐") { return "午餐" }
        if text.contains("晚餐") { return "晚餐" }
        if text.contains("加餐") { return "加餐" }
        if lower.contains("breakfast") { return "Breakfast" }
        if lower.contains("lunch") { return "Lunch" }
        if lower.contains("dinner") { return "Dinner" }
        if lower.contains("snack") { return "Snack" }
        return nil
    }

    private func supplementLabel(from text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("multivit") || lower.contains("multi vitamin") || text.contains("复合维生素") || text.contains("综合维生素") {
            return text.contains("复合") || text.contains("综合") ? "复合维生素" : "Multivitamin"
        }
        if lower.contains("vitamin b12") || lower.contains("vitamin b-12") || text.contains("维生素B12") || text.contains("维生素B-12") {
            return text.contains("维生素") ? "维生素B12" : "Vitamin B12"
        }
        return nil
    }

    private func cleanedSummaryTitle(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        let blockedPhrases = [
            "log this", "save this", "track this", "please log", "please save",
            "analyze this", "please analyze", "i took this", "i ate this"
        ]
        if blockedPhrases.contains(where: { lower == $0 }) {
            return nil
        }

        let cleaned = trimmed
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))

        guard !cleaned.isEmpty, cleaned.count <= 40 else { return nil }
        return cleaned
    }

    private func fallbackFoodTitle(for sourceText: String) -> String? {
        if sourceText.contains("早餐") { return "早餐" }
        if sourceText.lowercased().contains("breakfast") { return "Breakfast" }
        return containsChinese(sourceText) ? "餐食" : "Meal"
    }

    private func fallbackSupplementTitle(for sourceText: String) -> String? {
        if sourceText.contains("维生素") { return "维生素补充剂" }
        if sourceText.lowercased().contains("vitamin") { return "Vitamin Supplement" }
        return containsChinese(sourceText) ? "补充剂" : "Supplement"
    }

    private func mealValue(for title: String) -> String {
        switch title {
        case "早餐", "午餐", "晚餐", "加餐":
            return "1 餐"
        case "Breakfast", "Lunch", "Dinner", "Snack":
            return "1 meal"
        default:
            return containsChinese(title) ? "1 份" : "1 serving"
        }
    }

    private func supplementServingValue(from text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("2 cap") || lower.contains("2 capsule") || text.contains("两粒") || text.contains("两颗") {
            return (text.contains("两")) ? "2 粒" : "2 capsules"
        }
        if lower.contains("tablet") || text.contains("片") {
            return text.contains("片") ? "1 片" : "1 tablet"
        }
        if lower.contains("capsule") || text.contains("粒") || text.contains("胶囊") {
            return (text.contains("粒") || text.contains("胶囊")) ? "1 粒" : "1 capsule"
        }
        return text.contains("维生素") ? "1 粒" : "1 serving"
    }

    private func isSupplementCategory(_ category: String) -> Bool {
        let lower = category.lowercased()
        return lower.contains("supplement") || lower.contains("medication") || lower.contains("vitamin")
    }

    private func isLikelySupplementIngredientTitle(_ title: String) -> Bool {
        let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let exact: Set<String> = [
            "vitamin a", "vitamin c", "vitamin d", "vitamin d3", "vitamin e", "vitamin k",
            "vitamin b1", "vitamin b2", "vitamin b3", "vitamin b5", "vitamin b6", "vitamin b12",
            "folate", "folic acid", "biotin", "niacin", "riboflavin", "thiamine",
            "zinc", "magnesium", "iron", "calcium", "potassium", "selenium", "iodine",
            "copper", "chromium", "manganese", "molybdenum"
        ]
        if exact.contains(t) || t.hasPrefix("vitamin ") || t.hasPrefix("mineral ") { return true }

        let chineseKeywords = ["维生素", "叶酸", "生物素", "烟酸", "核黄素", "硫胺素", "锌", "镁", "铁", "钙", "钾", "硒", "碘", "铜", "铬", "锰", "钼"]
        if chineseKeywords.contains(where: { t.contains($0) }) { return true }

        let englishKeywords = ["omega", "coq10", "nmn", "nad+", "epa", "dha", "lutein", "zeaxanthin", "probiotic"]
        return englishKeywords.contains(where: { t.contains($0) })
    }

    private func containsChinese(_ text: String) -> Bool {
        text.range(of: #"\p{Han}"#, options: .regularExpression) != nil
    }

    private func normalizedFoodNodeType(for entry: CustomHealthEntry) -> String {
        if let explicit = entry.nodeType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !explicit.isEmpty {
            return explicit
        }
        if isFoodNutritionEntry(entry) {
            return "nutrition"
        }
        if entry.parentTitle != nil {
            return "food_item"
        }
        if mealLabel(from: entry.title) != nil || isGenericFoodSummaryTitle(entry.title) {
            return "meal"
        }
        return "food_item"
    }

    private func canonicalEntryCategoryKey(_ category: String) -> String {
        let lower = category.lowercased()
        if lower.contains("water") || lower.contains("hydrat") { return "water" }
        if lower.contains("food") || lower.contains("nutrition") || lower.contains("diet") { return "food" }
        if lower.contains("supplement") || lower.contains("vitamin") { return "supplements" }
        if lower.contains("medication") { return "medications" }
        if lower.contains("exercise") || lower.contains("workout") || lower.contains("fitness") { return "exercise" }
        if lower.contains("inject") { return "injections" }
        if lower.contains("wellness") || lower.contains("treatment") { return "wellness" }
        return normalizedSearchText(category)
    }

    private func canonicalEntryTitleKey(category: String, title: String) -> String {
        if let nutritionKey = canonicalFoodNutritionKey(for: title) {
            return nutritionKey
        }

        let lower = title.lowercased()
        if lower.contains("water") || lower.contains("hydrat") || title == "水" || title == "饮水" || title == "饮水量" {
            return "water"
        }

        if canonicalEntryCategoryKey(category) == "water" {
            return "water"
        }

        return normalizedSearchText(title)
    }

    private func sameSemanticEntry(_ lhs: CustomHealthEntry, _ rhs: CustomHealthEntry) -> Bool {
        canonicalEntryCategoryKey(lhs.category) == canonicalEntryCategoryKey(rhs.category)
            && canonicalEntryTitleKey(category: lhs.category, title: lhs.title) == canonicalEntryTitleKey(category: rhs.category, title: rhs.title)
            && normalizedSearchText(lhs.parentTitle ?? "") == normalizedSearchText(rhs.parentTitle ?? "")
            && normalizedFoodNodeType(for: lhs) == normalizedFoodNodeType(for: rhs)
    }

    private func refinementSourceText(existingEntries: [CustomHealthEntry], message: String) -> String {
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !existingEntries.isEmpty else { return trimmedMessage }

        let existingLines = existingEntries.map { entry in
            "- \(entry.category): \(entry.title) \(entry.value)"
        }.joined(separator: "\n")

        return """
        Existing logged item:
        \(existingLines)

        User update:
        \(trimmedMessage)
        """
    }

    private func entrySpecificity(_ entry: CustomHealthEntry) -> Int {
        let value = entry.value.lowercased()
        var score = 0
        if value.range(of: #"\d"#, options: .regularExpression) != nil { score += 2 }
        if value.contains("mg") || value.contains("mcg") || value.contains("g")
            || value.contains("ml") || value.contains("kcal") || value.contains("iu")
            || value.contains("min") || value.contains("%") || value.contains("capsule")
            || value.contains("tablet") || value.contains("serving") || value.contains("slice") {
            score += 2
        }
        if entry.source == "analysis" { score += 1 }
        if entry.normalRange != nil { score += 1 }
        return score
    }

    private func formattedNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }

    private func finalizedAssistantMessage(_ message: ChatMessage) async -> ChatMessage {
        guard currentLanguageCode == "zh" else { return message }
        guard needsChineseDisplayEnforcement(text: message.text, suggestions: message.suggestions) else {
            return message
        }

        do {
            let translated = try await GeminiService.translateVisibleContentToChinese(
                text: message.text,
                suggestions: message.suggestions
            )
            return ChatMessage(
                id: message.id,
                role: message.role,
                text: translated.text,
                suggestions: translated.suggestions,
                isTyping: message.isTyping,
                image: message.image
            )
        } catch {
            return message
        }
    }

    private func needsChineseDisplayEnforcement(text: String, suggestions: [String]) -> Bool {
        needsChineseTranslation(text) || suggestions.contains(where: needsChineseTranslation)
    }

    private func needsChineseTranslation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let englishCount = regexMatchCount(in: trimmed, pattern: #"[A-Za-z]{3,}"#)
        guard englishCount > 0 else { return false }

        let chineseCount = regexMatchCount(in: trimmed, pattern: #"\p{Han}"#)
        if chineseCount == 0 { return true }
        return englishCount * 3 >= chineseCount
    }

    private func regexMatchCount(in text: String, pattern: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        let range = NSRange(text.startIndex..., in: text)
        return regex.numberOfMatches(in: text, range: range)
    }

    private func appendConversationTurn(_ turn: ConversationTurn) {
        conversationHistory.append(turn)
        if conversationHistory.count > maxConversationTurns {
            conversationHistory = Array(conversationHistory.suffix(maxConversationTurns))
        }
    }

    private func historyText(for text: String, image: UIImage?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if image != nil {
            return trimmed.isEmpty ? "[Photo attached]" : "[Photo attached] \(trimmed)"
        }
        return trimmed
    }

    private func todayEntriesForAssistant() -> [CustomHealthEntry] {
        let cal = Calendar.current
        return CustomHealthStore.shared.entries
            .filter { cal.isDateInToday($0.date) }
            .sorted {
                if $0.date == $1.date { return $0.id.uuidString < $1.id.uuidString }
                return $0.date < $1.date
            }
    }

    private func todayEntryRefMap(entries: [CustomHealthEntry]? = nil) -> [String: UUID] {
        let ordered = entries ?? todayEntriesForAssistant()
        return Dictionary(uniqueKeysWithValues: ordered.enumerated().map { idx, entry in
            ("E\(idx + 1)", entry.id)
        })
    }

    private func formattedTodayActionLog() -> String {
        let entries = todayEntriesForAssistant()
        let isZh = currentLanguageCode == "zh"
        guard !entries.isEmpty else {
            return isZh ? "今日日志为空。" : "Today's log is empty."
        }

        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "h:mm a"
        let refMap = Dictionary(uniqueKeysWithValues: todayEntryRefMap(entries: entries).map { ($1, $0) })
        let groups = groupedTodayEntries(entries)

        var lines = [
            isZh
                ? "今日日志（删除/更新/细化时请使用精确的 [E#] 引用）："
                : "Today's log (use the exact [E#] refs for delete/update/refine):"
        ]
        for (index, group) in groups.enumerated() {
            let hierarchy = hierarchyNodes(for: group)
            let headerNode = preferredHeaderNode(from: hierarchy) ?? hierarchy.first
            let header = headerNode?.entry ?? group.first!
            let groupRef = "G\(index + 1)"
            lines.append("  [\(groupRef)] \(timeFmt.string(from: header.date)) – \(header.category): \(header.title) \(header.value)")
            if let headerNode {
                appendHierarchyLines(
                    from: headerNode,
                    into: &lines,
                    refMap: refMap,
                    indentLevel: 2,
                    skipCurrentEntry: true
                )
                for sibling in hierarchy where sibling.entry.id != headerNode.entry.id {
                    appendHierarchyLines(
                        from: sibling,
                        into: &lines,
                        refMap: refMap,
                        indentLevel: 2,
                        skipCurrentEntry: false
                    )
                }
            } else {
                for entry in group {
                    guard let ref = refMap[entry.id] else { continue }
                    var line = "    [\(ref)] \(entry.category): \(entry.title) \(entry.value)"
                    if let notes = entry.notes, !notes.isEmpty { line += " (\(notes))" }
                    lines.append(line)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private struct LogHierarchyNode {
        let entry: CustomHealthEntry
        var children: [LogHierarchyNode]
    }

    private func groupedTodayEntries(_ entries: [CustomHealthEntry]) -> [[CustomHealthEntry]] {
        var grouped: [String: [CustomHealthEntry]] = [:]
        var order: [String] = []

        for entry in entries {
            let key = entry.groupID?.uuidString ?? entry.id.uuidString
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(entry)
        }

        let datedGroups = order.compactMap { key -> (Date, [CustomHealthEntry])? in
            guard let groupEntries = grouped[key]?.sorted(by: { $0.date < $1.date }) else { return nil }
            return (groupEntries.first?.date ?? Date(), groupEntries)
        }

        return datedGroups
            .sorted { $0.0 < $1.0 }
            .map(\.1)
    }

    private func hierarchyNodes(for entries: [CustomHealthEntry]) -> [LogHierarchyNode] {
        let sortedEntries = entries.sorted {
            if $0.date == $1.date { return $0.id.uuidString < $1.id.uuidString }
            return $0.date < $1.date
        }
        let titleIndex = Dictionary(grouping: sortedEntries, by: { normalizedSearchText($0.title) })
        let childGroups = Dictionary(grouping: sortedEntries.filter { entry in
            guard let parentTitle = entry.parentTitle else { return false }
            return titleIndex[normalizedSearchText(parentTitle)] != nil
        }, by: { normalizedSearchText($0.parentTitle ?? "") })

        func buildNode(_ entry: CustomHealthEntry, visited: inout Set<UUID>) -> LogHierarchyNode {
            guard !visited.contains(entry.id) else {
                return LogHierarchyNode(entry: entry, children: [])
            }
            visited.insert(entry.id)
            let key = normalizedSearchText(entry.title)
            let children = (childGroups[key] ?? [])
                .sorted {
                    if $0.date == $1.date { return $0.id.uuidString < $1.id.uuidString }
                    return $0.date < $1.date
                }
                .map { buildNode($0, visited: &visited) }
            return LogHierarchyNode(entry: entry, children: children)
        }

        let roots = sortedEntries.filter { entry in
            guard let parentTitle = entry.parentTitle else { return true }
            return titleIndex[normalizedSearchText(parentTitle)] == nil
        }

        var visited = Set<UUID>()
        return roots.map { buildNode($0, visited: &visited) }
    }

    private func preferredHeaderNode(from roots: [LogHierarchyNode]) -> LogHierarchyNode? {
        roots.first {
            let nodeType = normalizedFoodNodeType(for: $0.entry)
            return nodeType == "meal" || nodeType == "product" || nodeType == "event" || nodeType == "food_item"
        } ?? roots.first
    }

    private func appendHierarchyLines(
        from node: LogHierarchyNode,
        into lines: inout [String],
        refMap: [UUID: String],
        indentLevel: Int,
        skipCurrentEntry: Bool
    ) {
        if !skipCurrentEntry, let ref = refMap[node.entry.id] {
            let indentation = String(repeating: "  ", count: indentLevel)
            var line = "\(indentation)[\(ref)] \(node.entry.category): \(node.entry.title) \(node.entry.value)"
            if let notes = node.entry.notes, !notes.isEmpty { line += " (\(notes))" }
            lines.append(line)
        }

        for child in node.children {
            appendHierarchyLines(
                from: child,
                into: &lines,
                refMap: refMap,
                indentLevel: indentLevel + 1,
                skipCurrentEntry: false
            )
        }
    }

    private func headerEntry(in entries: [CustomHealthEntry]) -> CustomHealthEntry {
        if let firstSummary = entries.first(where: {
            let type = normalizedFoodNodeType(for: $0)
            return type == "meal" || type == "product" || type == "event" || !isDetailEntry($0)
        }) {
            return firstSummary
        }
        return entries.first!
    }

    private func isDetailEntry(_ entry: CustomHealthEntry) -> Bool {
        if normalizedFoodNodeType(for: entry) == "nutrition" { return true }
        if isFoodNutritionEntry(entry) { return true }
        if isSupplementCategory(entry.category) && isLikelySupplementIngredientTitle(entry.title) { return true }
        return false
    }

    private func matchingEntryIDs(for query: String, in entries: [CustomHealthEntry]) -> [UUID] {
        let needle = normalizedSearchText(query)
        let canonicalNeedle = canonicalEntryTitleKey(category: "", title: query)
        guard !needle.isEmpty else { return [] }

        let matches = entries.filter { entry in
            let title = normalizedSearchText(entry.title)
            let category = normalizedSearchText(entry.category)
            let value = normalizedSearchText(entry.value)
            let notes = normalizedSearchText(entry.notes ?? "")
            let canonicalTitle = canonicalEntryTitleKey(category: entry.category, title: entry.title)
            let canonicalCategory = canonicalEntryCategoryKey(entry.category)

            return title.contains(needle)
                || needle.contains(title)
                || category.contains(needle)
                || value.contains(needle)
                || notes.contains(needle)
                || canonicalTitle == canonicalNeedle
                || canonicalCategory == canonicalNeedle
        }

        return matches.sorted { $0.date > $1.date }.map(\.id)
    }

    private func normalizedSearchText(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func expandedGroupEntryIDs(for ids: Set<UUID>, in entries: [CustomHealthEntry]) -> Set<UUID> {
        guard !ids.isEmpty else { return [] }

        var expanded = ids
        let selectedGroupIDs = Set(entries.compactMap { entry -> UUID? in
            guard ids.contains(entry.id) else { return nil }
            return entry.groupID
        })

        guard !selectedGroupIDs.isEmpty else { return expanded }

        for entry in entries {
            if let groupID = entry.groupID, selectedGroupIDs.contains(groupID) {
                expanded.insert(entry.id)
            }
        }
        return expanded
    }

    private func primaryCategory(for action: ChatLogAction) -> String? {
        switch action {
        case .log(let entries), .refine(_, _, let entries):
            return entries.first?.category.lowercased()
        case .delete, .update, .saveUserContext:
            return nil
        }
    }
}
