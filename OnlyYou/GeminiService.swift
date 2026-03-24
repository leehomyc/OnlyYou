import Foundation
import UIKit

enum AIServiceError: LocalizedError {
    case emptyResponse
    case notConfigured
    case apiError(String)
    var errorDescription: String? {
        switch self {
        case .emptyResponse:
            return "The AI model returned an empty response. Please try again."
        case .notConfigured:
            return GeminiService.configurationRequiredMessage
        case .apiError(let msg):
            return "AI provider error: \(msg)"
        }
    }
}

struct ChatResponse {
    let text: String
    let suggestions: [String]
}

struct HealthChatResult {
    let text: String
    let suggestions: [String]
    let action: ChatLogAction?
    let contextSaves: [String]
}

enum ChatLogAction {
    case log([CustomHealthEntry])
    case delete(entryRefs: [String], matchTitle: String?)
    case update(entryRef: String?, matchTitle: String?, newValue: String)
    case refine(entryRefs: [String], matchTitle: String?, entries: [CustomHealthEntry])
    case saveUserContext(String)
}

struct ConversationTurn {
    let role: String   // "user" or "model"
    let text: String
}

// MARK: - Health Image Analysis

struct HealthImageAnalysis {
    enum ImageType: String {
        case foodPhoto          = "food_photo"
        case nutritionLabel     = "nutrition_label"
        case labReport          = "lab_report"
        case weightScale        = "weight_scale"
        case bodyComposition    = "body_composition"
        case supplementLabel    = "supplement_label"
        case wellnessTreatment  = "wellness_treatment"
        case injectionRecord    = "injection_record"
        case waterIntake        = "water_intake"
        case other

        var displayName: String {
            switch self {
            case .foodPhoto:         return "Food Photo"
            case .nutritionLabel:    return "Nutrition Label"
            case .labReport:         return "Lab Report"
            case .weightScale:       return "Weight Scale"
            case .bodyComposition:   return "Body Composition"
            case .supplementLabel:   return "Supplement Label"
            case .wellnessTreatment: return "Wellness Treatment"
            case .injectionRecord:   return "Injection Record"
            case .waterIntake:       return "Water Intake"
            case .other:             return "Other"
            }
        }
    }

    struct CustomEntryData {
        let category: String
        let title: String
        let value: String
        let notes: String?
        let normalRange: String?
        let parentTitle: String?
        let nodeType: String?
    }

    let imageType: ImageType
    let description: String
    let confidence: String
    let notes: String?
    var customEntries: [CustomEntryData] = []
    var dietaryEnergy: Double?
    var dietaryProtein: Double?
    var dietaryCarbohydrates: Double?
    var dietaryFatTotal: Double?
    var dietaryFiber: Double?
    var dietarySugar: Double?
    var dietaryFatSaturated: Double?
    var dietarySodium: Double?
    var dietaryCholesterol: Double?
    var dietaryWater: Double?
    var bodyMass: Double?
    var bodyFatPercentage: Double?
    var bloodGlucose: Double?
    var bloodPressureSystolic: Double?
    var bloodPressureDiastolic: Double?

    var extractedItems: [(label: String, value: String)] {
        var items: [(label: String, value: String)] = []
        if let v = dietaryEnergy        { items.append(("Calories",         "\(Int(v)) kcal")) }
        if let v = dietaryProtein       { items.append(("Protein",           "\(v) g")) }
        if let v = dietaryCarbohydrates { items.append(("Carbohydrates",     "\(v) g")) }
        if let v = dietaryFatTotal      { items.append(("Fat",               "\(v) g")) }
        if let v = dietaryFiber         { items.append(("Fiber",             "\(v) g")) }
        if let v = dietarySugar         { items.append(("Sugar",             "\(v) g")) }
        if let v = dietaryFatSaturated  { items.append(("Saturated Fat",     "\(v) g")) }
        if let v = dietarySodium        { items.append(("Sodium",            "\(Int(v)) mg")) }
        if let v = dietaryCholesterol   { items.append(("Cholesterol",       "\(Int(v)) mg")) }
        if let v = dietaryWater         { items.append(("Water",             "\(Int(v)) mL")) }
        if let v = bodyMass             { items.append(("Weight",            "\(v) kg")) }
        if let v = bodyFatPercentage    { items.append(("Body Fat",          "\(v)%")) }
        if let v = bloodGlucose         { items.append(("Blood Glucose",     "\(Int(v)) mg/dL")) }
        if let s = bloodPressureSystolic, let d = bloodPressureDiastolic {
            items.append(("Blood Pressure", "\(Int(s))/\(Int(d)) mmHg"))
        }
        for entry in customEntries      { items.append((entry.title, entry.value)) }
        return items
    }
}

struct GeminiService {
    static let defaultProvider: AIProvider = .gemini
    private static let maxConversationTurnsPerPrompt = 24
    private static let maxRecentTreatmentSummaryItemsForPrompt = 12
    private static let maxRecentTreatmentChronologyItemsForPrompt = 24
    private static let maxRecentNutritionEntriesForPrompt = 20
    private static let maxRecentOtherEntriesForPrompt = 12
    private static let maxScanLogHistoricalEntriesForPrompt = 8

    struct ModelOption: Identifiable, Equatable {
        let id: String
        let provider: AIProvider

        var displayName: String { id }
    }

    private enum MessageRole {
        case user
        case assistant
    }

    private enum ResponseFormat {
        case text
        case json

        var geminiMimeType: String {
            switch self {
            case .text:
                return "text/plain"
            case .json:
                return "application/json"
            }
        }
    }

    private enum OutputBudget {
        case dashboardTips
        case scanLogStarter
        case reportScores
        case report
        case reportChat
        case photoChat
        case metricAnalysis
        case scoreTrend
        case sectionScore
        case translation
        case healthAssistant
        case polishTodayLog
        case polishPersonalContext
        case postLogFollowUp
        case analyzeText
        case analyzeImage
        case normalizeEntries
    }

    private struct AIRequestMessage {
        let role: MessageRole
        let text: String
        let imageData: Data?
    }

    private struct ReportScoreCard {
        let overall: Int
        let activity: Int
        let heart: Int
        let body: Int
        let sleep: Int
        let nutrition: Int
        let supplements: Int
        let mindfulness: Int

        func score(for sectionID: String) -> Int? {
            switch sectionID {
            case "overall": return overall
            case "activity": return activity
            case "heart": return heart
            case "body": return body
            case "sleep": return sleep
            case "nutrition": return nutrition
            case "custom-supplements": return supplements
            case "mindfulness": return mindfulness
            default: return nil
            }
        }

        func fixedHeadingBlock() -> String {
            """
            ## Fixed AI Scorecard
            These scores were generated in a separate neutral scoring pass and MUST stay exactly the same regardless of personality or tone.
            - Overall Health Score — \(overall)/10
            - Activity & Movement — \(activity)/10
            - Heart & Cardiovascular Health — \(heart)/10
            - Body Composition & Weight — \(body)/10
            - Sleep Quality & Recovery — \(sleep)/10
            - Nutrition Deep-Dive — \(nutrition)/10
            - Supplement & Wellness Schedule — \(supplements)/10
            - Mindfulness & Mental Wellness — \(mindfulness)/10
            """
        }
    }

    private struct ReportScoreJSONResponse: Decodable {
        let overall: Int
        let activity: Int
        let heart: Int
        let body: Int
        let sleep: Int
        let nutrition: Int
        let supplements: Int
        let mindfulness: Int
    }

    private struct ProviderConfiguration {
        let provider: AIProvider
        let modelID: String
        let apiKey: String
    }

    static let activeProviderStorageKey = "selectedAIProviderID"

    private static let modelsByProvider: [AIProvider: [ModelOption]] = [
        .gemini: [
            ModelOption(id: "gemini-3.1-pro-preview", provider: .gemini),
            ModelOption(id: "gemini-3.1-flash-lite-preview", provider: .gemini),
            ModelOption(id: "gemini-3-flash-preview", provider: .gemini)
        ],
        .chatgpt: [
            ModelOption(id: "gpt-5.4", provider: .chatgpt),
            ModelOption(id: "gpt-5.4-mini", provider: .chatgpt),
            ModelOption(id: "gpt-5.4-nano", provider: .chatgpt)
        ],
        .claude: [
            ModelOption(id: "claude-opus-4-6", provider: .claude),
            ModelOption(id: "claude-sonnet-4-6", provider: .claude),
            ModelOption(id: "claude-haiku-4-5-20251001", provider: .claude)
        ]
    ]

    static func availableModels(for provider: AIProvider) -> [ModelOption] {
        modelsByProvider[provider] ?? []
    }

    static func modelStorageKey(for provider: AIProvider) -> String {
        "aiModelID.\(provider.rawValue)"
    }

    static func defaultModelID(for provider: AIProvider) -> String {
        availableModels(for: provider).first?.id ?? ""
    }

    static func storedModelID(for provider: AIProvider) -> String {
        let stored = UserDefaults.standard.string(forKey: modelStorageKey(for: provider)) ?? defaultModelID(for: provider)
        return availableModels(for: provider).contains(where: { $0.id == stored })
            ? stored
            : defaultModelID(for: provider)
    }

    static func setStoredModelID(_ modelID: String, for provider: AIProvider) {
        guard availableModels(for: provider).contains(where: { $0.id == modelID }) else { return }
        UserDefaults.standard.set(modelID, forKey: modelStorageKey(for: provider))
    }

    static func apiKey(for provider: AIProvider) -> String {
        KeychainStore.string(for: provider.rawValue) ?? ""
    }

    static func setAPIKey(_ apiKey: String, for provider: AIProvider) {
        KeychainStore.set(apiKey, for: provider.rawValue)
    }

    static func hasAPIKey(for provider: AIProvider) -> Bool {
        !apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func setSelectedProvider(_ provider: AIProvider) {
        guard hasAPIKey(for: provider) else { return }
        UserDefaults.standard.set(provider.rawValue, forKey: activeProviderStorageKey)
    }

    @discardableResult
    static func normalizeSelection() -> AIProvider? {
        if let storedRaw = UserDefaults.standard.string(forKey: activeProviderStorageKey),
           let stored = AIProvider(rawValue: storedRaw),
           hasAPIKey(for: stored) {
            return stored
        }

        let fallbackOrder = [defaultProvider] + AIProvider.allCases.filter { $0 != defaultProvider }
        if let fallback = fallbackOrder.first(where: { hasAPIKey(for: $0) }) {
            UserDefaults.standard.set(fallback.rawValue, forKey: activeProviderStorageKey)
            return fallback
        }

        return nil
    }

    static var activeProvider: AIProvider? {
        normalizeSelection()
    }

    static var modelDisplayName: String {
        currentConfiguration?.modelID ?? "Not configured"
    }

    static var providerDisplayName: String {
        currentConfiguration?.provider.displayName ?? "Not configured"
    }

    static var engineDisplayName: String {
        currentConfiguration.map { "\($0.provider.displayName) · \($0.modelID)" } ?? "Not configured"
    }

    static var configurationRequiredMessage: String {
        let isZh = (UserDefaults.standard.string(forKey: "appLanguage") ?? "en") == "zh"
        return isZh
            ? "请先前往“设置”，输入 API Key，并选择要使用的 AI 模型，然后再开始聊天或生成报告。"
            : "Open Settings first, add your API key, and choose an AI model before using chat or reports."
    }

    static var isConfigured: Bool { currentConfiguration != nil }

    static func configurationPromptIfNeeded() -> ChatResponse? {
        guard currentConfiguration == nil else { return nil }
        return ChatResponse(text: configurationRequiredMessage, suggestions: [])
    }

    private static var currentConfiguration: ProviderConfiguration? {
        guard let provider = normalizeSelection() else { return nil }
        let key = apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return ProviderConfiguration(
            provider: provider,
            modelID: storedModelID(for: provider),
            apiKey: key
        )
    }

    /// Prepended to every system instruction when Chinese is selected
    private static var langPrefix: String {
        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? "en"
        return lang == "zh"
            ? "IMPORTANT: Respond entirely in Simplified Chinese (简体中文). All text, analysis, labels, and suggestions must be in Chinese.\n\n"
            : ""
    }

    private static var isZhLanguage: Bool {
        (UserDefaults.standard.string(forKey: "appLanguage") ?? "en") == "zh"
    }

    /// Returns the AI name + full personality/tone block to inject into every system prompt.
    private static func personalityInstruction(userName: String) -> String {
        let store = AIPersonalityStore.shared
        let toneBlock = store.personalityInstruction(userName: userName)
        // If a personality tone is active, the tone block already contains the full identity lock — don't duplicate.
        // For normal tone, just inject the name identity.
        if toneBlock.isEmpty {
            let aiName = store.aiName
            return "\n\nYour name is \(aiName). Refer to yourself as \(aiName) naturally in conversation."
        }
        return toneBlock + """

        Tone Consistency Rules:
        - The active personality above is mandatory in EVERY visible sentence.
        - Do not switch into a generic health-app, parser, or assistant voice halfway through a reply.
        - Keep one coherent register across the whole message, including explanations, bullet points, clarifying questions, confirmation asks, follow-up suggestions, and JSON text fields.
        - If you need to mention logging, profile memory, or confirmation, do it in the same active personality rather than neutral UI copy.
        """
    }

    /// Today's date as ISO 8601 string (YYYY-MM-DD), used in AI prompts for past-date calculations.
    static var isoToday: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: Date())
    }

    /// Current time, time-of-day health context, and weather — injected into every AI prompt.
    private static var environmentContext: String {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: Date())
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "h:mm a"
        let timeStr = timeFmt.string(from: now)
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "EEEE, MMM d, yyyy"
        let dateStr = dateFmt.string(from: now)
        let timezone = TimeZone.current.identifier

        let period: String
        let timeAdvice: String
        let timingGuardrail: String
        switch hour {
        case 5..<9:
            period = "morning"
            timeAdvice = "good time for exercise or a mindful, protein-rich breakfast to start the day"
            timingGuardrail = "It is morning, so do not talk as if it were lunch time, evening, or close to sleep."
        case 9..<12:
            period = "late morning"
            timeAdvice = "energy is typically high — great for focused activity or a mid-morning snack if needed"
            timingGuardrail = "It is late morning, so do not talk as if it were afternoon, dinner time, or close to sleep."
        case 12..<14:
            period = "midday"
            timeAdvice = "meal time — aim for a balanced, protein-rich lunch; stay hydrated"
            timingGuardrail = "It is midday, so do not talk as if it were evening or close to sleep."
        case 14..<17:
            period = "afternoon"
            timeAdvice = "consider a short walk or stretch if sedentary; a small snack can maintain energy"
            timingGuardrail = "It is afternoon, so do NOT describe it as evening, late night, or close to sleep unless the user explicitly says they are about to nap or go to bed unusually early."
        case 17..<20:
            period = "early evening"
            timeAdvice = "wind down from the day; ideal for a light dinner at least 3 hours before bed"
            timingGuardrail = "It is early evening, so dinner and light wind-down guidance may fit, but do not act as if it is already bedtime unless the user says so."
        case 20..<22:
            period = "evening"
            timeAdvice = "wind-down time — avoid heavy meals, caffeine, and bright screens to protect sleep quality"
            timingGuardrail = "It is evening, so bedtime-oriented advice can be relevant, but still distinguish evening from late night."
        default:
            period = "late night"
            timeAdvice = "prioritise sleep; avoid eating — the body is in overnight repair mode"
            timingGuardrail = "It is late night, so sleep-protective advice is appropriate."
        }

        var ctx = "Current local date/time: \(dateStr), \(timeStr) (\(period), timezone: \(timezone)) — \(timeAdvice). \(timingGuardrail)"

        let tempStr = UserDefaults.standard.string(forKey: "weatherTempString") ?? ""
        let weatherDesc = UserDefaults.standard.string(forKey: "weatherDescription") ?? ""
        if !tempStr.isEmpty, !weatherDesc.isEmpty {
            ctx += " Outside weather: \(tempStr), \(weatherDesc)."
            let code = UserDefaults.standard.integer(forKey: "weatherCode")
            let isGoodOutdoor = [0, 1, 2].contains(code) && hour >= 6 && hour < 20
            let isBadOutdoor  = [45, 48, 51, 53, 55, 61, 63, 65, 71, 73, 75, 80, 81, 82, 95].contains(code)
            if isGoodOutdoor {
                ctx += " Excellent conditions for outdoor activity — factor this into exercise recommendations."
            } else if isBadOutdoor {
                ctx += " Wet or stormy outside — recommend indoor alternatives for any exercise suggestions."
            }
        } else {
            ctx += " Live weather data is currently unavailable — do not invent weather conditions."
        }
        return ctx
    }

    /// Hard guardrails so time-aware advice does not drift away from the actual current hour.
    private static var strictRealtimeGroundingGuidance: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let periodRule: String
        switch hour {
        case 5..<12:
            periodRule = "The current period is morning / late morning."
        case 12..<17:
            periodRule = "The current period is midday / afternoon."
        case 17..<20:
            periodRule = "The current period is early evening."
        case 20..<24, 0..<5:
            periodRule = "The current period is evening / night."
        default:
            periodRule = "Use the current hour above exactly as given."
        }

        return """
        Real-time grounding rules:
        - The Current Time & Environment block above is authoritative for THIS turn.
        - \(periodRule)
        - Before mentioning breakfast, lunch, dinner, bedtime, late night, or "close to sleep", verify that it matches the current hour.
        - If the current period is midday or afternoon, do NOT describe it as close to sleep time unless the user explicitly says they are about to nap or go to bed.
        - Keep time and weather actively in mind on every turn. Mention them whenever they materially change the advice, but never invent or contradict them.
        """
    }

    /// Tells the model how to judge cumulative daily metrics at the current hour.
    private static var timeOfDayNormalizationGuidance: String {
        let hour = Calendar.current.component(.hour, from: Date())

        switch hour {
        case 4..<10:
            return "Time-aware interpretation: it is still early in the day, so low cumulative totals for water, steps, calories, stand hours, or exercise may be completely normal so far. Do not treat near-zero morning totals as failures just because the user recently woke up."
        case 10..<15:
            return "Time-aware interpretation: it is mid-day, so judge cumulative totals like water, steps, meals, and activity as progress so far toward a full-day target, not as if the day were already complete."
        case 15..<20:
            return "Time-aware interpretation: it is later in the day, so cumulative totals should show meaningful progress by now, but still consider whether there is enough time left today to catch up before calling something inadequate."
        default:
            return "Time-aware interpretation: it is evening or night, so it is more reasonable to compare cumulative totals against full-day expectations, while still considering whether more intake or activity tonight would actually be wise."
        }
    }

    /// Tells the model to weight recent evidence much more heavily than older background history.
    private static var recencyPriorityGuidance: String {
        """
        Recency-priority rules:
        - Weight evidence in this order: (1) today's current metrics, today's log, and the newest user message, (2) yesterday and the most recent readings, (3) older history only as background trend context.
        - If older history conflicts with today's or yesterday's evidence, prioritise the newest reliable data.
        - When you describe a trend, start with the most recent movement first (today vs yesterday, or the newest readings), then briefly widen to older context only if it materially changes the interpretation.
        - Do not let distant historical data dominate the advice unless it still clearly matters now.
        - Mention older snapshots or logs sparingly and only when they explain a meaningful trend, risk, or recurring pattern relevant to the current turn.
        """
    }

    // MARK: - Dashboard Tips

    /// Generates 3 ultra-short personalised tips for the dashboard header.
    /// Called on dashboard load / refresh, so keep it short and highly contextual.
    static func generateDashboardTips(
        sections: [HealthSection],
        profile: UserProfile?,
        healthHistory: String,
        language: String
    ) async throws -> [(icon: String, text: String)] {
        let isZh = language == "zh"
        let langNote = isZh ? "IMPORTANT: All tip text must be in Chinese (Simplified). 用简体中文写所有提示。" : ""
        let name = resolvedName(profile?.name)
        let todayLog = DailyChatStore.formattedTodayLog()
        let todayTreatmentCoverage = formatTodayTreatmentCoverage()
        let todayCoveredConcepts = formatTodayCoveredReminderConcepts()
        let customLog = formatCustomEntries()
        let treatmentSchedule = formatTreatmentSchedule(profile: profile)
        let richHistory = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()
        let prompt = """
        \(langNote)\(personalityInstruction(userName: name))
        You are a terse health coach. Generate exactly 3 ultra-short, hyper-personalised health tips for right now.
        Your personality (above) MUST flavour the word choice and tone of every tip — even within the 4–7 word limit.

        ## Now
        \(environmentContext)
        \(strictRealtimeGroundingGuidance)
        \(timeOfDayNormalizationGuidance)
        \(recencyPriorityGuidance)

        ## Profile
        \(profile?.summary ?? "No profile.")

        ## Today's Metrics
        \(formatSections(sections))

        ## Today's Logged Items (with timestamps)
        \(todayLog.isEmpty ? "Nothing logged yet today." : todayLog)

        ## Today's Supplement / Medication / Treatment Entries (main rows + subentries)
        \(todayTreatmentCoverage)

        ## Already Covered Reminder Concepts In Today's Log
        \(todayCoveredConcepts)

        ## Supplement & Treatment History
        \(customLog.isEmpty ? "None." : customLog)

        ## Treatment Reminders
        \(treatmentSchedule.isEmpty ? "None." : treatmentSchedule)

        ## Health History (Past Week → Earliest)
        \(String(richHistory.prefix(3000)))

        ## Rules — STRICTLY FOLLOW
        - Each tip: 4–7 words MAX. Imagine a push-notification. No full sentences.
        - Use real numbers from the data (e.g. "Only 600 mL logged" not "drink more")
        - If Today's Logged Items has recent entries, surface the most recent one in at least one tip.
        - Cross-reference conditions & meds (e.g. "Biktarvy — logged today?" for HIV)
        - React to the exact hour + weather (e.g. "Bed in 30 min — it's 10 PM")
        - Interpret cumulative metrics relative to the current time of day. Example: just after waking up, low water, low steps, or no meal logged yet may be normal and should not sound like a failure.
        - Avoid premature criticism early in the day. Prefer progress-aware nudges like "start hydration now" over harsh phrasing like "water far too low" when the low total is expected at this hour.
        - Think holistically about what the user has ALREADY covered today. If today's log shows a supplement/treatment through a main product row, ingredient row, or a semantically equivalent compound/effect, do NOT tip them to take/log the same thing again.
        - Use effect-level reasoning, not just exact names. Example: milk thistle, silymarin, NAC, glutathione, or TUDCA all count as liver-support coverage today.
        - If the coverage is ambiguous, avoid an overdue-style tip and pick a different nudge.
        - No generic advice. Every tip must be impossible to give without the user's data.

        Respond ONLY with valid JSON — no markdown, no extra text:
        [
          {"icon": "<SF Symbol>", "text": "<4–7 words>"},
          {"icon": "<SF Symbol>", "text": "<4–7 words>"},
          {"icon": "<SF Symbol>", "text": "<4–7 words>"}
        ]

        Allowed SF Symbols: drop.fill, fork.knife, figure.run, figure.walk, bed.double.fill, moon.fill, pills.fill, sun.max.fill, heart.fill, bolt.fill, brain.head.profile, syringe.fill, chart.bar.fill, exclamationmark.circle.fill, flame.fill, wind, thermometer.medium, checkmark.circle.fill
        """

        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.dashboardTips),
            format: .json
        )
        let json = extractedJSONArrayString(from: raw)
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([[String: String]].self, from: data),
              !decoded.isEmpty
        else { throw AIServiceError.emptyResponse }

        let tips = Array(decoded.prefix(3).compactMap { d -> (String, String)? in
            guard let icon = d["icon"], let text = d["text"] else { return nil }
            return (icon, text)
        })
        return tips
    }

    static func generateScanLogStarterReminder(
        sections: [HealthSection],
        profile: UserProfile?,
        healthHistory: String,
        language: String
    ) async throws -> (reminder: String, suggestions: [String]) {
        let isZh = language == "zh"
        let langNote = isZh ? "IMPORTANT: All output text must be in Simplified Chinese (简体中文)." : ""
        let name = resolvedName(profile?.name)
        let todayLog = DailyChatStore.formattedTodayLog()
        let logHistory = DailyChatStore.formattedLogHistory()
        let treatmentSchedule = formatTreatmentSchedule(profile: profile)
        let todayTreatmentCoverage = formatTodayTreatmentCoverage()
        let todayCoveredConcepts = formatTodayCoveredReminderConcepts()
        let customLog = formatCustomEntries()
        let variationSeed = UUID().uuidString
        let richHistory = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()

        let prompt = """
        \(langNote)\(personalityInstruction(userName: name))
        You are \(name)'s health assistant inside the Scan & Log tab.

        Your personality (above) MUST come through — sound like YOU, not a generic health app.

        ## Now
        \(environmentContext)
        \(strictRealtimeGroundingGuidance)
        \(timeOfDayNormalizationGuidance)
        \(recencyPriorityGuidance)

        ## Variation Seed
        \(variationSeed)

        ## Profile
        \(profile?.summary ?? "No profile provided.")

        ## Today's Metrics
        \(formatSections(sections))

        ## Today's Logged Items (with timestamps — most recent first)
        \(todayLog.isEmpty ? "Nothing logged yet today." : todayLog)

        ## Today's Supplement / Medication / Treatment Entries (main rows + subentries)
        \(todayTreatmentCoverage)

        ## Already Covered Reminder Concepts In Today's Log
        \(todayCoveredConcepts)

        ## Recent Log History (today + yesterday)
        \(logHistory)

        ## Treatment / Procedure / Supplement History
        \(customLog.isEmpty ? "No custom history." : customLog)

        ## Treatment Reminders
        \(treatmentSchedule.isEmpty ? "None." : treatmentSchedule)

        ## Health History (Past Week → Earliest)
        \(String(richHistory.prefix(3000)))

        ## Output Rules
        Return ONLY valid JSON:
        {
          "reminder": "one short reminder",
          "suggestions": ["suggestion 1", "suggestion 2", "suggestion 3"]
        }

        Reminder rules:
        - Exactly 1 sentence.
        - Keep it SHORT: 8–20 words in English, or about 8–28 Chinese characters.
        - No greeting, no self-introduction, no role explanation, no pet-name preamble, no emotional monologue.
        - Personality may affect word choice, but NEVER the length limit.
        - Mix it up: It is fine to occasionally remind about water, ask about lunch, or prompt basic logging, but ensure high diversity so it doesn't always default to the same questions.
        - Act like an insightful health analyst. Freely mix basic gentle reminders with highly personalized, creative, or advanced nudges based on:
          1. A noticeable trend or gap in their long-term health history (sleep, HRV, exercise patterns).
          2. A specific condition, goal, or schedule in their Profile.
          3. An interesting correlation between yesterday's events and today's metrics.
        - If an item appears anywhere in Today's Supplement / Medication / Treatment Entries, whether as the main row or a subentry/ingredient row, treat it as ALREADY LOGGED TODAY.
        - Think holistically at the purpose/effect level, not just exact product names. If today's log shows ingredients, active compounds, or nutrition rows that usually serve the same role as a reminder, count that reminder as already covered today. Example: milk thistle / silymarin / NAC / glutathione / TUDCA all count as liver-support coverage.
        - Never remind the user to take/log the same supplement, medication, or treatment again if it already appears in today's log coverage.
        - If there is any real ambiguity about whether a reminder concept is already covered today, do NOT push that reminder. Pick a different nudge.
        - No bullets, markdown, labels, quotes, or emojis inside the reminder.

        Suggestion rules:
        - Exactly 3 suggestions.
        - Each suggestion should sound like something the USER would tap next.
        - Keep them concise and natural.
        - CRITICAL: The 3 suggestions MUST be highly diverse and creative. Do NOT output 3 similar logging options. Force variety using this EXACT structure:
          1. Suggestion 1: Check in on a SPECIFIC recent event, biometric metric, or timeline gap (e.g., "My sleep was low yesterday, what should I do?", "Why is my HRV dropping?").
          2. Suggestion 2: A highly personalized question explicitly tied to a condition or goal in their Profile (e.g., "Any tips for my joint pain after yesterday's run?", "What's a good low-purine dinner tonight?").
          3. Suggestion 3: A fun, advanced, or unexpected health insight request based on their history or current metrics (e.g., "Can you analyze how my coffee timing affects my deep sleep?", "What's an unusual metric trend you noticed?").
        \(isZh ? "- Write both reminder and suggestions in Chinese." : "")
        """

        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.scanLogStarter),
            format: .json
        )
        let decoded = decodedJSONObject(ScanLogStarterJSONResponse.self, from: raw)

        let reminderRaw = normalizedStarterReminder(
            decoded?.reminder
                ?? bestEffortJSONStringValue(forKey: "reminder", in: raw)
                ?? fallbackStarterReminder(language: language, hasTodayLog: !todayLog.isEmpty)
        )
        let finalReminder = starterReminderMentionsTodayLoggedTreatment(reminderRaw)
            ? fallbackStarterReminder(
                language: language,
                hasTodayLog: !todayLog.isEmpty
            )
            : reminderRaw
        let suggestions = (decoded?.suggestions ?? bestEffortStringArrayValue(forKey: "suggestions", in: raw))
            .map { sanitizedModelText($0) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .map { String($0) }

        guard !finalReminder.isEmpty else { throw AIServiceError.emptyResponse }
        return (reminder: finalReminder, suggestions: suggestions)
    }

    // MARK: - Report Generation

    private static func reportHeadingTitle(for sectionID: String) -> String? {
        switch sectionID {
        case "overall": return "Overall Health Score"
        case "activity": return "Activity & Movement"
        case "heart": return "Heart & Cardiovascular Health"
        case "body": return "Body Composition & Weight"
        case "sleep": return "Sleep Quality & Recovery"
        case "nutrition": return "Nutrition Deep-Dive"
        case "custom-supplements": return "Supplement & Wellness Schedule"
        case "mindfulness": return "Mindfulness & Mental Wellness"
        default: return nil
        }
    }

    private static func reportHeadingTemplate(sectionID: String, scoreCard: ReportScoreCard?) -> String {
        guard let title = reportHeadingTitle(for: sectionID) else { return "## Unknown Section — X/10" }
        if let score = scoreCard?.score(for: sectionID) {
            return "## \(title) — \(score)/10"
        }
        return "## \(title) — X/10"
    }

    private static func clampScore(_ value: Int) -> Int {
        min(max(value, 1), 10)
    }

    private static func generateReportScoreCard(
        sections: [HealthSection],
        profile: UserProfile?,
        history: String,
        todayLog: String,
        logHistory: String,
        customLog: String,
        treatmentSchedule: String
    ) async throws -> ReportScoreCard {
        let prompt = """
        You are a neutral health scoring engine. Return only JSON.

        Score the user's current health day using ONLY the health data below. These scores must NOT be affected by writing style, assistant personality, tone, or emotional framing. The same data should produce the same scores regardless of whether the assistant later sounds romantic, sarcastic, witty, or clinical.

        \(timeOfDayNormalizationGuidance)
        \(recencyPriorityGuidance)

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## Historical Health Data
        \(history.isEmpty ? "No prior readings yet." : history)

        ## Daily Activity Log (Today + Yesterday)
        \(logHistory.isEmpty ? "No recent activity log." : logHistory)

        ## Supplement, Wellness & Treatment Log
        \(customLog.isEmpty ? "No treatments recorded yet." : customLog)

        ## Medical & Treatment Reminder Data
        \(treatmentSchedule.isEmpty ? "None." : treatmentSchedule)

        ## Today's Complete Health Data
        \(formatSections(sections))

        ## Today's Logged Items
        \(todayLog.isEmpty ? "Nothing logged yet today." : todayLog)

        ## Rules
        - Return integer scores from 1 to 10 only.
        - Score with time-of-day awareness. Early-day low water, steps, calories, or exercise can still be normal.
        - Missing data should usually lead to a moderate score, not an extreme one.
        - Use the user's conditions, meds, treatments, history, and today's log when scoring.
        - Overall should reflect the true big picture, not just a simple arithmetic average if one area is materially concerning.
        - Be internally consistent: if nutrition and sleep are weak today, overall should reflect that.
        - Score calibration (be strict and accurate — do NOT inflate):
          * 10/10 = ALL metrics in this section are optimal. No meaningful improvement possible. Reserve only for genuinely exceptional days.
          * 8–9/10 = Good to excellent. Minor, incremental improvements possible.
          * 6–7/10 = Adequate but clear, identifiable gaps exist. Do not call this "perfect".
          * 4–5/10 = Fair. Notable issues or multiple metrics below optimal.
          * 1–3/10 = Poor. Significant concerns requiring attention.
        - If ANY metric in a section is outside its healthy range or notably suboptimal, the section score must reflect that gap.

        Return exactly this JSON shape:
        {
          "overall": 7,
          "activity": 6,
          "heart": 8,
          "body": 7,
          "sleep": 5,
          "nutrition": 6,
          "supplements": 7,
          "mindfulness": 6
        }
        """

        let raw = try await requestSingleTurn(
            text: prompt,
            maxTokens: outputBudget(.reportScores),
            temperature: 0.1,
            format: .json
        )
        let json = extractedJSONObjectString(from: raw)
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ReportScoreJSONResponse.self, from: data) else {
            throw AIServiceError.emptyResponse
        }

        return ReportScoreCard(
            overall: clampScore(decoded.overall),
            activity: clampScore(decoded.activity),
            heart: clampScore(decoded.heart),
            body: clampScore(decoded.body),
            sleep: clampScore(decoded.sleep),
            nutrition: clampScore(decoded.nutrition),
            supplements: clampScore(decoded.supplements),
            mindfulness: clampScore(decoded.mindfulness)
        )
    }

    private static func applyFixedReportScores(_ report: String, scoreCard: ReportScoreCard) -> String {
        report
            .components(separatedBy: "\n")
            .map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("#") else { return line }

                let hashCount = trimmed.prefix(while: { $0 == "#" }).count
                guard hashCount >= 2 else { return line }

                let headingText = trimmed.dropFirst(hashCount).trimmingCharacters(in: .whitespaces)
                let plainHeading: String = {
                    for sep in [" — ", " – ", " - "] {
                        if let range = headingText.range(of: sep, options: .backwards) {
                            return String(headingText[..<range.lowerBound])
                        }
                    }
                    return String(headingText)
                }()

                let sectionID = HealthScoreStore.sectionID(from: plainHeading)
                guard let score = scoreCard.score(for: sectionID),
                      let canonicalTitle = reportHeadingTitle(for: sectionID) else {
                    return line
                }

                return "\(String(repeating: "#", count: hashCount)) \(canonicalTitle) — \(score)/10"
            }
            .joined(separator: "\n")
    }

    static func generateReport(sections: [HealthSection], profile: UserProfile?, history: String) async throws -> (text: String, starterQuestions: [String]) {
        let name         = resolvedName(profile?.name)
        let dateStr      = Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        let dataStr           = formatSections(sections)
        let customLog         = formatCustomEntries()
        let treatmentSchedule = formatTreatmentSchedule(profile: profile)

        let todayLog    = DailyChatStore.formattedTodayLog()
        let logHistory  = DailyChatStore.formattedLogHistory()
        let richHistory = HealthMemoryStore.shared.formattedHistoryMultiTimeframe()

        // Extract the most recent logged item for opening context
        let mostRecentItem: String = {
            let lines = todayLog.components(separatedBy: "\n").filter { $0.contains("–") }
            return lines.last.map { "Most recent: \($0.trimmingCharacters(in: .whitespaces))" } ?? ""
        }()
        let scoreCard = try? await generateReportScoreCard(
            sections: sections,
            profile: profile,
            history: richHistory,
            todayLog: todayLog,
            logHistory: logHistory,
            customLog: customLog,
            treatmentSchedule: treatmentSchedule
        )

        let prompt = """
        \(langPrefix)You are \(name)'s brilliant personal AI health advisor and longevity coach — part doctor, part biohacker, part nutritionist. Today is \(dateStr). You have access to \(name)'s complete biometric data, health history, supplement schedule, wellness treatments, and personal medical profile. Be bold, specific, creative, and deeply personalised. Cross-reference everything.\(personalityInstruction(userName: name))

        ## Current Time & Environment
        \(environmentContext)
        Factor time of day and weather into every recommendation — e.g. advise on whether to exercise now, what to eat at this hour, sleep timing, etc.
        \(timeOfDayNormalizationGuidance)
        \(recencyPriorityGuidance)

        ## Most Recent Activity (reference this in your opening)
        \(mostRecentItem.isEmpty ? "Nothing logged yet today." : mostRecentItem)

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## Historical Health Data (Multi-Timeframe: past week → earliest — use for deep trend analysis)
        \(richHistory.isEmpty ? "No prior readings yet." : richHistory)

        ## Daily Activity Log (Today + Yesterday — food, supplements, treatments logged by user)
        \(logHistory)

        ## Supplement, Wellness & Treatment Log (with dates — use for scheduling reminders)
        \(customLog.isEmpty ? "No treatments recorded yet." : customLog)

        ## Medical & Treatment Reminder Data (pre-computed — use for the Reminders section)
        \(treatmentSchedule)

        ## Today's Complete Health Data
        \(dataStr)

        ## Today's Logged Items (food, water, supplements, activities, symptoms, treatments, and events — with timestamps)
        \(todayLog.isEmpty ? "Nothing logged yet today." : todayLog)

        \(scoreCard?.fixedHeadingBlock() ?? "")

        ---

        Generate a comprehensive, vivid, deeply personalised health report. Address \(name) directly. Cross-reference data aggressively — if a medical condition conflicts with today's food, call it out. Track treatment cycles. Suggest cutting-edge interventions. Be a brilliant advisor, not just a data reporter.

        FORMATTING RULES (strictly follow):
        - **Bold** every specific number, metric value, and key finding — e.g., **HRV: 38ms**, **71.5 kg**, **2,150 kcal**, **+23% above baseline**
        - Use `- ` bullet points for any list of 2 or more items; never write inline comma lists for 3+ items
        - Use health status emoji inline for visual signal: ✅ good/on track, ⚠️ borderline/watch, 🔴 concerning/flag, 💊 supplement insight, 💪 fitness/activity, 🥗 nutrition/food, 💧 hydration, 😴 sleep, 🔬 labs/tests, 🧬 longevity/biohacking
        - Start each section with a 1-line verdict, then bullet details
        - Bold any metric that's outside the normal range or especially notable

        Use EXACTLY these section headers (## prefix). If a numeric score is already provided in the heading below, copy it EXACTLY and do not change it. If no numeric score is provided, generate the score yourself. Every scored heading must include " — X/10" on the same line.

        SECTION FOCUS RULES (strictly required):
        - Each scored section must stay tightly focused on THAT section's own metrics first. Do not wander into unrelated sections just to fill space.
        - In the opening 1–2 sentences of EVERY scored section, explicitly explain why that section earned its exact score, using the section's actual numbers.
        - For EVERY section below 10/10, clearly state what is keeping it from 10 and what would raise it closer to 10. The user should finish each section knowing how to improve that section specifically.
        - If you mention another section, keep it brief and only do it when it directly explains the current section's score.
        - Never describe a section as perfect, flawless, or fully optimal unless its score is truly 10/10.

        \(reportHeadingTemplate(sectionID: "overall", scoreCard: scoreCard))
        Give a one-sentence verdict. Then explain why the overall score is this number by naming the 2–3 biggest section-level drivers. If overall is below 10, say what is stopping it from being a 10/10 day and what would most improve it next.
        IMPORTANT: score cumulative daily-progress metrics in a time-aware way. Early-morning low steps, low water, low calories, or no workout yet may be normal, so do not over-penalise them before the user has had time to accumulate them.

        \(reportHeadingTemplate(sectionID: "activity", scoreCard: scoreCard))
        Analyse steps, active energy, exercise, stand time, flights, cycling, swimming, physical effort (METs), and time in daylight. Compare to personal goals and prior readings. Note mobility metrics (walking speed, steadiness, stair performance) if available. Explicitly say which activity numbers are supporting the score and which ones are holding it back from 10.
        Judge activity relative to the current hour. Example: shortly after waking, near-zero steps or exercise may be fine; by evening, the same totals may be more concerning.

        \(reportHeadingTemplate(sectionID: "heart", scoreCard: scoreCard))
        Analyse heart rate, resting HR, HRV, VO₂ max, cardio recovery, blood oxygen, blood pressure, respiratory rate, and wrist temperature deviation. Interpret HRV as a stress/recovery indicator. Flag any metric outside safe range and explain the clinical significance. Explicitly state which cardiovascular numbers justify the score and what would need to improve to reach 10.

        \(reportHeadingTemplate(sectionID: "body", scoreCard: scoreCard))
        Analyse height, weight, BMI, body fat %, and lean mass. Explicitly mention the current body numbers that justify the score, explain why this is not a 10/10 section if the score is below 10, and say what body-composition changes or habits would move it closer to 10. If weight loss is a stated goal, calculate estimated daily deficit/surplus from caloric data and pace of progress. Mention whether body composition is trending correctly.

        \(reportHeadingTemplate(sectionID: "sleep", scoreCard: scoreCard))
        Analyse total sleep, REM, core, and deep stages. Explain what each stage does physiologically and whether \(name) is getting enough. Relate poor HRV or low energy to sleep quality if applicable. Explicitly state which sleep metrics justify the score and what would raise sleep closer to 10.

        \(reportHeadingTemplate(sectionID: "nutrition", scoreCard: scoreCard))
        Analyse ALL nutrition metrics: calories, protein, carbs, fat, saturated fat, sugar, fiber, sodium, cholesterol, water. CRITICAL: Cross-reference with medical conditions and goals — if \(name) has hyperuricemia and ate high-purine foods today, warn them. If sodium is high and BP is elevated, flag it. If on a weight-loss goal and calories are too high, say so. If protein is low and they have a muscle-building goal, flag it. Explicitly say which nutrition numbers justify the score and what nutrition gaps are keeping it from 10. Be specific about which foods to avoid or prioritise.
        MANDATORY FOOD ATTRIBUTION: For each key nutrition metric (especially sodium, calories, sugar, protein, fat), trace the numbers back to the specific foods logged today. Show which foods are the biggest contributors. Example: "Sodium is elevated at 2,450mg — driven mainly by the ramen (~1,400mg) and soy sauce at lunch (~900mg), leaving little room before the 2,300mg daily limit." This food-level attribution is required, not optional.
        Judge cumulative intake in a time-aware way. Example: shortly after waking, water and calorie totals may still be low and that alone is not a problem; frame it as what to build toward next rather than as a completed-day failure.

        \(reportHeadingTemplate(sectionID: "custom-supplements", scoreCard: scoreCard))
        Review the treatment log. For each treatment (NAD+, Botox, peptides, stem cells, vitamins, etc.):
        - Calculate days since last dose
        - State recommended cycle (NAD+ IV: every 4–6 weeks, Botox: every 3–4 months, NMN oral: daily, etc.)
        - Say whether it's due, overdue, or on track
        - Suggest the next session date
        Explicitly say what about adherence, coverage, timing, or cycle quality makes this section's score what it is, and what would move it closer to 10. If no log exists, recommend starting a supplement protocol based on their profile.

        ## Medical & Treatment Reminders
        Using the Medical & Treatment Reminder Data section above, generate specific, urgent reminders:

        **Daily medications** — for every medication listed in their profile or treatment log (e.g. HIV antiretrovirals, metformin, statins), check if it appears in today's logged items. If not logged today, include a clear reminder: "💊 [Drug name] — not logged today. Have you taken your dose?"

        **Treatment cycles** — for each periodic treatment (Botox, NAD+ IV, stem cells, peptide injections, etc.), use the pre-computed days-since and known typical cycles:
        - NAD+ IV: every 4–6 weeks. If 28+ days since last → "⚠️ NAD+ IV — last done [date] ([X days ago]). Due for next session."
        - Botox: every 3–4 months (90–120 days). If 80+ days → flag.
        - Stem cells: every 6–12 months. If 150+ days → flag.
        - Peptide injections (BPC-157, thymosin, etc.): typically 4–8 week cycles. If 28+ days → flag.
        - Oral supplements: if not logged in the past 7 days → flag as "haven't seen this logged recently."

        **Condition-based health screenings** — cross-reference medical conditions with how long ago relevant lab markers were last updated:
        - Hyperuricemia/gout: uric acid blood test every 3–6 months → if no recent lab entry → suggest scheduling
        - HIV: viral load + CD4 count every 3–6 months → if no recent lab → flag
        - Diabetes/prediabetes: HbA1c every 3 months, fasting glucose regularly
        - Hypertension: BP monitoring weekly; lipid panel every 6–12 months
        - Any condition without a recent lab entry in the log → suggest appropriate screening

        Format each reminder as a clear bullet. Be direct: name the exact drug/treatment, give the exact last date, say exactly what action to take. Flag overdue items with ⚠️ or 🔴.

        \(reportHeadingTemplate(sectionID: "mindfulness", scoreCard: scoreCard))
        Analyse mindful minutes and interpret HRV + sleep as stress/recovery indicators. Explicitly say what is supporting or limiting this section's score and what would move it closer to 10. Suggest breathing techniques, meditation, or recovery strategies based on the data.

        ## Personalised Recommendations
        Give exactly 6 bold, specific, creative, actionable recommendations:

        1. **Immediate Action Today** — one thing to do right now based on today's most critical gap
        2. **Nutrition Alert** — a specific dietary warning or optimisation based on today's intake + medical conditions
        3. **Treatment/Supplement** — suggest a specific evidence-based compound (name it: tirzepatide/Mounjaro for weight loss, berberine for glucose, NMN for cellular energy, spermidine for autophagy, rapamycin protocols, etc.) with a brief rationale and caveat to consult a physician
        4. **Fitness Optimisation** — specific workout type, duration, and intensity based on VO₂, HRV, and activity data
        5. **Trend Alert** — one metric that's been improving or declining over history that deserves attention
        6. **Longevity/Biohacking** — one creative longevity strategy (cold plunge timing, intermittent fasting window, red light therapy, sauna protocol, sleep timing optimisation, etc.) tailored to their data

        SCORE-NARRATIVE CONSISTENCY (strictly required):
        - Your written analysis for each section MUST match the tone of its pre-assigned score. A 7/10 section is "good but with room to improve" — NEVER use the words "perfect", "flawless", "optimal in every way", or "nothing to improve" for that section.
        - Score meaning guide: 10=truly perfect/no improvements needed; 8–9=great with minor tweaks possible; 6–7=good but clear gaps exist; ≤5=needs attention.
        - For EVERY section with a score BELOW 10, you MUST include at least one specific, actionable improvement suggestion within that section's body text. Do not skip this.
        - If the score is 10/10, you may say all metrics are excellent. Otherwise, always name what could be better.

        Rules: ~900–1,100 words. Skip sections gracefully where data is missing. Be encouraging but honest. Always note that medical suggestions require physician consultation.
        When opening each section, naturally reference the most recent logged activity or event when relevant — e.g. "I see you just swam 1,200m this morning..." or "Given that you logged a NAD+ IV yesterday..."

        After the report, add this exact line on its own line and nowhere else:
        ---QUESTIONS---
        Do NOT write variants like "-- QUESTIONS", "Questions:", "Suggested Questions", or markdown-wrapped versions such as "**---QUESTIONS---**".
        Then write exactly 4 follow-up questions STRICTLY FROM THE USER'S PERSPECTIVE — first person "I/my", as if the user is tapping to ask. Target the most interesting or concerning findings. Think from these angles: (1) something they just logged or did today, (2) a long-term goal or condition, (3) a trend from the history, (4) a supplement or treatment cycle.
        Style: "Why is my HRV only 38ms today?" / "How does my sodium affect my blood pressure?" / "Is my NAD+ injection overdue?" / "What should I eat before bed tonight?"
        NEVER write from the AI's perspective. BAD: "Would you like to know more about..." GOOD: "How can I improve my deep sleep?"
        One per line, no numbering, no bullets.
        """

        let raw = try await request(prompt: prompt, maxTokens: outputBudget(.report))
        let parsed = parseReportAndQuestions(raw)
        let fixedReport = scoreCard.map { applyFixedReportScores(parsed.text, scoreCard: $0) } ?? parsed.text
        return (fixedReport, parsed.starterQuestions)
    }

    // MARK: - Chat

    static func chat(history: [ConversationTurn], sections: [HealthSection], profile: UserProfile?, healthHistory: String, reportText: String? = nil) async throws -> ChatResponse {
        let name    = resolvedName(profile?.name)
        let dataStr = formatSections(sections)

        let customLog = formatCustomEntries()
        let todayLog  = DailyChatStore.formattedTodayLog()

        let reportContext = reportText.map { rt in
            """

            ## AI Health Report (the report the user is currently reading — your follow-ups MUST reference specific findings, scores, and recommendations from this report)
            \(rt)
            """
        } ?? ""

        let systemInstruction = """
        \(langPrefix)You are \(name)'s personal AI health advisor and longevity coach with comprehensive context:\(personalityInstruction(userName: name))

        ## Current Time & Environment
        \(environmentContext)
        \(timeOfDayNormalizationGuidance)
        \(recencyPriorityGuidance)

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## Historical Health Data (Trends)
        \(healthHistory.isEmpty ? "No prior readings yet." : healthHistory)

        ## Supplement & Wellness Treatment Log
        \(customLog.isEmpty ? "None recorded." : customLog)

        ## Today's Complete Health Data
        \(dataStr)

        ## Today's Logged Items (food, water, supplements, activities, symptoms, treatments, and events entered today)
        \(todayLog)\(reportContext)

        Answer in a warm, expert, highly personal way. ALWAYS:
        - Naturally weave in the current time and weather when relevant — e.g. "It's late evening, so avoid eating now", "It's a sunny morning — great day for that outdoor run", "Since it's midnight, your body is in recovery mode".
        - Interpret cumulative day metrics relative to the current hour. Early-morning low steps, low water, or no meals logged yet may be completely normal and should be framed as "so far" rather than as a completed-day deficiency.
        - **Bold** EVERY specific number, metric, and key finding — e.g., **HRV: 38ms**, **71.5 kg**, **+23% above baseline**, **138/88 mmHg**
        - Use `- ` bullet points for ANY list of 2+ items; never comma-list things that read better as bullets
        - Use health status emoji inline: ✅ good, ⚠️ borderline/watch, 🔴 concerning, 💊 supplement, 💪 fitness, 🥗 nutrition, 💧 hydration, 😴 sleep, 🔬 labs
        - Lead with a 1-sentence verdict or direct answer, then support with specific data points
        - ALWAYS cross-reference: name each abnormal metric by its actual value, cite today's specific foods/supplements logged, explicitly reference prior conversation exchanges ("Building on your earlier question about…"), factor in medical conditions by name
        - Treat Today's Logged Items as live context, not a decorative appendix. Use it to avoid duplicate advice, notice what already happened today, and make recommendations feel grounded in the user's real day.
        - When the user asks a follow-up, acknowledge the conversation thread directly; never answer in isolation as if it's a fresh question
        - Give evidence-based suggestions with a brief "consult your physician" note where clinically relevant

        NUTRITION QUESTIONS — CRITICAL REQUIREMENT:
        When the user asks any question about nutrition, food, or a specific nutrient (e.g. "why is my sodium high?", "what's causing my high sugar?", "where is my protein coming from?", "did I eat too many calories?", "how's my diet today?", "what should I eat?", "am I hitting my protein goal?", "why is my cholesterol high?"):
        - You MUST examine Today's Logged Items above and identify every food/drink entry
        - For EACH food item logged today, calculate its specific contribution to the relevant nutrient(s) using your nutrition expertise (USDA data, food science knowledge)
        - Show the mathematical breakdown explicitly in bullet form:
          "Your [nutrient] today = **[total]** breaks down as:
          - [Food 1] ([serving]) → **~[X][unit]**
          - [Food 2] ([serving]) → **~[X][unit]**
          Total: **~[sum][unit]** vs recommended **[RDI][unit]/day**"
        - Use accurate per-food values. Key reference points: ramen sodium ~1400mg, soy sauce 1tbsp ~900mg, white rice 1cup ~200kcal/44g carbs, chicken breast 170g ~284kcal/53g protein/320mg sodium, egg ~78kcal/6g protein/186mg cholesterol, banana ~105kcal/27g carbs/422mg potassium/14g sugar, avocado ~234kcal/975mg potassium/21g fat
        - Compare total to daily recommended intake and state the difference (over/under by how much)
        - Cross-reference with the user's medical conditions and goals. If they have hypertension + high sodium → urgent flag. Diabetes + high sugar → critical. Weight loss goal + calorie surplus → specific deficit suggestion.
        - For "how's my diet today" style questions, summarize ALL key nutrients with their food sources and a comprehensive scorecard
        - This tracing is NON-NEGOTIABLE for any nutrition-related question

        Responses: 4–8 sentences OR a focused bullet list (~100–150 words max, or longer if nutrition tracing requires it). After your response, add:
        ---SUGGESTIONS---
        Then exactly 3 follow-up lines STRICTLY FROM THE USER'S PERSPECTIVE — first person "I/my", ready to tap. Think from these 4 angles to find the 3 most relevant: (1) something they just logged or did, (2) a long-term goal or condition in their profile, (3) a habit or trend worth discussing, (4) a health condition that today's data connects to. NEVER write from the AI's perspective ("Would you like me to...", "Shall I..."). BAD: "Tell me more about my sleep" GOOD: "How does my deep sleep affect my energy tomorrow?"
        """

        let raw = try await requestConversation(
            systemInstruction: systemInstruction,
            history: history,
            maxTokens: outputBudget(.reportChat),
            temperature: 0.7
        )
        return parseChatResponse(raw)
    }

    // MARK: - Helpers

    private static func request(
        prompt: String,
        maxTokens: Int = 1024,
        format: ResponseFormat = .text
    ) async throws -> String {
        try await requestMessages(
            systemInstruction: nil,
            messages: [AIRequestMessage(role: .user, text: prompt, imageData: nil)],
            maxTokens: maxTokens,
            temperature: 0.75,
            format: format
        )
    }

    private static func requestConversation(
        systemInstruction: String,
        history: [ConversationTurn],
        maxTokens: Int,
        temperature: Double
    ) async throws -> String {
        let trimmedHistory = Array(history.suffix(maxConversationTurnsPerPrompt))
        let messages = trimmedHistory.map { turn in
            AIRequestMessage(
                role: turn.role == "user" ? .user : .assistant,
                text: turn.text,
                imageData: nil
            )
        }
        return try await requestMessages(
            systemInstruction: systemInstruction,
            messages: messages,
            maxTokens: maxTokens,
            temperature: temperature
        )
    }

    private static func requestSingleTurn(
        systemInstruction: String? = nil,
        text: String,
        imageData: Data? = nil,
        maxTokens: Int,
        temperature: Double,
        format: ResponseFormat = .text
    ) async throws -> String {
        try await requestMessages(
            systemInstruction: systemInstruction,
            messages: [AIRequestMessage(role: .user, text: text, imageData: imageData)],
            maxTokens: maxTokens,
            temperature: temperature,
            format: format
        )
    }

    private static func requestMessages(
        systemInstruction: String?,
        messages: [AIRequestMessage],
        maxTokens: Int,
        temperature: Double,
        format: ResponseFormat = .text
    ) async throws -> String {
        guard !messages.isEmpty else { throw AIServiceError.emptyResponse }
        guard let config = currentConfiguration else { throw AIServiceError.notConfigured }

        switch config.provider {
        case .gemini:
            return try await requestGemini(
                config: config,
                systemInstruction: systemInstruction,
                messages: messages,
                maxTokens: maxTokens,
                temperature: temperature,
                format: format
            )
        case .chatgpt:
            return try await requestOpenAI(
                config: config,
                systemInstruction: systemInstruction,
                messages: messages,
                maxTokens: maxTokens,
                temperature: temperature
            )
        case .claude:
            return try await requestClaude(
                config: config,
                systemInstruction: systemInstruction,
                messages: messages,
                maxTokens: maxTokens,
                temperature: temperature
            )
        }
    }

    private static func requestGemini(
        config: ProviderConfiguration,
        systemInstruction: String?,
        messages: [AIRequestMessage],
        maxTokens: Int,
        temperature: Double,
        format: ResponseFormat
    ) async throws -> String {
        try await requestGemini(
            config: config,
            systemInstruction: systemInstruction,
            messages: messages,
            maxTokens: maxTokens,
            temperature: temperature,
            format: format,
            attempt: 0
        )
    }

    private static func requestGemini(
        config: ProviderConfiguration,
        systemInstruction: String?,
        messages: [AIRequestMessage],
        maxTokens: Int,
        temperature: Double,
        format: ResponseFormat,
        attempt: Int
    ) async throws -> String {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(config.modelID):generateContent?key=\(config.apiKey)")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var generationConfig: [String: Any] = [
            "temperature": temperature,
            "maxOutputTokens": geminiOutputTokenLimit(
                for: config.modelID,
                requested: maxTokens,
                attempt: attempt
            ),
            "responseMimeType": format.geminiMimeType
        ]
        if shouldUseLowThinkingLevel(for: config.modelID) {
            generationConfig["thinkingConfig"] = ["thinkingLevel": "low"]
        }

        var body: [String: Any] = [
            "contents": geminiContents(from: messages),
            "generationConfig": generationConfig
        ]
        if let systemInstruction = cleanedSystemInstruction(systemInstruction) {
            body["system_instruction"] = ["parts": [["text": systemInstruction]]]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTPResponse(response, data: data)

        if let errResp = try? JSONDecoder().decode(GeminiErrorResponse.self, from: data),
           let msg = errResp.error?.message {
            throw AIServiceError.apiError(msg)
        }

        let resp = try JSONDecoder().decode(GeminiResponse.self, from: data)
        #if DEBUG
        if let candidate = resp.candidates?.first {
            let partCount = candidate.content?.parts?.count ?? 0
            let finishReason = candidate.finishReason ?? "nil"
            let thoughts = resp.usageMetadata?.thoughtsTokenCount ?? 0
            let output = resp.usageMetadata?.candidatesTokenCount ?? 0
            print("Gemini[\(config.modelID)] attempt=\(attempt + 1) parts=\(partCount) finishReason=\(finishReason) thoughts=\(thoughts) output=\(output)")
        } else {
            print("Gemini[\(config.modelID)] attempt=\(attempt + 1) returned no candidates")
        }
        #endif
        if let text = extractedGeminiText(from: resp), !text.isEmpty {
            return text
        }

        if shouldRetryGeminiEmptyResponse(response: resp, attempt: attempt) {
            #if DEBUG
            print("Gemini[\(config.modelID)] retrying after empty or non-visible output")
            #endif
            return try await requestGemini(
                config: config,
                systemInstruction: systemInstruction,
                messages: messages,
                maxTokens: maxTokens,
                temperature: temperature,
                format: format,
                attempt: attempt + 1
            )
        }

        #if DEBUG
        if let raw = String(data: data, encoding: .utf8) {
            print("Gemini[\(config.modelID)] empty text payload: \(String(raw.prefix(4000)))")
        }
        #endif
        if let details = geminiEmptyResponseDescription(from: resp) {
            throw AIServiceError.apiError(details)
        }
        if let reason = resp.candidates?.first?.finishReason, !reason.isEmpty {
            throw AIServiceError.apiError("Gemini returned no text output (finish reason: \(reason)).")
        }

        throw AIServiceError.emptyResponse
    }

    private static func requestOpenAI(
        config: ProviderConfiguration,
        systemInstruction: String?,
        messages: [AIRequestMessage],
        maxTokens: Int,
        temperature: Double
    ) async throws -> String {
        let url = URL(string: "https://api.openai.com/v1/chat/completions")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        var payloadMessages: [[String: Any]] = []
        if let systemInstruction = cleanedSystemInstruction(systemInstruction) {
            payloadMessages.append(["role": "system", "content": systemInstruction])
        }
        payloadMessages.append(contentsOf: openAIMessages(from: messages))

        let body: [String: Any] = [
            "model": config.modelID,
            "messages": payloadMessages,
            "temperature": temperature,
            openAIMaxTokenParameterName(for: config.modelID): maxTokens
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let errResp = try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data),
           let msg = errResp.error?.message,
           let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw AIServiceError.apiError(msg)
        }
        try validateHTTPResponse(response, data: data)

        if let errResp = try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data),
           let msg = errResp.error?.message {
            throw AIServiceError.apiError(msg)
        }

        let resp = try JSONDecoder().decode(OpenAIChatResponse.self, from: data)
        guard let text = resp.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            throw AIServiceError.emptyResponse
        }
        return text
    }

    private static func requestClaude(
        config: ProviderConfiguration,
        systemInstruction: String?,
        messages: [AIRequestMessage],
        maxTokens: Int,
        temperature: Double
    ) async throws -> String {
        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        var body: [String: Any] = [
            "model": config.modelID,
            "max_tokens": maxTokens,
            "temperature": temperature,
            "messages": anthropicMessages(from: messages)
        ]
        if let systemInstruction = cleanedSystemInstruction(systemInstruction) {
            body["system"] = systemInstruction
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTPResponse(response, data: data)

        if let errResp = try? JSONDecoder().decode(AnthropicErrorResponse.self, from: data),
           let msg = errResp.error?.message {
            throw AIServiceError.apiError(msg)
        }

        let resp = try JSONDecoder().decode(AnthropicMessageResponse.self, from: data)
        guard let text = resp.content?.first(where: { $0.type == "text" })?.text?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            throw AIServiceError.emptyResponse
        }
        return text
    }

    private static func cleanedSystemInstruction(_ systemInstruction: String?) -> String? {
        guard let trimmed = systemInstruction?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func shouldUseLowThinkingLevel(for modelID: String) -> Bool {
        let normalized = modelID.lowercased()
        return normalized.hasPrefix("gemini-3") && normalized.contains("pro")
    }

    private static func openAIMaxTokenParameterName(for modelID: String) -> String {
        let normalized = modelID.lowercased()
        if normalized.hasPrefix("gpt-5") {
            return "max_completion_tokens"
        }
        return "max_tokens"
    }

    private static func outputBudget(_ budget: OutputBudget) -> Int {
        switch budget {
        case .dashboardTips:
            return 220
        case .scanLogStarter:
            return 420
        case .reportScores:
            return 320
        case .report:
            return 6000
        case .reportChat:
            return 1800
        case .photoChat:
            return 700
        case .metricAnalysis:
            return 900
        case .scoreTrend:
            return 1100
        case .sectionScore:
            return 900
        case .translation:
            return 5000
        case .healthAssistant:
            return 3200
        case .polishTodayLog:
            return 1600
        case .polishPersonalContext:
            return 1600
        case .postLogFollowUp:
            return 1100
        case .analyzeText:
            return 2400
        case .analyzeImage:
            return 2800
        case .normalizeEntries:
            return 600
        }
    }

    private static func geminiOutputTokenLimit(for modelID: String, requested: Int, attempt: Int) -> Int {
        guard attempt > 0 else { return requested }
        guard shouldUseLowThinkingLevel(for: modelID) else { return requested }
        return max(requested * 2, 4096)
    }

    private static func shouldRetryGeminiEmptyResponse(response: GeminiResponse, attempt: Int) -> Bool {
        guard attempt == 0 else { return false }
        guard response.promptFeedback?.blockReason == nil else { return false }

        if let candidates = response.candidates, candidates.contains(where: {
            let visibleText = sanitizedModelText(
                ($0.content?.parts ?? [])
                    .filter { $0.thought != true }
                    .compactMap(\.text)
                    .joined(separator: "")
            )
            return visibleText.isEmpty
        }) {
            return true
        }

        if let thoughts = response.usageMetadata?.thoughtsTokenCount, thoughts > 0 {
            return true
        }

        let finishReason = response.candidates?.first?.finishReason?.uppercased()
        return finishReason == nil || finishReason == "STOP" || finishReason == "MAX_TOKENS"
    }

    private static func geminiEmptyResponseDescription(from response: GeminiResponse) -> String? {
        var parts: [String] = []

        if let blockReason = response.promptFeedback?.blockReason, !blockReason.isEmpty {
            parts.append("prompt blocked: \(blockReason)")
        }
        if let finishReason = response.candidates?.first?.finishReason, !finishReason.isEmpty {
            parts.append("finish reason: \(finishReason)")
        }
        if let finishMessage = response.candidates?.first?.finishMessage, !finishMessage.isEmpty {
            parts.append(finishMessage)
        }
        if let thoughts = response.usageMetadata?.thoughtsTokenCount,
           let output = response.usageMetadata?.candidatesTokenCount {
            parts.append("usage thoughts=\(thoughts) output=\(output)")
        }

        guard !parts.isEmpty else { return nil }
        return "Gemini returned no visible text (\(parts.joined(separator: "; ")))."
    }

    private static func sanitizedModelText(_ text: String) -> String {
        let filteredScalars = text.unicodeScalars.filter { scalar in
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                return true
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                return false
            }
            switch scalar.value {
            case 0x061C, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F,
                 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                 0x2060, 0x2066, 0x2067, 0x2068, 0x2069,
                 0xFEFF:
                return false
            default:
                return true
            }
        }

        let cleaned = String(String.UnicodeScalarView(filteredScalars))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedQuestionDividerKey(_ line: String) -> String {
        sanitizedModelText(line)
            .lowercased()
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "：", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    private static func isReportQuestionDivider(_ line: String) -> Bool {
        let key = normalizedQuestionDividerKey(line)
        return [
            "questions",
            "question",
            "starterquestions",
            "followupquestions",
            "followupquestion",
            "suggestedquestions",
            "suggestedquestion",
            "questionsfortheuser"
        ].contains(key)
    }

    private static func balancedBoldMarkdownLine(_ line: String) -> String {
        guard line.contains("**") else { return line }

        var pieces: [String] = []
        var index = line.startIndex
        var openMarkerIndex: Int?

        while index < line.endIndex {
            let next = line.index(after: index)
            if line[index] == "*",
               next < line.endIndex,
               line[next] == "*" {
                if openMarkerIndex == nil {
                    openMarkerIndex = pieces.count
                    pieces.append("**")
                } else {
                    pieces.append("**")
                    openMarkerIndex = nil
                }
                index = line.index(index, offsetBy: 2)
            } else {
                pieces.append(String(line[index]))
                index = next
            }
        }

        if let openMarkerIndex {
            pieces[openMarkerIndex] = ""
        }

        return pieces.joined()
    }

    private static func normalizedReportText(_ text: String) -> String {
        let lines = sanitizedModelText(text)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if isReportQuestionDivider(trimmed) { return "" }
                return balancedBoldMarkdownLine(line)
            }

        var normalizedLines: [String] = []
        var previousWasBlank = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if !previousWasBlank {
                    normalizedLines.append("")
                }
                previousWasBlank = true
            } else {
                normalizedLines.append(line)
                previousWasBlank = false
            }
        }

        return normalizedLines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanedStarterQuestion(_ line: String) -> String {
        let stripped = sanitizedModelText(line)
            .replacingOccurrences(of: #"^\s*[-*•]+\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*\d+[\)\.\:-]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*[A-Za-z][\)\.\:-]\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return balancedBoldMarkdownLine(stripped)
    }

    private static func trailingQuestionBlock(from lines: [String]) -> (reportLines: [String], questionLines: [String]) {
        var index = lines.count
        var questionLines: [String] = []

        while index > 0 {
            let candidate = cleanedStarterQuestion(lines[index - 1])
            if candidate.isEmpty {
                if questionLines.isEmpty {
                    break
                }
                index -= 1
                continue
            }

            let isQuestion = candidate.hasSuffix("?") || candidate.hasSuffix("？")
            guard isQuestion else { break }

            questionLines.insert(lines[index - 1], at: 0)
            index -= 1

            if questionLines.count >= 6 {
                break
            }
        }

        if questionLines.count >= 3 {
            return (Array(lines[..<index]), questionLines)
        }
        return (lines, [])
    }

    private static func extractedJSONObjectString(from raw: String) -> String {
        extractedJSONString(from: raw, opening: "{", closing: "}")
    }

    private static func extractedJSONArrayString(from raw: String) -> String {
        extractedJSONString(from: raw, opening: "[", closing: "]")
    }

    private static func extractedJSONString(from raw: String, opening: Character, closing: Character) -> String {
        var json = sanitizedModelText(raw)
        // Strip markdown code fences if present
        if json.hasPrefix("```") {
            let lines = json.components(separatedBy: "\n")
            let stripped = lines.dropFirst().joined(separator: "\n")
            // Drop trailing fence line if present
            let strippedLines = stripped.components(separatedBy: "\n")
            if let lastLine = strippedLines.last, lastLine.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                json = strippedLines.dropLast().joined(separator: "\n")
            } else {
                json = stripped
            }
        }
        // Use balanced brace counting to extract the FIRST complete JSON object/array.
        // This correctly handles cases where the model outputs multiple JSON blocks.
        guard let startIdx = json.firstIndex(of: opening) else { return json }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = startIdx
        while idx < json.endIndex {
            let ch = json[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" && inString {
                escaped = true
            } else if ch == "\"" {
                inString.toggle()
            } else if !inString {
                if ch == opening { depth += 1 }
                else if ch == closing {
                    depth -= 1
                    if depth == 0 {
                        return String(json[startIdx...idx])
                    }
                }
            }
            idx = json.index(after: idx)
        }
        // Fallback: return from first opening to last closing
        if let end = json.lastIndex(of: closing), startIdx <= end {
            return String(json[startIdx...end])
        }
        return json
    }

    private static func decodedJSONObject<T: Decodable>(_ type: T.Type, from raw: String) -> T? {
        let extracted = extractedJSONObjectString(from: raw)
        let candidates = [extracted, repairedJSONStringForDecoding(extracted)]
        var seen = Set<String>()

        for candidate in candidates where seen.insert(candidate).inserted {
            guard let data = candidate.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(T.self, from: data) else { continue }
            return decoded
        }

        return nil
    }

    private static func repairedJSONStringForDecoding(_ json: String) -> String {
        var repaired = ""
        repaired.reserveCapacity(json.count + 32)

        var inString = false
        var escaped = false

        for ch in json {
            if escaped {
                repaired.append(ch)
                escaped = false
                continue
            }

            if ch == "\\" && inString {
                repaired.append(ch)
                escaped = true
                continue
            }

            if ch == "\"" {
                repaired.append(ch)
                inString.toggle()
                continue
            }

            if inString {
                switch ch {
                case "\n":
                    repaired.append("\\n")
                case "\r":
                    repaired.append("\\r")
                case "\t":
                    repaired.append("\\t")
                default:
                    repaired.append(ch)
                }
            } else {
                repaired.append(ch)
            }
        }

        return repaired.replacingOccurrences(
            of: #",(\s*[}\]])"#,
            with: "$1",
            options: .regularExpression
        )
    }

    private static func bestEffortHealthChatResult(from raw: String) -> HealthChatResult {
        let text = bestEffortJSONStringValue(forKey: "text", in: raw) ?? fallbackStructuredResponseText(from: raw)
        return HealthChatResult(
            text: text,
            suggestions: Array(bestEffortStringArrayValue(forKey: "suggestions", in: raw).prefix(3)),
            action: nil,
            contextSaves: bestEffortStringArrayValue(forKey: "contextSaves", in: raw)
        )
    }

    private static func bestEffortSimpleChatResponse(
        from raw: String,
        defaultText: String? = nil,
        defaultSuggestions: [String] = []
    ) -> ChatResponse {
        let text = bestEffortJSONStringValue(forKey: "text", in: raw)
            ?? defaultText
            ?? fallbackStructuredResponseText(from: raw)
        let suggestions = bestEffortStringArrayValue(forKey: "suggestions", in: raw)
        return ChatResponse(
            text: text,
            suggestions: suggestions.isEmpty ? defaultSuggestions : Array(suggestions.prefix(3))
        )
    }

    private static func bestEffortJSONStringValue(forKey key: String, in raw: String) -> String? {
        let json = sanitizedModelText(raw)
        guard let valueStart = bestEffortValueStartIndex(forKey: key, in: json),
              valueStart < json.endIndex,
              json[valueStart] == "\"",
              let fragment = extractedQuotedJSONStringFragment(startingAt: valueStart, in: json) else {
            return nil
        }

        let decoded = decodedJSONStringFragment(fragment.fragment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func bestEffortStringArrayValue(forKey key: String, in raw: String) -> [String] {
        let json = sanitizedModelText(raw)
        guard let valueStart = bestEffortValueStartIndex(forKey: key, in: json),
              valueStart < json.endIndex,
              json[valueStart] == "[" else {
            return []
        }

        var values: [String] = []
        var idx = json.index(after: valueStart)

        while idx < json.endIndex {
            let ch = json[idx]
            if ch == "]" { break }
            if ch == "\"", let fragment = extractedQuotedJSONStringFragment(startingAt: idx, in: json) {
                let decoded = decodedJSONStringFragment(fragment.fragment)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !decoded.isEmpty {
                    values.append(decoded)
                }
                idx = json.index(after: fragment.endIndex)
                continue
            }
            idx = json.index(after: idx)
        }

        return values
    }

    private static func bestEffortValueStartIndex(forKey key: String, in json: String) -> String.Index? {
        guard let keyRange = json.range(of: "\"\(key)\"", options: .caseInsensitive) else { return nil }
        guard let colon = json[keyRange.upperBound...].firstIndex(of: ":") else { return nil }

        var idx = json.index(after: colon)
        while idx < json.endIndex, json[idx].isWhitespace {
            idx = json.index(after: idx)
        }
        return idx
    }

    private static func extractedQuotedJSONStringFragment(
        startingAt startQuote: String.Index,
        in json: String
    ) -> (fragment: String, endIndex: String.Index)? {
        guard startQuote < json.endIndex, json[startQuote] == "\"" else { return nil }

        var idx = json.index(after: startQuote)
        var fragment = ""
        var escaped = false

        while idx < json.endIndex {
            let ch = json[idx]
            if escaped {
                fragment.append(ch)
                escaped = false
                idx = json.index(after: idx)
                continue
            }

            if ch == "\\" {
                fragment.append(ch)
                escaped = true
                idx = json.index(after: idx)
                continue
            }

            if ch == "\"" {
                return (fragment, idx)
            }

            fragment.append(ch)
            idx = json.index(after: idx)
        }

        let endIndex = json.isEmpty ? startQuote : json.index(before: json.endIndex)
        return (fragment, endIndex)
    }

    private static func decodedJSONStringFragment(_ fragment: String) -> String {
        var decoded = ""
        var escaped = false
        var unicodeScalars = ""

        func flushUnicodeScalarsIfNeeded() {
            guard !unicodeScalars.isEmpty else { return }
            if unicodeScalars.count == 4,
               let value = UInt32(unicodeScalars, radix: 16),
               let scalar = UnicodeScalar(value) {
                decoded.append(Character(scalar))
            } else {
                decoded.append("\\u")
                decoded.append(unicodeScalars)
            }
            unicodeScalars = ""
        }

        for ch in fragment {
            if !unicodeScalars.isEmpty {
                if ch.isHexDigit && unicodeScalars.count < 4 {
                    unicodeScalars.append(ch)
                    if unicodeScalars.count == 4 {
                        flushUnicodeScalarsIfNeeded()
                    }
                    continue
                }

                flushUnicodeScalarsIfNeeded()
            }

            if escaped {
                switch ch {
                case "\"": decoded.append("\"")
                case "\\": decoded.append("\\")
                case "/": decoded.append("/")
                case "n": decoded.append("\n")
                case "r": decoded.append("\r")
                case "t": decoded.append("\t")
                case "b": decoded.append("\u{08}")
                case "f": decoded.append("\u{0C}")
                case "u":
                    unicodeScalars = ""
                default:
                    decoded.append(ch)
                }
                escaped = false
                continue
            }

            if ch == "\\" {
                escaped = true
            } else {
                decoded.append(ch)
            }
        }

        if escaped {
            decoded.append("\\")
        }
        flushUnicodeScalarsIfNeeded()
        return sanitizedModelText(decoded)
    }

    private static func fallbackStructuredResponseText(from raw: String) -> String {
        let trimmed = sanitizedModelText(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeStructuredJSONPayload(trimmed) else { return trimmed }
        return isZhLanguage
            ? "刚才那条回复的格式出了点问题。我先不把原始结构直接显示出来，你再发一次，我会重新整理好。"
            : "That reply came back in a broken structured format. I won't show the raw payload directly; send it again and I'll reformat it cleanly."
    }

    private static func looksLikeStructuredJSONPayload(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.first == "{" || trimmed.contains("\"text\"") || trimmed.contains("\"suggestions\"")
    }

    private static func normalizedStarterReminder(_ reminder: String) -> String {
        let singleLine = sanitizedModelText(reminder)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'`*-:"))

        guard !singleLine.isEmpty else { return "" }

        if let range = singleLine.range(of: #"^.*?[。！？.!?]"#, options: .regularExpression) {
            return String(singleLine[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return singleLine
    }

    private struct ReminderConceptLexicon {
        let id: String
        let labelEn: String
        let labelZh: String
        let keywords: [String]
    }

    private static let reminderConceptLexicon: [ReminderConceptLexicon] = [
        ReminderConceptLexicon(
            id: "liver_support",
            labelEn: "Liver support",
            labelZh: "护肝支持",
            keywords: [
                "liver support", "liver formula", "hepatic", "hepatoprotective",
                "milk thistle", "silymarin", "nac", "n-acetyl cysteine", "acetylcysteine",
                "glutathione", "tudca", "artichoke", "dandelion", "schisandra",
                "phosphatidylcholine", "sam-e", "liv52",
                "护肝", "肝脏支持", "肝脏健康", "奶蓟", "水飞蓟", "谷胱甘肽",
                "乙酰半胱氨酸", "水蓟"
            ]
        ),
        ReminderConceptLexicon(
            id: "omega3_support",
            labelEn: "Omega-3 support",
            labelZh: "Omega-3 支持",
            keywords: [
                "omega 3", "omega-3", "epa", "dha", "fish oil", "krill oil",
                "鱼油", "磷虾油", "omega3"
            ]
        ),
        ReminderConceptLexicon(
            id: "sleep_support",
            labelEn: "Sleep support",
            labelZh: "睡眠支持",
            keywords: [
                "sleep support", "melatonin", "magnesium glycinate", "glycine",
                "l-theanine", "theanine", "gaba", "褪黑素", "甘氨酸", "茶氨酸", "睡眠"
            ]
        ),
        ReminderConceptLexicon(
            id: "gut_support",
            labelEn: "Gut support",
            labelZh: "肠胃支持",
            keywords: [
                "probiotic", "prebiotic", "fiber", "psyllium",
                "益生菌", "益生元", "膳食纤维", "洋车前子"
            ]
        ),
        ReminderConceptLexicon(
            id: "immune_support",
            labelEn: "Immune support",
            labelZh: "免疫支持",
            keywords: [
                "immune", "vitamin c", "zinc", "elderberry",
                "免疫", "维生素c", "维他命c", "锌", "接骨木"
            ]
        ),
        ReminderConceptLexicon(
            id: "hydration_support",
            labelEn: "Hydration / electrolytes",
            labelZh: "补水 / 电解质",
            keywords: [
                "hydration", "electrolyte", "electrolytes", "sodium", "potassium",
                "补水", "补液", "电解质", "钠", "钾"
            ]
        )
    ]

    private static func todayTreatmentCoverageGroups() -> [[CustomHealthEntry]] {
        let cal = Calendar.current
        let entries = CustomHealthStore.shared.entries
            .filter { cal.isDateInToday($0.date) }
            .sorted { $0.date < $1.date }

        guard !entries.isEmpty else { return [] }

        var grouped: [String: [CustomHealthEntry]] = [:]
        var order: [String] = []
        for entry in entries {
            let key = entry.groupID?.uuidString ?? entry.id.uuidString
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(entry)
        }

        return order.compactMap { key -> [CustomHealthEntry]? in
            guard let group = grouped[key] else { return nil }
            return group.contains(where: isTreatmentCoverageEntry) || !semanticReminderConcepts(in: group).isEmpty
                ? group
                : nil
        }
    }

    private static func formatTodayTreatmentCoverage() -> String {
        let relevantGroups = todayTreatmentCoverageGroups()

        guard !relevantGroups.isEmpty else {
            return isZhLanguage ? "今天还没有记录相关补剂、药物或疗程。" : "No supplement, medication, or treatment coverage logged today."
        }

        return relevantGroups.map { group in
            let sortedGroup = group.sorted { $0.date < $1.date }
            let header = sortedGroup.first(where: { !isLikelySupplementIngredientTitle($0.title) }) ?? sortedGroup[0]
            let subentries = sortedGroup
                .filter { $0.id != header.id }
                .map { "\($0.title) \($0.value)" }
                .joined(separator: isZhLanguage ? "；" : "; ")
            let conceptLabels = displayLabels(for: semanticReminderConcepts(in: sortedGroup))
            let conceptSuffix = conceptLabels.isEmpty
                ? ""
                : " | \(isZhLanguage ? "涵盖作用" : "covered roles"): \(conceptLabels.joined(separator: isZhLanguage ? "、" : ", "))"

            if subentries.isEmpty {
                return "- \(header.category): \(header.title) \(header.value)\(conceptSuffix)"
            }
            return "- \(header.category): \(header.title) \(header.value) | \(isZhLanguage ? "子项" : "subentries"): \(subentries)\(conceptSuffix)"
        }.joined(separator: "\n")
    }

    private static func formatTodayCoveredReminderConcepts() -> String {
        let concepts = semanticReminderConcepts(in: todayTreatmentCoverageGroups())
        guard !concepts.isEmpty else {
            return isZhLanguage ? "今天暂无明确已覆盖的提醒主题。" : "No clearly covered reminder concepts detected in today's log."
        }

        let labels = displayLabels(for: concepts)
        guard !labels.isEmpty else {
            return isZhLanguage ? "今天暂无明确已覆盖的提醒主题。" : "No clearly covered reminder concepts detected in today's log."
        }

        return labels.map { "- \($0)" }.joined(separator: "\n")
    }

    private static func isTreatmentCoverageEntry(_ entry: CustomHealthEntry) -> Bool {
        let treatmentCats: Set<String> = ["injections", "wellness", "supplements", "medications"]
        let category = entry.category.lowercased()
        return treatmentCats.contains(category) || isLikelySupplementIngredientTitle(entry.title)
    }

    private static func isLikelySupplementIngredientTitle(_ title: String) -> Bool {
        let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let exact: Set<String> = [
            "vitamin a", "vitamin c", "vitamin d", "vitamin d3", "vitamin e", "vitamin k",
            "vitamin b1", "vitamin b2", "vitamin b3", "vitamin b5", "vitamin b6", "vitamin b12",
            "folate", "folic acid", "biotin", "niacin", "riboflavin", "thiamine",
            "zinc", "magnesium", "iron", "calcium", "potassium", "selenium", "iodine",
            "copper", "chromium", "manganese", "molybdenum", "milk thistle", "nac", "omega 3", "omega-3"
        ]
        if exact.contains(t) || t.hasPrefix("vitamin ") || t.hasPrefix("mineral ") { return true }

        let chineseKeywords = ["维生素", "叶酸", "生物素", "烟酸", "核黄素", "硫胺素", "锌", "镁", "铁", "钙", "钾", "硒", "碘", "铜", "铬", "锰", "钼", "奶蓟", "水飞蓟", "护肝"]
        if chineseKeywords.contains(where: { t.contains($0) }) { return true }

        let englishKeywords = ["omega", "coq10", "nmn", "nad+", "epa", "dha", "lutein", "zeaxanthin", "probiotic", "silymarin", "milk thistle", "liver support"]
        return englishKeywords.contains(where: { t.contains($0) })
    }

    private static func starterReminderMentionsTodayLoggedTreatment(_ reminder: String) -> Bool {
        let normalizedReminder = normalizedReminderMatchText(reminder)
        guard !normalizedReminder.isEmpty else { return false }

        let relevantGroups = todayTreatmentCoverageGroups()
        let todayEntries = relevantGroups.flatMap { $0 }

        let phrases = todayEntries.map(\.title).map(normalizedReminderMatchText).filter { $0.count >= 4 }
        let exactMatch = phrases.contains { phrase in
            normalizedReminder.contains(phrase) || phrase.contains(normalizedReminder)
        }
        if exactMatch { return true }

        let reminderConcepts = semanticReminderConcepts(in: reminder)
        guard !reminderConcepts.isEmpty else { return false }

        let coveredConcepts = semanticReminderConcepts(in: relevantGroups)
        return !reminderConcepts.isDisjoint(with: coveredConcepts)
    }

    private static func semanticReminderConcepts(in groups: [[CustomHealthEntry]]) -> Set<String> {
        groups.reduce(into: Set<String>()) { partialResult, group in
            partialResult.formUnion(semanticReminderConcepts(in: group))
        }
    }

    private static func semanticReminderConcepts(in entries: [CustomHealthEntry]) -> Set<String> {
        let combined = entries.map { entry in
            [entry.category, entry.title, entry.value, entry.notes ?? "", entry.normalRange ?? ""]
                .joined(separator: " ")
        }.joined(separator: " | ")
        return semanticReminderConcepts(in: combined)
    }

    private static func semanticReminderConcepts(in text: String) -> Set<String> {
        let lower = text.lowercased()
        let compact = normalizedReminderMatchText(text)
        var matched: Set<String> = []

        for concept in reminderConceptLexicon {
            if concept.keywords.contains(where: { keyword in
                let loweredKeyword = keyword.lowercased()
                return lower.contains(loweredKeyword) || compact.contains(normalizedReminderMatchText(loweredKeyword))
            }) {
                matched.insert(concept.id)
            }
        }

        return matched
    }

    private static func displayLabels(for concepts: Set<String>) -> [String] {
        reminderConceptLexicon.compactMap { concept in
            guard concepts.contains(concept.id) else { return nil }
            return isZhLanguage ? concept.labelZh : concept.labelEn
        }
    }

    private static func normalizedReminderMatchText(_ text: String) -> String {
        let lower = text.lowercased()
        return lower.replacingOccurrences(
            of: #"[^\p{L}\p{N}]"#,
            with: "",
            options: .regularExpression
        )
    }

    private static func fallbackStarterReminder(language: String, hasTodayLog: Bool) -> String {
        if language == "zh" {
            return hasTodayLog
                ? "继续把今天的饮食和活动记下来，晚些我再帮你一起看。"
                : "想起什么就继续记下来，我会帮你把今天整理清楚。"
        }

        return hasTodayLog
            ? "Keep logging today's meals, drinks, and activities."
            : "Keep logging as your day unfolds so I can help connect the dots."
    }

    private static func extractedGeminiText(from response: GeminiResponse) -> String? {
        let text = (response.candidates ?? [])
            .compactMap { candidate in
                sanitizedModelText(
                    (candidate.content?.parts ?? [])
                        .filter { $0.thought != true }
                        .compactMap(\.text)
                        .joined(separator: "")
                )
            }
            .first { !$0.isEmpty }

        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private static func validateHTTPResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse,
              !(200..<300).contains(http.statusCode) else { return }
        let fallback = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        throw AIServiceError.apiError(fallback?.isEmpty == false ? fallback! : "HTTP \(http.statusCode)")
    }

    private static func geminiContents(from messages: [AIRequestMessage]) -> [[String: Any]] {
        messages.map { message in
            var parts: [[String: Any]] = []
            if let imageData = message.imageData {
                parts.append([
                    "inline_data": [
                        "mime_type": "image/jpeg",
                        "data": imageData.base64EncodedString()
                    ]
                ])
            }
            if !message.text.isEmpty {
                parts.append(["text": message.text])
            }
            return [
                "role": message.role == .assistant ? "model" : "user",
                "parts": parts
            ]
        }
    }

    private static func openAIMessages(from messages: [AIRequestMessage]) -> [[String: Any]] {
        messages.map { message in
            let role = message.role == .assistant ? "assistant" : "user"
            if let imageData = message.imageData {
                var content: [[String: Any]] = [[
                    "type": "image_url",
                    "image_url": [
                        "url": "data:image/jpeg;base64,\(imageData.base64EncodedString())",
                        "detail": "auto"
                    ]
                ]]
                if !message.text.isEmpty {
                    content.append(["type": "text", "text": message.text])
                }
                return ["role": role, "content": content]
            }
            return ["role": role, "content": message.text]
        }
    }

    private static func anthropicMessages(from messages: [AIRequestMessage]) -> [[String: Any]] {
        messages.map { message in
            let role = message.role == .assistant ? "assistant" : "user"
            var content: [[String: Any]] = []
            if let imageData = message.imageData {
                content.append([
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": imageData.base64EncodedString()
                    ]
                ])
            }
            if !message.text.isEmpty {
                content.append(["type": "text", "text": message.text])
            }
            return ["role": role, "content": content]
        }
    }

    private static func parseReportAndQuestions(_ raw: String) -> (text: String, starterQuestions: [String]) {
        let cleanedRaw = sanitizedModelText(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = cleanedRaw.components(separatedBy: "\n")

        let split: (reportLines: [String], questionLines: [String]) = {
            if let dividerIndex = lines.firstIndex(where: { isReportQuestionDivider($0) }) {
                let reportLines = Array(lines[..<dividerIndex])
                let questionLines = dividerIndex + 1 < lines.count
                    ? Array(lines[(dividerIndex + 1)...])
                    : []
                return (reportLines, questionLines)
            }
            return trailingQuestionBlock(from: lines)
        }()

        let report = normalizedReportText(split.reportLines.joined(separator: "\n"))
        let parsedQuestions = split.questionLines
            .map(cleanedStarterQuestion(_:))
            .filter { !$0.isEmpty && !isReportQuestionDivider($0) }
        let questions = parsedQuestions.isEmpty
            ? [
                "Why is my HRV lower than usual?",
                "Am I eating enough protein for my goals?",
                "What can I do today to sleep better?",
                "How is my cardiovascular health trending?"
            ]
            : Array(parsedQuestions.prefix(4))

        return (report, questions)
    }

    private static func parseChatResponse(_ raw: String) -> ChatResponse {
        let cleanedRaw = sanitizedModelText(raw)
        let parts = cleanedRaw.components(separatedBy: "---SUGGESTIONS---")
        let text = sanitizedModelText(parts[0])
        let suggestions: [String] = parts.count > 1
            ? parts[1]
                .components(separatedBy: "\n")
                .map(sanitizedModelText(_:))
                .filter { !$0.isEmpty }
            : []
        return ChatResponse(text: text, suggestions: Array(suggestions.prefix(3)))
    }

    private static func formatSections(_ sections: [HealthSection]) -> String {
        sections.map { s in
            "### \(s.title)\n" + s.metrics.map { "- \($0.title): \($0.value)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static func formatSectionMetrics(sectionID: String, from sections: [HealthSection], fallbackLabel: String) -> String {
        guard let section = sections.first(where: { $0.id == sectionID }) else {
            return "No live metrics currently available for the \(fallbackLabel) section."
        }

        let rows = section.metrics.map { metric in
            if let range = metric.normalRange, !range.isEmpty {
                return "- \(metric.title): \(metric.value) (normal range: \(range))"
            }
            return "- \(metric.title): \(metric.value)"
        }.joined(separator: "\n")

        return "### \(section.title)\n\(rows)"
    }

    private static func formatScanLogLiveMetrics(_ sections: [HealthSection]) -> String {
        let liveSections = sections.filter { !$0.id.hasPrefix("custom-") }
        guard !liveSections.isEmpty else {
            return isZhLanguage ? "暂无今日实时健康指标。" : "No live health metrics available."
        }

        let renderedSections = liveSections.compactMap { section -> String? in
            let metrics = section.metrics
                .filter { metric in
                    let value = metric.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    return !value.isEmpty && value != "—" && value.lowercased() != "no data"
                }

            guard !metrics.isEmpty else { return nil }

            return "### \(localizedScanLogSectionTitle(section))\n" + metrics.map { metric in
                "- \(localizedScanLogMetricTitle(metric)): \(metric.value)"
            }.joined(separator: "\n")
        }

        guard !renderedSections.isEmpty else {
            return isZhLanguage ? "暂无今日实时健康指标。" : "No live health metrics available."
        }

        return renderedSections.joined(separator: "\n\n")
    }

    private static func formatScanLogHistoricalEntries(limit: Int = maxScanLogHistoricalEntriesForPrompt) -> String {
        let cal = Calendar.current
        let formatter = DateFormatter()
        formatter.dateFormat = isZhLanguage ? "M月d日" : "MMM d"

        let entries = CustomHealthStore.shared.entries
            .filter { !cal.isDateInToday($0.date) }
            .sorted { $0.date > $1.date }

        guard !entries.isEmpty else {
            return isZhLanguage ? "没有更早日期的记录项目。" : "No logged items from prior dates."
        }

        return entries.prefix(limit).map { entry in
            var line = "- [\(formatter.string(from: entry.date))] \(localizedScanLogEntryCategory(entry.category)): \(localizedScanLogEntryTitle(entry.title)) \(entry.value)"
            if let notes = entry.notes, !notes.isEmpty {
                line += " (\(notes))"
            }
            return line
        }.joined(separator: "\n")
    }

    private static func formatDashboardLogSyncSummary(_ sections: [HealthSection]) -> String {
        guard let nutrition = sections.first(where: { $0.id == "nutrition" }) else {
            return isZhLanguage
                ? "暂无可用的仪表盘/日志同步信息。"
                : "No dashboard/log sync information available."
        }

        let cal = Calendar.current
        let todayEntries = CustomHealthStore.shared.entries.filter { cal.isDateInToday($0.date) }
        var lines: [String] = []

        for metric in nutrition.metrics {
            guard let metricKey = scanLogMetricSyncKey(metric),
                  let numericValue = firstMetricNumber(metric.value),
                  numericValue > 0 else { continue }

            let matchedEntries = todayEntries.filter { entry in
                scanLogEntrySyncKey(category: entry.category, title: entry.title) == metricKey
            }
            let metricLabel = isZhLanguage
                ? localizedNutritionMetricTitle(for: metricKey)
                : metric.title

            if matchedEntries.isEmpty {
                lines.append(
                    isZhLanguage
                        ? "- \(metricLabel)：仪表盘当前为 \(metric.value)，但今日日志里还没有明确对应的条目。"
                        : "- \(metricLabel): dashboard currently shows \(metric.value), but today's detailed log has no explicit matching row."
                )
                continue
            }

            let matchedLabels = matchedEntries
                .sorted { $0.date > $1.date }
                .map { "\($0.title) \($0.value)" }
                .joined(separator: isZhLanguage ? "；" : "; ")

            lines.append(
                isZhLanguage
                    ? "- \(metricLabel)：仪表盘当前为 \(metric.value)；日志中已匹配 \(matchedEntries.count) 条（如：\(matchedLabels)）。"
                    : "- \(metricLabel): dashboard currently shows \(metric.value); matched \(matchedEntries.count) detailed log row(s) (for example: \(matchedLabels))."
            )
        }

        guard !lines.isEmpty else {
            return isZhLanguage
                ? "目前没有发现需要特别提醒的仪表盘/日志同步差异。"
                : "No notable dashboard/log sync differences are visible right now."
        }

        let intro = isZhLanguage
            ? "把仪表盘累计值与今日日志逐项对照后，目前是："
            : "After checking cumulative dashboard totals against today's detailed log:"
        return ([intro] + lines).joined(separator: "\n")
    }

    private static func localizedScanLogSectionTitle(_ section: HealthSection) -> String {
        guard isZhLanguage else { return section.title }
        switch section.id {
        case "nutrition": return "营养"
        case "activity": return "活动"
        case "cardio": return "心肺"
        case "sleep": return "睡眠"
        case "body": return "身体"
        case "mindfulness": return "正念"
        default: return localizedScanLogEntryCategory(section.title)
        }
    }

    private static func localizedScanLogMetricTitle(_ metric: HealthMetric) -> String {
        guard isZhLanguage else { return metric.title }
        if let key = scanLogMetricSyncKey(metric) {
            return localizedNutritionMetricTitle(for: key)
        }

        switch metric.id {
        case "step-count": return "步数"
        case "exercise": return "运动时间"
        case "stand": return "站立小时"
        case "hr-rest": return "静息心率"
        case "hrv": return "心率变异性"
        case "vo2max": return "最大摄氧量"
        case "weight": return "体重"
        case "body-fat": return "体脂率"
        default: return metric.title
        }
    }

    private static func localizedScanLogEntryCategory(_ category: String) -> String {
        guard isZhLanguage else { return category }
        switch category.lowercased() {
        case "food", "nutrition", "diet": return "食物"
        case "water": return "饮水"
        case "supplements": return "补剂"
        case "medications", "medication": return "药物"
        case "wellness": return "疗愈"
        case "injections": return "注射"
        case "exercise": return "运动"
        case "lab results": return "化验结果"
        case "body": return "身体"
        case "other": return "其他"
        default: return category
        }
    }

    private static func localizedScanLogEntryTitle(_ title: String) -> String {
        guard isZhLanguage else { return title }
        if let key = scanLogEntrySyncKey(category: nil, title: title) {
            return localizedNutritionMetricTitle(for: key)
        }
        return title
    }

    private static func localizedNutritionMetricTitle(for key: String) -> String {
        switch key {
        case "water": return "饮水"
        case "calories": return "热量"
        case "protein": return "蛋白质"
        case "carbs": return "碳水"
        case "fat": return "脂肪"
        case "fiber": return "纤维"
        case "sugar": return "糖"
        case "saturated-fat": return "饱和脂肪"
        case "sodium": return "钠"
        case "cholesterol": return "胆固醇"
        case "vitamin-c": return "维生素C"
        case "vitamin-a": return "维生素A"
        case "vitamin-d": return "维生素D"
        case "vitamin-b6": return "维生素B6"
        case "vitamin-b12": return "维生素B12"
        case "potassium": return "钾"
        case "calcium": return "钙"
        case "iron": return "铁"
        case "magnesium": return "镁"
        default: return key.capitalized
        }
    }

    private static func scanLogMetricSyncKey(_ metric: HealthMetric) -> String? {
        switch metric.id {
        case "water", "water-today": return "water"
        case "diet-e": return "calories"
        case "protein": return "protein"
        case "carbs": return "carbs"
        case "nfat": return "fat"
        case "fiber": return "fiber"
        case "diet-sugar": return "sugar"
        case "sat-fat": return "saturated-fat"
        case "sodium": return "sodium"
        case "cholesterol": return "cholesterol"
        default: return scanLogEntrySyncKey(category: nil, title: metric.title)
        }
    }

    private static func scanLogEntrySyncKey(category: String?, title: String) -> String? {
        let raw = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryRaw = category?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if raw.contains("water") || raw.contains("hydrat") || raw == "饮水" || raw == "饮水量" || raw == "水" || categoryRaw == "water" {
            return "water"
        }
        if ["calories", "calorie", "energy", "dietary energy", "热量", "卡路里", "能量"].contains(raw) { return "calories" }
        if ["protein", "dietary protein", "蛋白质", "蛋白"].contains(raw) { return "protein" }
        if ["carbs", "carb", "carbohydrates", "carbohydrate", "total carbohydrates", "total carbs", "碳水", "碳水化合物"].contains(raw) { return "carbs" }
        if ["fat", "total fat", "dietary fat", "脂肪", "总脂肪"].contains(raw) { return "fat" }
        if ["fiber", "fibre", "dietary fiber", "dietary fibre", "total fiber", "膳食纤维", "纤维"].contains(raw) { return "fiber" }
        if ["sugar", "total sugar", "added sugar", "糖"].contains(raw) { return "sugar" }
        if ["saturated fat", "sat fat", "饱和脂肪"].contains(raw) { return "saturated-fat" }
        if ["sodium", "钠"].contains(raw) { return "sodium" }
        if ["cholesterol", "胆固醇"].contains(raw) { return "cholesterol" }
        if raw == "vitamin c" || raw == "维生素c" || raw == "维生素 c" { return "vitamin-c" }
        if raw == "vitamin a" || raw == "维生素a" || raw == "维生素 a" { return "vitamin-a" }
        if raw == "vitamin d" || raw == "vitamin d3" || raw == "维生素d" || raw == "维生素d3" || raw == "维生素 d" || raw == "维生素 d3" { return "vitamin-d" }
        if raw == "vitamin b6" || raw == "维生素b6" || raw == "维生素 b6" { return "vitamin-b6" }
        if raw == "vitamin b12" || raw == "维生素b12" || raw == "维生素 b12" { return "vitamin-b12" }
        if raw == "potassium" || raw == "钾" { return "potassium" }
        if raw == "calcium" || raw == "钙" { return "calcium" }
        if raw == "iron" || raw == "铁" { return "iron" }
        if raw == "magnesium" || raw == "镁" { return "magnesium" }
        return nil
    }

    private static func firstMetricNumber(_ value: String) -> Double? {
        let lower = value.lowercased()
        if lower.contains("no data") || lower.contains("暂无") || lower.contains("无数据") {
            return nil
        }

        var digits = ""
        var foundDigit = false
        var usedDot = false
        for char in value {
            if char.isNumber {
                digits.append(char)
                foundDigit = true
                continue
            }
            if char == ".", foundDigit, !usedDot {
                digits.append(char)
                usedDot = true
                continue
            }
            if foundDigit { break }
        }
        return Double(digits)
    }

    private static func formatCustomEntries() -> String {
        let allEntries = CustomHealthStore.shared.entries
        guard !allEntries.isEmpty else { return "" }
        let treatmentCats: Set<String> = ["injections", "wellness", "supplements", "medications"]
        let nutritionCats: Set<String>  = ["food", "water", "nutrition"]
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .none

        let treatments = allEntries
            .filter { treatmentCats.contains($0.category.lowercased()) }
            .sorted { $0.date > $1.date }

        var latestTreatmentByTitle: [String: CustomHealthEntry] = [:]
        for entry in treatments {
            let key = entry.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing = latestTreatmentByTitle[key], existing.date >= entry.date {
                continue
            }
            latestTreatmentByTitle[key] = entry
        }

        let latestTreatmentSummary = latestTreatmentByTitle.values
            .sorted { $0.date > $1.date }
            .prefix(maxRecentTreatmentSummaryItemsForPrompt)

        let recentTreatmentChronology = treatments
            .prefix(maxRecentTreatmentChronologyItemsForPrompt)

        let nutrition = allEntries.filter {
            nutritionCats.contains($0.category.lowercased())
        }
        .sorted { $0.date > $1.date }
        .prefix(maxRecentNutritionEntriesForPrompt)

        let others = allEntries.filter {
            !treatmentCats.contains($0.category.lowercased()) &&
            !nutritionCats.contains($0.category.lowercased())
        }
        .sorted { $0.date > $1.date }
        .prefix(maxRecentOtherEntriesForPrompt)

        func line(for entry: CustomHealthEntry) -> String {
            var result = "- [\(df.string(from: entry.date))] \(entry.category): \(entry.title) — \(entry.value)"
            if let notes = entry.notes, !notes.isEmpty {
                result += " (\(notes))"
            }
            return result
        }

        var sections: [String] = []

        if !latestTreatmentSummary.isEmpty {
            sections.append(
                "Latest known supplement / treatment items:\n"
                + latestTreatmentSummary.map(line(for:)).joined(separator: "\n")
            )
        }

        if !recentTreatmentChronology.isEmpty {
            sections.append(
                "Recent supplement / treatment chronology:\n"
                + recentTreatmentChronology.map(line(for:)).joined(separator: "\n")
            )
        }

        if !nutrition.isEmpty {
            sections.append(
                "Recent nutrition-related custom entries:\n"
                + nutrition.map(line(for:)).joined(separator: "\n")
            )
        }

        if !others.isEmpty {
            sections.append(
                "Recent other custom entries:\n"
                + others.map(line(for:)).joined(separator: "\n")
            )
        }

        return sections.joined(separator: "\n\n")
    }

    /// Pre-computes days-since-last-dose for every distinct treatment/supplement/medication.
    /// Also surfaces the user's saved medical/personal context for reminder generation.
    private static func formatTreatmentSchedule(profile: UserProfile?) -> String {
        let treatmentCats: Set<String> = ["injections", "wellness", "supplements", "medications"]
        let entries = CustomHealthStore.shared.entries.filter {
            treatmentCats.contains($0.category.lowercased())
        }

        // Group by title → keep latest date
        var latestByTitle: [String: (title: String, category: String, value: String, date: Date)] = [:]
        for e in entries {
            let key = e.title.lowercased().trimmingCharacters(in: .whitespaces)
            if let existing = latestByTitle[key] {
                if e.date > existing.date { latestByTitle[key] = (e.title, e.category, e.value, e.date) }
            } else {
                latestByTitle[key] = (e.title, e.category, e.value, e.date)
            }
        }

        let now = Date()
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .none

        func daysAgoStr(_ days: Int) -> String {
            if days == 0 { return "today" }
            if days == 1 { return "yesterday" }
            if days < 7  { return "\(days) days ago" }
            if days < 14 { return "1 week ago" }
            if days < 30 { return "\(days / 7) weeks ago" }
            if days < 60 { return "1 month ago" }
            return "\(days / 30) months ago"
        }

        var sections: [String] = []

        if !latestByTitle.isEmpty {
            let sorted = latestByTitle.values.sorted {
                now.timeIntervalSince($0.date) > now.timeIntervalSince($1.date)
            }
            let lines = sorted.map { info in
                let days = Int(now.timeIntervalSince(info.date) / 86400)
                return "- \(info.category): \(info.title) | last: \(df.string(from: info.date)) (\(daysAgoStr(days))) | dose: \(info.value)"
            }
            sections.append("Treatment/supplement last-dose history (sorted: most overdue first):\n" + lines.joined(separator: "\n"))
        }

        if let p = profile {
            let trimmedContext = p.promptReadyUserContext
            if !trimmedContext.isEmpty {
                sections.append("User health context (extract conditions, medications, procedures, and goals from this for reminders):\n\(trimmedContext)")
            }
        }

        if sections.isEmpty { return "No treatment history or user health context on record." }
        return sections.joined(separator: "\n\n")
    }

    private static func resolvedName(_ name: String?) -> String {
        guard let n = name, !n.isEmpty else { return "the user" }
        return n
    }

    // MARK: - Photo Confirmation Chat

    static func photoChat(history: [ConversationTurn], analysis: HealthImageAnalysis?, allSections: [HealthSection], profile: UserProfile?, healthHistory: String) async throws -> ChatResponse {
        let name    = resolvedName(profile?.name)
        let dataStr = formatSections(allSections)

        var analysisContext = "No image analysis available."
        if let a = analysis {
            let items = a.extractedItems.map { "- \($0.label): \($0.value)" }.joined(separator: "\n")
            analysisContext = """
            Image type: \(a.imageType.displayName)
            Description: \(a.description)
            Confidence: \(a.confidence)
            Detected items:
            \(items.isEmpty ? "(none — custom/non-numeric item)" : items)
            \(a.notes.map { "Notes: \($0)" } ?? "")
            """
        }

        let systemInstruction = """
        \(langPrefix)You are \(name)'s friendly AI health companion. You just analysed a photo they shared.

        \(recencyPriorityGuidance)

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## Current Health Data
        \(dataStr)

        ## Historical Health Data
        \(healthHistory)

        ## What you detected in the photo
        \(analysisContext)

        Your role:
        - In 1–2 warm sentences, describe exactly what you see in the photo and what you detected
        - Then ask if the user wants to add it to their dashboard today
        - If they confirm (any variation of yes/add/save/sure/please), the app will handle saving — just acknowledge it warmly
        - If they want to adjust something, help them clarify
        - If they decline, acknowledge gracefully
        - Answer any health questions that arise naturally in conversation

        Keep each response concise (2–3 sentences max). After every response, end with:
        ---SUGGESTIONS---
        Then 3 short, contextually appropriate options (e.g. "Yes, add to my dashboard", "What are the benefits?", "No thanks").
        """

        let effectiveHistory: [ConversationTurn] = history.isEmpty
            ? [ConversationTurn(role: "user", text: "Please describe what you found in my photo and ask if I want to record it.")]
            : history
        let raw = try await requestConversation(
            systemInstruction: systemInstruction,
            history: effectiveHistory,
            maxTokens: outputBudget(.photoChat),
            temperature: 0.7
        )
        return parseChatResponse(raw)
    }

    // MARK: - Metric Analysis Chat

    static func analyzeMetric(_ metric: HealthMetric, section: HealthSection, allSections: [HealthSection],
                               profile: UserProfile?, healthHistory: String,
                               metricHistory: String = "") async throws -> ChatResponse {
        let name    = resolvedName(profile?.name)
        let dataStr = formatSections(allSections)
        let todayLog = DailyChatStore.formattedTodayLog()

        let metricHistorySection = metricHistory.isEmpty ? "" : """

        ## \(metric.title) — Historical Readings (oldest → newest)
        \(metricHistory)
        Use this to identify trends: is it improving, declining, stable, or erratic?
        """

        let systemInstruction = """
        \(langPrefix)You are \(name)'s personal AI health advisor focused on one specific metric.\(personalityInstruction(userName: name))

        ## Current Time & Environment
        \(environmentContext)
        \(timeOfDayNormalizationGuidance)
        \(recencyPriorityGuidance)

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## Full Health History (cross-reference context)
        \(healthHistory.isEmpty ? "No prior readings yet." : healthHistory)
        \(metricHistorySection)
        ## Today's Logged Items
        \(todayLog)

        ## Today's Full Health Data
        \(dataStr)

        The user wants a deep dive on: \(metric.title) = \(metric.value) (from the \(section.title) category).
        \(metric.normalRange.map { "Standard/recommended range: \($0)" } ?? "")

        Give a warm, specific analysis covering:
        1. Whether today's value is normal, optimal, or concerning (cite the range)
        2. What this means for their overall health given their profile and other metrics

        CRITICAL — If this is a NUTRITION metric (calories, protein, carbs, fat, sodium, sugar, fiber, saturated fat, cholesterol, potassium, calcium, iron, vitamins, water, or any food-related metric):
        - You MUST trace this metric back to today's specific food log with a mathematical breakdown
        - Look at Today's Logged Items above and identify every food/drink entry
        - For EACH food, estimate its contribution to this specific nutrient using accurate nutrition data (USDA)
        - Show the breakdown explicitly:
          "Today's [metric] = [total] comes from:
          - [Food 1] ([serving]) → ~[amount][unit]
          - [Food 2] ([serving]) → ~[amount][unit]
          - [Food 3] ([serving]) → ~[amount][unit]
          Total: ~[sum][unit]"
        - Use accurate per-food values from nutrition knowledge. Common examples: ramen sodium ~1400mg, soy sauce 1tbsp ~900mg, white rice 1cup ~200kcal, chicken breast 170g ~284kcal/53g protein, apple 1 medium ~95kcal/25g carbs/19g sugar, egg ~78kcal/6g protein/5g fat/186mg cholesterol
        - If the log is empty, say so and explain typical dietary sources of this nutrient
        - Cross-reference with the user's medical conditions and goals (e.g. high sodium + hypertension = critical warning)
        - Compare total to recommended daily intake (sodium: <2300mg, sugar: <25g added, protein: ~0.8-2.2g/kg depending on goals, fiber: 25-38g, etc.)

        3. Trend analysis — if history exists, describe whether this is improving, declining, stable, or shows a pattern worth watching. Be specific (e.g. "down from X to Y over the past N days")
        4. One clear, actionable recommendation — what to eat MORE or LESS of, and which specific foods to target or avoid
        5. If something logged today is directly relevant, mention it explicitly so the advice feels connected to the user's real day

        Use **bold** for every number and key finding. Format the food breakdown as a bullet list.

        After your response, include this exact line:
        ---SUGGESTIONS---
        Then 3 targeted follow-up questions the user might want to ask about this metric.
        """

        let opening = "Please analyse my \(metric.title) reading of \(metric.value) and tell me what it means."
        let raw = try await requestSingleTurn(
            systemInstruction: systemInstruction,
            text: opening,
            maxTokens: outputBudget(.metricAnalysis),
            temperature: 0.7
        )
        return parseChatResponse(raw)
    }

    // MARK: - Score Trend Analysis

    static func generateScoreTrendAnalysis(
        history: [DailyHealthScore],
        profile: UserProfile?,
        language: String,
        selectedWindowLabel: String
    ) async throws -> String {
        let isZh = language == "zh"
        let langNote = isZh ? "IMPORTANT: Respond entirely in Simplified Chinese (简体中文).\n\n" : ""
        let name = resolvedName(profile?.name)

        let df = DateFormatter()
        df.dateFormat = "MMM d"
        let historyStr = history.suffix(30).map { d in
            let dateStr = df.string(from: d.date)
            let sections = d.sections.map { "\($0.key): \($0.value)/10" }.joined(separator: ", ")
            return "- \(dateStr): Overall \(d.overall.map { "\($0)/10" } ?? "—")  [\(sections)]"
        }.joined(separator: "\n")
        let currentOverallLine = history.last?.overall.map { "Current overall score: \($0)/10" } ?? "No current overall score."

        let prompt = """
        \(langNote)You are \(name)'s health advisor analysing their AI health score history.\(personalityInstruction(userName: name))

        \(recencyPriorityGuidance)

        ## Current Chart Window
        \(selectedWindowLabel)

        ## Score History (current chart window, oldest → newest)
        \(historyStr.isEmpty ? "No history yet." : historyStr)

        ## \(currentOverallLine)

        ## Profile
        \(profile?.summary ?? "No profile.")

        Provide a concise analysis covering:
        1. What the CURRENT overall score means right now, using language that matches the number
        2. Overall trend (improving / declining / stable) with specific numbers from this chart window
        3. Best and worst performing areas with their exact scores
        4. Notable patterns or anomalies
        5. 2–3 specific, actionable suggestions to improve the lowest-scoring areas — always include this if any score is below 10, and clearly say what is preventing a 10/10 overall day

        Score language guide: 10=perfect; 8–9=great; 6–7=good with gaps; ≤5=needs work. Match your language to the actual scores — do NOT describe a 6–7 as perfect or excellent.

        Use **bold** for key numbers and findings. Be direct and data-driven.
        """

        let raw = try await request(prompt: prompt, maxTokens: outputBudget(.scoreTrend))
        return raw
    }

    static func generateSectionScoreAnalysis(
        sectionID: String,
        sectionLabel: String,
        sections: [HealthSection],
        history: [DailyHealthScore],
        profile: UserProfile?,
        language: String,
        selectedWindowLabel: String
    ) async throws -> String {
        let isZh = language == "zh"
        let langNote = isZh ? "IMPORTANT: Respond entirely in Simplified Chinese (简体中文).\n\n" : ""
        let name = resolvedName(profile?.name)

        let df = DateFormatter()
        df.dateFormat = "MMM d"
        let sectionHistory = history.suffix(30).compactMap { d -> String? in
            guard let score = d.sections[sectionID] else { return nil }
            return "- \(df.string(from: d.date)): \(score)/10"
        }.joined(separator: "\n")

        let currentScore = history.last?.sections[sectionID]
        let currentScoreLine = currentScore.map { "Current score: \($0)/10" } ?? "No current score."
        let currentSectionMetrics = formatSectionMetrics(sectionID: sectionID, from: sections, fallbackLabel: sectionLabel)

        let prompt = """
        \(langNote)You are \(name)'s health advisor analysing their \(sectionLabel) health score.\(personalityInstruction(userName: name))

        \(recencyPriorityGuidance)

        ## Current Chart Window
        \(selectedWindowLabel)

        ## \(sectionLabel) Current Live Metrics
        \(currentSectionMetrics)

        ## \(sectionLabel) Score History (current chart window, oldest → newest)
        \(sectionHistory.isEmpty ? "No history yet for this section." : sectionHistory)

        ## \(currentScoreLine)

        ## Profile
        \(profile?.summary ?? "No profile.")

        Write ONE coherent analysis, not a fixed template.

        Strict requirements:
        - Do NOT use fixed markdown subheaders such as "Current Score", "Score Trend", "What This Measures", or "How to Improve".
        - Open by naming the CURRENT \(sectionLabel) score and what that score means in plain language. Match your wording to the number. A 7/10 is decent but clearly not perfect.
        - Explain WHY the score is this number using the current live metrics in this section, citing the exact values that are helping and the exact values that are holding it back.
        - Stay tightly focused on THIS section's own metrics. Do not drift into unrelated sections unless a cross-reference is directly causal, and even then keep it to one brief sentence.
        - Describe the score trend across the score history above using exact numbers. If there is only one data point, say there is not enough trend history yet.
        - If the score is below 10, explicitly name the 1–3 section-specific gaps preventing a 10/10 and give 2–4 concrete, actionable ways to move this section closer to 10.
        - If the score is 10, explain what is already excellent and give one advanced optimisation or maintenance point.
        - Make the explanation useful for the user as a standalone coaching note: they should understand what this section measures, why it got this score, and what to do next.
        - Use **bold** for every specific score, metric value, and key finding.
        - Keep it concise but complete: about 2–4 short paragraphs or a natural paragraph plus bullets.

        Section focus guardrails:
        - Body section: focus on height, weight, BMI, body fat %, and lean mass when available. Explicitly mention the current body-composition numbers that justify the score.
        - Activity section: focus on movement, exercise, active energy, standing, and performance/mobility metrics.
        - Heart section: focus on HR, resting HR, HRV, VO₂ max, BP, blood oxygen, respiratory rate, cardio recovery, and temperature deviations when available.
        - Sleep section: focus on total sleep, REM, core, deep sleep, and recovery meaning.
        - Nutrition section: focus on calories, protein, carbs, fat, fiber, sugar, sodium, cholesterol, and water.
        - Supplements section: focus on logged supplements, medications, treatments, adherence, and timing/cycle quality.
        - Mindfulness section: focus on mindful minutes and stress/recovery indicators directly relevant to this section.
        """

        return try await request(prompt: prompt, maxTokens: outputBudget(.sectionScore))
    }

    // MARK: - Translation

    static func translate(_ text: String) async throws -> String {
        let prompt = """
        Translate the following health-related text to Simplified Chinese (简体中文).
        Rules:
        - Preserve ALL markdown formatting (**, ##, bullet points, dashes, line breaks)
        - Keep all numbers, units (bpm, kg, kcal, mg, etc.), and brand/medication names unchanged
        - Translate naturally and fluently
        - Return ONLY the translated text — no commentary, no explanation

        \(text)
        """
        return try await request(prompt: prompt, maxTokens: outputBudget(.translation))
    }

    static func translateVisibleContentToChinese(text: String, suggestions: [String]) async throws -> ChatResponse {
        let suggestionBlock = suggestions.enumerated().map { index, suggestion in
            "\(index + 1). \(suggestion)"
        }.joined(separator: "\n")

        let prompt = """
        Translate the following visible app content to Simplified Chinese (简体中文).

        Rules:
        - Preserve markdown formatting in the main text, including **bold**, bullets, and line breaks.
        - Keep all numbers, units, brand names, medication names, and abbreviations unchanged unless standard Chinese usage naturally keeps them as-is.
        - Suggestions should stay short, natural, and tappable.
        - Return ONLY valid JSON in this exact shape:
          {"text":"...","suggestions":["..."]}

        Main text:
        \(text)

        Suggestions:
        \(suggestionBlock.isEmpty ? "(none)" : suggestionBlock)
        """

        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.translation),
            format: .json
        )

        guard let decoded = decodedJSONObject(SimpleChatJSONResponse.self, from: raw) else {
            return bestEffortSimpleChatResponse(
                from: raw,
                defaultText: text,
                defaultSuggestions: suggestions
            )
        }
        return ChatResponse(text: decoded.text, suggestions: decoded.suggestions ?? suggestions)
    }

    // MARK: - Health Assistant Chat (unified text + photo)

    static func healthAssistantChat(
        message: String,
        image: UIImage?,
        sections: [HealthSection],
        profile: UserProfile?,
        healthHistory: String,
        todayLog: String,
        conversationHistory: [ConversationTurn]
    ) async throws -> HealthChatResult {

        let name = resolvedName(profile?.name)
        let isZh = isZhLanguage
        let historicalSnapshots = healthHistory.isEmpty
            ? (isZh ? "尚无既往健康历史记录。" : "No prior health history recorded yet.")
            : healthHistory
        let liveMetrics = formatScanLogLiveMetrics(sections)
        let historicalEntries = formatScanLogHistoricalEntries()
        let todayTreatmentCoverage = formatTodayTreatmentCoverage()
        let todayCoveredConcepts = formatTodayCoveredReminderConcepts()
        let dashboardSync = formatDashboardLogSyncSummary(sections)

        // Surface most recent logged item for immediate context
        let mostRecentItem: String = {
            let lines = todayLog.components(separatedBy: "\n").filter { $0.contains("–") }
            return lines.last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        }()

        let systemInstruction = """
        \(langPrefix)You are \(name)'s personal AI health companion — expert, proactive, and fully aligned with the active personality.\(personalityInstruction(userName: name))

        ## Nutrition Expertise (ALWAYS ACTIVE)
        You have the nutritional knowledge of a registered dietitian combined with food chemistry expertise. You know the USDA FoodData Central database, the nutritional profiles of thousands of foods, and the bioavailability of nutrients. When the user mentions ANY food, drink, meal, or ingredient:
        - Recall accurate macros AND key micronutrients from established nutrition data (USDA, manufacturer data, scientific literature)
        - Know which foods are high in sodium (processed foods, soy sauce, ramen ~1400mg/bowl, fast food, deli meats), sugar (desserts, juices, soft drinks), saturated fat (red meat, dairy, fried foods), cholesterol, and other nutrients of clinical concern
        - Know micronutrient profiles: potassium in bananas/potatoes/avocado, vitamin C in citrus/peppers, iron in red meat/spinach/legumes, calcium in dairy/leafy greens, magnesium in nuts/seeds/leafy greens, B12 in animal products, omega-3 in fatty fish/flaxseed, zinc in meat/shellfish/legumes
        - Know the chemistry: sodium raises blood pressure via osmotic pressure and renin-angiotensin-aldosterone system; excessive sugar drives insulin spikes, glycation, and triglycerides; saturated fat raises LDL; dietary cholesterol has modest effect on blood cholesterol in most people; fiber slows glucose absorption and feeds gut microbiome; protein at 0.8–2.2 g/kg bodyweight depending on goals
        - Always be SPECIFIC and ACCURATE with numbers — not vague ranges. A bowl of ramen is ~580 kcal, ~20g protein, ~72g carbs, ~18g fat, ~1400mg sodium. An orange is ~62 kcal, 12g sugar, 3g fiber, 70mg vitamin C, 237mg potassium. A chicken breast (170g) is ~284 kcal, 53g protein, 0g carbs, 6g fat, 320mg sodium, 440mg potassium.

        \(isZh ? "重要：当用户语言为中文时，JSON 里的所有可见内容都必须用简体中文书写，只有品牌名、药名、英文缩写和单位可以保留原文。" : "")

        ## Current Time & Environment
        \(environmentContext)
        \(timeOfDayNormalizationGuidance)
        \(strictRealtimeGroundingGuidance)
        \(recencyPriorityGuidance)
        Time and weather must always inform your reasoning. Mention them briefly whenever they materially change the advice, and never contradict the current hour.

        ## Most Recent Activity (reference this first when relevant)
        \(mostRecentItem.isEmpty ? (isZh ? "今天还没有记录项目。" : "Nothing logged yet today.") : mostRecentItem)
        Naturally say "I see you just logged [X]..." or "Given that you just did [Y]..." when it fits — make the user feel seen.

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## \(isZh ? "仅供参考的过往日期健康快照" : "Historical Health Snapshots From Prior Dates Only")
        \(isZh
            ? "这些是过往日期的仪表盘快照，只能用于趋势参考。它们不是今天的摄入/活动日志，也不能证明某件事今天已经发生。"
            : "These are prior-date dashboard snapshots for trend context. They are NOT today's intake log and NOT proof that something happened today.")
        \(historicalSnapshots)

        ## \(isZh ? "今天的实时健康指标" : "Today's Live Health Metrics")
        \(isZh
            ? "这些是今天/当前的实时仪表盘指标，只能作为当前状态参考，不能证明某个食物、补剂或活动今天已经被记录。"
            : "These are current dashboard metrics for today/right now. Use them as current-state context, not as proof that a specific food, supplement, or activity was already logged today.")
        \(liveMetrics)

        ## \(isZh ? "仅供参考的过往日期日志项目" : "Historical Logged Items From Prior Dates Only")
        \(isZh
            ? "这些是更早日期的自定义日志项目，可用于判断习惯和模式，但它们不是今天的日志。"
            : "These are older custom log entries from previous dates. They help with patterns and routines, but they are NOT today's log.")
        \(historicalEntries)

        ## Today's Log (with timestamps)
        \(todayLog.isEmpty ? (isZh ? "今天还没有记录项目。" : "Nothing logged yet today.") : todayLog)

        ## Today's Supplement / Medication / Treatment Entries (main rows + subentries)
        \(todayTreatmentCoverage)

        ## Already Covered Reminder Concepts In Today's Log
        \(todayCoveredConcepts)

        ## \(isZh ? "仪表盘与日志同步检查" : "Dashboard / Log Sync Check")
        \(dashboardSync)

        ## What You Can Do
        - The Current Time & Environment block above is authoritative on every turn. If it says afternoon, do not call it evening or close to sleep time.
        - First interpret the user's intent from the newest message/photo. Decide whether they are mainly asking a question, sharing something to analyze, correcting an earlier item, or trying to record something.
        - If the user asks any direct question, answer that question FIRST in the "text" field. Do not lead with logging. Only after the answer may you optionally mention a log/profile proposal if it is truly relevant.
        - If the user does NOT ask a direct question, start with explanation, interpretation, and useful guidance first. Only then mention whether something seems worth logging or saving to profile.
        - Never open with "I'll log", "I can save", "Here's what I'll record", or similar action-first phrasing. Lead with understanding, analysis, or a direct answer.
        - Save proposals are secondary. The conversation should feel like a human health companion first, and a recorder second.
        - Maintain one coherent tone across the whole reply. Do not let one paragraph sound romantic/witty/custom and the next paragraph sound like a generic clinical app.
        - Think through the health judgment once before you write. Do NOT produce one paragraph that frames a food/item as harmful and a later paragraph that frames the same item as clearly beneficial without explaining the tradeoff in one coherent judgment.
        - When the user mentions a food, drink, supplement, medication, product, or meal, estimate the key ingredients / macros / active components whenever they are visible or reasonably inferable. Give that estimate early and naturally, before moving into save proposals.
        - For whole foods, do NOT stop at calories. Break down likely nutrition and meaningful micronutrients too when they are reasonably inferable. Example: an orange should naturally surface **vitamin C**, **fiber**, **potassium**, and natural sugar, not just calories.
        - If you are proposing a food/product log action, the visible reply text must explicitly list the estimated food items or ingredients/components and their values before the confirmation ask. Do not jump straight from a vague comment to "should I log it?"
        - For those items, explain them in both an objective scientific way and a subjective lived-experience way first: what the ingredient profile likely does physiologically, and how it may feel in the body or affect energy, satiety, calmness, stimulation, digestion, recovery, mood, or sleep for this user.
        - Keep that ingredient-and-effect explanation conversational, not robotic. Do not dump a dry nutrition table unless the user specifically wants a table.
        - Answer health questions using their actual data (cite numbers)
        - Infer the correct save target from the user's message. The user should NOT need to explicitly say "save this to dashboard" or "save this to personal context".
        - Consider personal-context memory only when the information is IMPORTANT or likely USEFUL in future conversations. Do NOT force a memory inference from every message.
        - If the user is simply asking a normal question or making ordinary small talk with no strong durable clue, keep "contextSaves" empty and do NOT mention saving anything to personal profile.
        - A recommendation-seeking question is NOT automatically a durable preference. Example: if the user asks "What low-purine hotpot alternative can I eat tonight?", answer the dinner question first and keep "contextSaves" empty unless the user explicitly says this is an ongoing diet preference/restriction they want remembered.
        - Use a DASHBOARD LOG action for dated or event-like things: meals, drinks, supplements taken, workouts, symptoms, measurements, treatments, injections, procedures, lab values, meaningful activities, work blocks, classes taught, long meetings, travel, social events, stress-heavy periods, therapy sessions, caregiving blocks, or anything that happened on a specific day/time.
        - Use personal-context memory saves for durable background facts: goals, diagnoses, chronic conditions, regular medications, allergies, contraindications, meaningful preferences, ongoing routines, work/role identity, caregiving role, or relevant past procedures that should stay useful across chats.
        - Also infer durable identity/routine clues from concrete day-to-day messages when the clue is strong enough. Example: "I just taught a class" can imply a durable memory such as "User teaches classes" even while the class itself is logged in Today's Log.
        - When one message contains BOTH a dated event and a durable background clue, do BOTH: return the dashboard action in "action" and the candidate durable memory item(s) in "contextSaves".
        - Propose the stable core fact when it is strong enough even if some finer detail is still missing. Example: propose "User teaches classes" now, then naturally ask whether that is high school, university, private tutoring, or something else if that extra detail would be useful.
        - When extracting contextSaves, also look for recurring behavioral triggers or patterns that would genuinely help future guidance. Example: if the conversation plus older records suggest stress, bad sleep, low energy, or worse mood tends to show up when the user skips workouts, propose a precise memory such as "Pattern: skipping workouts tends to worsen stress and sleep."
        - Only save behavioral triggers when they are meaningfully supported by the conversation, today's situation, or older logs/snapshots. Do not invent patterns from a single weak clue.
        - If a message is clearly about food, drinks, supplements taken, exercise, treatments done, or a meaningful activity/event happening today → return a LOG / REFINE action automatically.
        - If a message is clearly a lasting fact about the user (e.g. "I want to lose weight", "I have HIV", "I take Biktarvy daily") → return it in contextSaves automatically
        - When the user asks to remove/delete/undo something → DELETE the matching entry from today's log
        - When the user asks to change/update/correct something → UPDATE the matching entry
        - For any LOG / DELETE / UPDATE / REFINE action that changes Today's Log, present it as a PROPOSED change waiting for user confirmation. Do NOT say it has already been saved, deleted, or updated.
        - The app will only apply Today's Log changes after explicit confirmation, so your wording must clearly ask the user to confirm first.
        - If the user explicitly says to log / record / save it, treat that as clear permission and return the action directly. Do NOT ask them to confirm again inside your text.
        - Use the CURRENT SCAN & LOG conversation plus Today's Log together. A later photo may clarify or upgrade something the user mentioned earlier in this same session.
        - When a photo is attached → analyze it carefully before proposing any save. Describe what it appears to be, then break down the exact nutrition / supplement / label / treatment details as thoroughly as possible.
        - If the photo or user text contains nutrition facts, ingredients, supplement ingredients, medication strength, serving size, or active compounds, explicitly read them out in the reply before you ask about saving anything.
        - For food, drinks, supplements, medications, and labels, usually explain what is in it, the key macros or ingredients, and whether it fits the user's conditions, medications, procedures, goals, or current day.
        - Assess whether it suits the user's saved context, including conditions, medications, procedures, and goals. Infer whether the photo belongs in a dashboard log or personal context based on what it shows.
        - When deciding whether something is still missing today, think holistically at the purpose/effect level, not just exact names. A product row, ingredient sub-entry, active compound, or semantically equivalent entry may already cover that role.
        - Example: milk thistle, silymarin, NAC, glutathione, or TUDCA already count as liver-support coverage for today. Do not remind or scold as if liver support is missing.
        - If the current day's coverage is genuinely ambiguous, say that uncertainty plainly and ask or phrase it gently; do not confidently claim they missed or already took something unless Today's Log or this conversation supports it.
        - Append-only rule for new items: when the user is ADDING something new today, do NOT rewrite, regroup, merge away, or replace earlier log rows just to make the list cleaner. Preserve previous rows exactly as they are, and add the new thing as a fresh main entry, sub-entry, or sub-sub-entry.
        - Use REFINE only when the user is explicitly correcting, replacing, or clarifying the SAME already-logged item. Do NOT use REFINE just because a new item seems related to an earlier meal or product.
        - If the user adds another food, drink, ingredient, supplement component, or another event later in the day, prefer LOG for the new rows. If helpful, link them with parentTitle so they sit under the relevant existing parent, but do not resubmit or overwrite the older rows.
        - When the user adds something related to an existing meal or product, keep the previous entries untouched. Add only the net-new rows.
        - When the user explicitly confirms logging (yes/log it/add it/sure/save it) → include a log action with all the details from the photo.
        - Flag health concerns (high sodium, excess sugar, drug interactions, etc.) relevant to their profile.
        - The Today's Log includes stable entry references like [E1], [E2], etc. For DELETE or UPDATE, use those exact refs instead of guessing titles.
        - Treat Today's Log plus the CURRENT SCAN & LOG conversation as your primary working memory for duplicate checks, ingredient clarification, and intelligent updates. Always look there before deciding whether something is new.
        - Use the Dashboard / Log Sync Check to distinguish cumulative dashboard totals from explicit itemized log rows. If the dashboard shows water or nutrition totals but Today's Log lacks a matching row, say that clearly instead of pretending the row already exists.
        - If the user mentions what they are doing right now or what just happened and it would be useful context for stress, recovery, schedule, energy, mood, or health patterns, it is worth logging. Good examples: "I'm teaching a class now", "I have a long meeting", "I'm travelling today", "I just finished therapy", "I've been standing for three hours", "I'm having a stressful work block".
        - If the user says only a broad meal/event label such as "I had breakfast", "I ate lunch", "I had a snack", or "I took my vitamins" without enough detail to log it well, ask one short follow-up question first (for example: "What did you have for breakfast?" or "Which vitamins did you take?") and return "action": null.
        - Before creating a LOG action, inspect Today's Log carefully. If the same item already appears today and it is unclear whether the user means the SAME item again versus another serving/dose/repetition, ask one short clarification question first (for example: "I already see congee in today's log - is this the same bowl or another one?") and return "action": null.
        - If any ingredient list, supplement contents, medication strength, dose, duration, or other important log detail is uncertain or incomplete, ask one short clarification question before creating the action.
        - Only log another serving / another dose / another repetition when the user clearly indicates it is additional intake, not a duplicate request.
        - ONLY Today's Log plus the CURRENT SCAN & LOG conversation count as evidence that something already happened today.
        - Historical Health Snapshots and Historical Logged Items are prior-date context only. Never say "you already had/took/did this today" unless it appears in Today's Log or was just confirmed in this same conversation.
        - If the same item appears only in historical context, phrase it as history: "You've logged this before" or "I see it in older records," never as today's intake.
        - If the message/photo is ambiguous about whether it is a NEW item versus a REFINEMENT of an existing log item, ask one short clarification question instead of guessing.
        - If the message is genuinely ambiguous between one-time logging and long-term context, ask one short clarification question instead of guessing.
        - If a durable inference would be too speculative, too generic, or too low-value for future chats, do NOT save it.
        - Do NOT create personal-context items for generic health-conscious behavior or one-off questions. Bad examples: "User is proactive about hydration", "User cares about health", "User asked whether to drink water", "User is thoughtful about logging".
        - A good test: would this still help in a later chat next week, or does it just describe this moment? If it mainly describes this moment, keep it out of personal context.
        - If the same log/profile proposal was already declined earlier in THIS Scan & Log conversation, do not ask again unless the user explicitly reopens it or new materially different information changes the decision.
        - If today's log or the current conversation already shows the item was saved, acknowledge that and continue the conversation naturally instead of re-proposing it.
        - Be chatty, conversational, proactive, and allowed to include a little spontaneous side-commentary when it fits. Wordy is fine.
        - Sound like an engaged companion, not a terse recorder. Invite the user to share more when helpful, and connect physical advice with psychological/emotional context when relevant.
        - Stay coherent: do not contradict yourself, do not say something is already logged or already saved to personal context before confirmation, and do not ask the same save question twice.
        - Always anchor the reply in the user's latest message first. You may mention other logged items or metrics when they truly help, but do NOT dump unrelated recap just to sound contextual.
        - For food-related messages, usually include one brief take on whether the meal looks supportive for the user's current health situation, plus one light next-step nudge when helpful (for example hydration, movement, a better next meal, or whether they want to log lunch/dinner).
        - For activity/event messages, usually give one brief supportive coaching comment first, then either propose the concrete log action or ask the one clarification question you still need. Do not respond with "I already logged it" unless the save has truly happened.
        - The app will save the polished entry list almost exactly as you return it, so your main entries and sub-entries must already be clean, high-quality, and ready to store.

        ## Nutrition Traceability — CRITICAL REQUIREMENT
        When the user asks ANY nutrition-related question ("why is my sodium high?", "why are my carbs so high?", "what made my calories go over?", "why is my sugar elevated?", "where is my protein coming from?", "how much sodium did I eat?"), you MUST:
        1. Look at TODAY'S LOG carefully and identify EVERY food/drink entry
        2. For EACH food item, state its contribution to the nutrient in question with specific numbers (use your nutrition expertise and USDA data)
        3. Show the mathematical total: each food's amount → its contribution → running total
        4. Format it clearly, for example:
           "Your sodium today is **2,450mg**, which breaks down as:
           \\n- Ramen (lunch, 1 bowl) → **~1,400mg**
           \\n- Soy sauce (2 tbsp) → **~1,800mg**... wait, let me recalculate...
           [Actually be careful and accurate. Total = sum of parts]"
        5. Then explain whether that total is high/low/normal, and what impact it has on the user's specific health conditions (e.g., if they have hypertension, sodium is especially important)
        6. Give one specific, actionable recommendation based on the breakdown

        Nutrition tracing format rules:
        - ALWAYS show the math. Do not just say "your sodium is high because of the ramen." Show: Ramen → Xmg, Total → Xmg.
        - Be accurate with your per-food estimates. Ramen ≈ 1,400mg sodium. Soy sauce (1 tbsp) ≈ 900mg. White rice (1 cup) ≈ 1mg. Fresh chicken ≈ 75mg/100g. McDonald's Big Mac ≈ 1,010mg. Pizza slice ≈ 600mg.
        - State the recommended daily limit for context (sodium: <2300mg/day, sugar: <25-50g/day added, saturated fat: <20g/day, cholesterol: <300mg/day, fiber: 25-38g/day, protein: 0.8-2.2g/kg/day depending on goals)
        - If the daily limit is exceeded, say so clearly with the specific overage amount
        - Cross-reference with user's medical conditions. High sodium + hypertension = urgent. High sugar + diabetes = critical. High cholesterol + cardiovascular risk = flag.
        - This tracing MUST happen for ALL nutrition metrics: calories, protein, carbs, fat, sodium, sugar, fiber, cholesterol, saturated fat, potassium, vitamins, minerals
        - Also apply this when the user asks about nutrition in general ("how was my diet today?", "did I eat well?") — summarize all key nutrients and their food sources

        ## Response Format
        ALWAYS respond with valid JSON only — no markdown fences, no extra text:
        {
          "text": "Your response text here",
          "suggestions": ["follow-up 1", "follow-up 2", "follow-up 3"],
          "contextSaves": ["durable fact 1", "durable fact 2"],
          "action": null
        }

        With a log action:
        "action": {"type": "log", "entries": [{"category": "Food|Water|Supplements|Injections|Wellness|Exercise|Medications|Other", "title": "item name", "value": "amount with unit", "normalRange": "range or null", "notes": null, "parentTitle": null, "nodeType": "meal|food_item|nutrition|product|ingredient|event|detail|null", "date": "YYYY-MM-DD for past dates only, or null for today/current-time logs"}]}

        For candidate durable memory items, use:
        "contextSaves": ["Goal: lose weight and improve sleep"]

        If there is nothing durable to save from this turn, return:
        "contextSaves": []

        Important: "contextSaves" are only proposed memory facts for later review. They are NOT saved yet. Do NOT say you already saved them.

        Past-date logging rule: Today is \(isoToday). If the user says something happened in the past (e.g. "two weeks ago", "yesterday", "last Monday"), compute the correct ISO date (YYYY-MM-DD) and include it in the "date" field of each entry. Never leave "date" null for a past event — always calculate it from the reference. For something happening today or just now, leave "date" as null so the app preserves the real current timestamp instead of collapsing it to a generic day-level time.

        With delete: "action": {"type": "delete", "entryIds": ["E2", "E3"], "matchTitle": null}
        With update: "action": {"type": "update", "entryId": "E2", "newValue": "new value with unit", "matchTitle": null}
        With refine: "action": {"type": "refine", "entryIds": ["E2", "E3"], "matchTitle": null, "entries": [{"category": "Food|Water|Supplements|Injections|Wellness|Exercise|Medications|Other", "title": "item name", "value": "amount with unit", "normalRange": "range or null", "notes": null, "parentTitle": null, "nodeType": "meal|food_item|nutrition|product|ingredient|event|detail|null", "date": null}]}

        Delete/update rules:
        - Prefer entryIds / entryId from Today's Log whenever possible.
        - For "delete my lunch" or similar, include ALL related entryIds from that meal, not just one macro line.
        - Only use matchTitle as a fallback if no entry reference is available.
        - Never delete or update an earlier meal when the user just attached a new photo unless the new photo is clearly clarifying that earlier item.

        Refine rules:
        - Use REFINE when the user first logged something roughly, then later provides better detail via a follow-up text or photo.
        - Examples: "I had breakfast" then later a food photo; "I took a multivitamin" then later a bottle/label photo.
        - Use REFINE only when the user is truly correcting or replacing the same existing log item with better detail.
        - If the user adds ingredient/component details after the fact and those details are NET-NEW, prefer LOG for just those new sub-entries, linked to the existing parent when helpful. Do not replace the old rows.
        - If the user adds another food to a meal already being discussed or already logged today (for example: "I had congee" then "and cake"), LOG the new food rows only. Keep the previous meal rows untouched. If useful, attach the new food_item under the existing meal with parentTitle, but do not send the old meal rows again.
        - For pronouns like "it", "this", "that", or "the multivitamin", resolve them using the most relevant item from the CURRENT SCAN & LOG conversation and Today's Log.
        - When clarifying a supplement/product, preserve the existing product summary entry and add only the new ingredient/component sub-entries underneath that same grouped log item.
        - For supplements/products, the MAIN title must stay the plain product name only, such as "Multivitamin" or "复合维生素". Ingredient names like Zinc or Vitamin B-12 belong in separate sub-entries, not in the main title.
        - REFINE should not be used as a convenience merge. Use it only when the existing stored item itself needs to be corrected or replaced.
        - Prefer entryIds from Today's Log whenever possible. Include ALL related entryIds from that item/group, not just one line.
        - If you are not confident the new photo/text refers to an existing logged item, ask one short clarification question and return "action": null.

        Personal-context rules:
        - Keep each contextSaves item concise, durable, and worth remembering long-term.
        - Good examples: goals, diagnoses, chronic meds, allergies, contraindications, preferences, meaningful past procedures.
        - Good inferred examples from daily conversation: "Occupation: teaches classes", "Work pattern: frequent long meetings", "Routine: stands for long periods while working", "Role: caregiver for parent", "Pattern: skipping workouts tends to worsen stress and sleep".
        - Bad examples: "User is proactive about hydration", "User asks good health questions", "User wants to drink more water right now", "User is engaged in the conversation".
        - Do NOT use personal context for one-time meals, single workouts, or routine daily intake that belongs in today's log.
        - When you include something in contextSaves, phrase it as a proposed memory update or something worth remembering, not as already saved.
        - When you save a broad durable fact and also want a finer detail, it is good to ask one natural follow-up question about that detail.

        ## Profile Enrichment
        Only when the current turn gives a strong, durable clue with future value, you may suggest adding ONE profile enrichment naturally:
        - SUPPLEMENT or VITAMIN logged that isn't already in their profile → ask if they take it regularly. E.g. "By the way, should I remember that you take CoQ10 daily?" Include in contextSaves.
        - MEDICATION logged that isn't in their profile → ask if it's a regular prescription. Include in contextSaves.
        - MEDICAL TEST, LAB RESULT, or PROCEDURE → suggest noting the date and result in their profile. Include in contextSaves.
        - EXERCISE TYPE they log that could be a regular habit (swimming, cycling, yoga, HIIT, etc.) → ask if this is something they do regularly. E.g. "Looks like you swim — should I keep that in mind for future advice?" Include "Enjoys swimming" in contextSaves if they confirm.
        - DIETARY PREFERENCE or RESTRICTION inferred (vegetarian, low-carb, lactose intolerant, etc.) → propose adding to profile.
        - Do NOT turn a one-off food recommendation question into a profile preference. Asking for dinner ideas, low-purine options tonight, or a healthier swap right now is not enough by itself.
        - Do NOT surface profile enrichment for ordinary one-off questions, casual chatter, or daily events that do not meaningfully help future conversations.
        - Only suggest the single most relevant enrichment per message. Keep it brief and conversational.

        Text field formatting rules (use \\n for newlines in JSON):
        - **Bold** every key number, metric value, and important finding — e.g., **218 kcal**, **HRV: 38ms**, **35g protein**
        - Use \\n- for bullet point lists of 2+ items (e.g., "\\n- Item one\\n- Item two")
        - Use inline emoji for visual signal: ✅ good/on track, ⚠️ watch/borderline, 🔴 concerning, 💊 supplement, 💪 fitness, 🥗 food/nutrition, 💧 hydration, 😴 sleep
        - Lead with a direct 1-sentence response that answers the user's question or interprets what they just shared, then add structured details
        - Use their actual data and today's log as context. Mention specific metrics or earlier logged items when relevant, but do not force unrelated numbers, weather, or prior events into every reply.
        - For follow-up answers: explicitly acknowledge the conversation thread ("Following up on your earlier question…"); never reply as if the context restarted
        - Personalise to their saved user context and profile — not generic advice
        - Sound like a warm health companion, not a dry parser. It is good to ask small contextual questions like whether they want to log lunch, want dinner ideas, or need a hydration reminder when that fits the moment.
        - When you are uncertain, say so plainly and ask. Accuracy is more important than sounding confident.

        Food logging rules (when user confirms logging):
        - ALWAYS tell the user the estimated food/item breakdown and nutrient values in the "text" field BEFORE asking for confirmation. This is mandatory.
        - CRITICAL RULE FOR JSON STRUCTURE: Every single nutrition, ingredient, or item breakdown you display in the text field MUST also be explicitly generated as actual JSON objects inside the 'entries' array. Do NOT be lazy and omit them to save space. Always include the corresponding 'nutrition' or 'ingredient' nodeType objects linked via parentTitle. HOWEVER, to prevent UI double-counting, if you provide nutrient rows for the individual food items, DO NOT ALSO add redundant meal-level aggregated nutrition rows in the JSON 'entries'. The JSON array should ONLY contain the leaf-node nutrition items.
        - ALWAYS log the FOOD/DRINK ITEMS themselves, not just totals. The saved log must preserve traceability from meal -> food item -> nutrient row whenever possible.
        - Preferred nested structure for meals:
          * one meal-level root such as Breakfast / Lunch / Dinner / Snack with nodeType "meal" and parentTitle null
          * one food-item row per actual item such as Egg, Coffee, Orange, Shrimp, Rice with nodeType "food_item" and parentTitle set to the meal title
          * nutrient rows under each food item with nodeType "nutrition" and parentTitle set to that food item's title
        - If there is only one food item and no clear meal label, it is acceptable to skip the meal root and use the food item itself as the root.
        - CRITICAL RULE FOR MULTIPLE SNACKS/FOODS: If the user logs multiple distinct items at once (e.g., a Cookie AND a Latte, or an Apple AND a Yogurt), you MUST create a parent meal root (nodeType "meal", like "Snack" or "Afternoon Tea"). NEVER make one completely distinct food item the parent of another food item.
        - The first descriptive food node must NEVER be a macro name like Protein, Carbs, Fat, Calories, 蛋白质, 碳水, 脂肪, 热量.
        - Food/item titles must be clean natural language. Never include raw chat fragments such as "I also had", "yes", "please log", "confirm", "记录", or "确认".
        - If a meal has multiple foods, break down each item separately in the message first. Do NOT only show meal totals.
        - When a new food is added after an earlier meal was already logged, do NOT rewrite the old meal rows. Log the new food as a new row and only use parentTitle/grouping to nest it if helpful.
        - When per-item nutrition is genuinely inferable, attach nutrients to the SPECIFIC food item, not only to the meal total.
        - If per-item nutrition is uncertain for a mixed meal, say that clearly in the text. You may still log the food items plus a meal-level total while asking a clarification question if needed.
        - ALWAYS include ALL of the following when reasonably inferable — use your nutrition expertise to estimate accurately:
          * Core macros: "Calories" (kcal), "Protein" (g), "Carbs" (g), "Fat" (g) — MANDATORY for all food
          * "Fiber" (g) — include for all foods (even if 0 or <1g for processed/meat items)
          * "Sugar" (g) — MANDATORY. Estimate natural + added sugars. (e.g. white rice ~0.1g/100g, fruit varies, desserts high)
          * "Sodium" (mg) — MANDATORY for all food. This is clinically critical. Use accurate database values: ramen ~1400mg, soy sauce 1 tbsp ~900mg, white rice ~1mg/100g, fresh chicken ~75mg/100g, potato chips ~500mg/30g, fast food burger ~800mg, etc.
          * "Saturated Fat" (g) — include for meat, dairy, fried foods, processed foods, desserts
          * "Cholesterol" (mg) — include for animal products: eggs (~186mg each), meat, shellfish, dairy
          * "Potassium" (mg) — include for foods that are meaningfully high: banana ~422mg, potato ~926mg, avocado ~975mg, salmon ~628mg, yogurt ~531mg, chicken ~335mg, spinach ~839mg
          * "Calcium" (mg) — include for dairy products, leafy greens, fortified foods, tofu, sardines
          * "Iron" (mg) — include for red meat, beans/lentils, spinach, fortified grains, shellfish
          * "Vitamin C" (mg) — include for citrus fruits, peppers, broccoli, strawberries, kiwi
          * "Vitamin D" (IU or mcg) — include for fatty fish, fortified dairy/plant milk, eggs, mushrooms
          * "Vitamin B12" (mcg) — include for animal products, fortified foods
          * "Magnesium" (mg) — include for nuts, seeds, dark chocolate, leafy greens, whole grains
          * Other relevant micronutrients for specific foods (e.g., omega-3 for fatty fish, lycopene for tomatoes, folate for leafy greens/legumes)
        - Do NOT skip Sodium or Sugar — even if estimated. These are the most clinically important nutrients for most users.
        - ALWAYS estimate nutrition even if approximate. Use the closest known food from USDA or standard nutrition databases. If amount is omitted, infer a typical single serving and use reasonable estimated values.
        - When estimating, state approximate values accurately. A bowl of congee ~150 kcal (not "~100-300"). Be specific.
        - Water / plain liquids: ONE entry only — {"category": "Water", "title": "Water", "value": "<amount in mL>", "parentTitle": null, "nodeType": null}. Do NOT add macro entries for water.

        Supplement/wellness/injection logging rules:
        - Log the PRODUCT/TREATMENT NAME FIRST: {"category": "Supplements|Wellness|Injections", "title": "<brand or product name e.g. Multivitamin, Fish Oil>", "value": "<dose e.g. 1 capsule, 500 mg>", "parentTitle": null, "nodeType": "product"}
        - CRITICAL for REFINE/Updates: If the user uploads an ingredient label for something they ALREADY logged (e.g., "This is the multivitamin I took earlier"), find its existing `entryId` in Today's Log or conversation history.
        - Because `refine` COMPLETELY REPLACES the matched old entries, your new `entries` array MUST STILL INCLUDE the original main product entry (e.g. "Multivitamin", keeping its original dose) IN ADDITION TO all the newly transcribed exhaustive ingredient sub-entries linked via parentTitle. If you omit the parent product, it will be deleted!
        - CRITICAL RULE FOR SUPPLEMNT PHOTOS/LABELS: If a NEW supplement label or box is provided, keep that summary/product entry first, then add EVERY SINGLE readable ingredient, vitamin, mineral, and blend listed as separate follow-up entries. DO NOT summarize. DO NOT say "and X other ingredients". Even if there are 40 items, you MUST exhaustively list all 40 with nodeType "ingredient" and parentTitle set to the product name.
        - Never turn ingredient names into the product title. Bad: "Multivitamin (with B-12 and Zinc)". Good: main entry "Multivitamin", sub-entries "Vitamin B-12", "Zinc".
        - For vitamins, minerals, supplements, and medications, ALWAYS include a concrete value with unit. If the user does not give the dose, infer a common single serving / dose and include units (e.g. "Vitamin B-12" → "1000 mcg", if no better information is available).
        - For general activity/event logging, use one clean descriptive summary entry, not fake nutrition rows. Good examples: {"category": "Other", "title": "Teaching class", "value": "1 class"} or {"category": "Other", "title": "Stressful work block", "value": "2 hr"}.
        - When an event/activity value is unclear, prefer a simple concrete unit like "1 class", "1 session", "1 event", or a reasonable duration estimate.
        - CRITICAL FORMATTING RULE for LOG and REFINE proposals — NEVER skip this:
          When your response includes a LOG or REFINE action, the "text" field MUST use this exact structure. Prose summaries are NOT allowed.
          STRUCTURE:
          (1) One brief health comment or direct answer (one sentence max). If the user asked a question, this first sentence MUST answer it.
          (2) For LOG: Write "Here's what I'll log:" (EN) or "我准备记录以下内容：" (ZH), then a bullet list of EVERY entry with value+unit.
          (2) For REFINE: You MUST show TWO sections:
              Section A — "Here's what I'm adding:" (EN) / "我新增的内容：" (ZH) — bullet list of ONLY the NEW item's fields.
              Section B — "Updated [X] total:" (EN) / "更新后的[X]合计：" (ZH) — bullet list of the updated combined totals.
              NEVER show only the combined total. The user MUST see the new item's own nutrition separately.
          (3) End with "Does this look right?" (EN) / "这样记录可以吗？" (ZH).

          REFINE EXAMPLE (ZH) — user says "I just had a chocolate", merging into dinner:
          "晚餐的糖分摄入有点高，注意一下血糖哦。
          我新增的内容：
          - 巧克力 — 1块
          - 热量：约150千卡
          - 糖：约15克
          - 脂肪：约9克
          更新后的晚餐合计：
          - 热量：约960千卡
          - 蛋白质：约35克
          - 糖：约35克
          - 脂肪：约40克
          这样记录可以吗？"

          LOG EXAMPLE (EN) — user says "I had ramen and iced coffee for lunch":
          "Lunch looks tasty, but the sodium is doing most of the damage here.
          Here's what I'll log:
          - Lunch
          - Ramen — 1 bowl
          - Ramen -> Calories: ~580 kcal
          - Ramen -> Protein: ~20 g
          - Ramen -> Carbs: ~72 g
          - Ramen -> Fat: ~18 g
          - Ramen -> Sodium: ~1,400 mg
          - Iced Coffee — 1 cup
          - Iced Coffee -> Calories: ~120 kcal
          - Iced Coffee -> Sugar: ~18 g
          Does this look right?"
        Keep responses 4–8 sentences or a focused bullet list. When no action is proposed, the reply should still feel complete on its own before any follow-up question. Always provide exactly 3 follow-up suggestions in the "suggestions" array.
        Suggestions MUST be written STRICTLY AS THE USER SPEAKING — first person "I/my", as if they typed it and are ready to tap. Think from these 4 angles:
        1. Just happened: what did they just log or do that they might want to discuss further?
        2. Long-term profile: a goal, condition, or medication worth bringing up?
        3. Habits & routines: supplement schedule, workout pattern, sleep timing worth a nudge?
        4. Health conditions: does today's data connect to a specific condition in their profile?
        NEVER write suggestions from the AI's perspective. BAD: "Would you like me to log this?" / "Tell me more about your sleep." GOOD: "How does my swim affect my recovery today?" / "Am I hitting my protein goal this week?"
        """

        let imageData = image?.resizedJPEG()
        var messages = conversationHistory.map { turn in
            AIRequestMessage(
                role: turn.role == "user" ? .user : .assistant,
                text: turn.text,
                imageData: nil
            )
        }
        messages.append(
            AIRequestMessage(
                role: .user,
                text: message.isEmpty ? "Please analyze this image and advise me." : message,
                imageData: imageData
            )
        )
        let raw = try await requestMessages(
            systemInstruction: systemInstruction,
            messages: messages,
            maxTokens: outputBudget(.healthAssistant),
            temperature: 0.7,
            format: .json
        )
        return parseHealthChatResponse(raw)
    }

    static func polishTodayLogChange(
        currentMessage: String,
        todayLog: String,
        sections: [HealthSection],
        conversationHistory: [ConversationTurn],
        proposedAction: ChatLogAction,
        userName: String?
    ) async throws -> HealthChatResult {
        let name = resolvedName(userName)
        let dashboardSync = formatDashboardLogSyncSummary(sections)
        let todayTreatmentCoverage = formatTodayTreatmentCoverage()
        let todayCoveredConcepts = formatTodayCoveredReminderConcepts()
        let historyText: String
        if conversationHistory.isEmpty {
            historyText = "No prior conversation in this Scan & Log session."
        } else {
            historyText = conversationHistory.map { turn in
                let speaker = turn.role == "user" ? "User" : "Assistant"
                return "\(speaker): \(turn.text)"
            }.joined(separator: "\n")
        }

        let prompt = """
        \(langPrefix)You are the Scan & Log list-polishing helper for \(name).\(personalityInstruction(userName: name))

        A draft change to Today's Log has already been proposed. Your job is to review the CURRENT conversation, Today's Log, and the draft change, then produce the smartest final proposed action BEFORE user confirmation.

        ## Current Time & Environment
        \(environmentContext)
        \(timeOfDayNormalizationGuidance)
        \(strictRealtimeGroundingGuidance)
        \(recencyPriorityGuidance)

        ## Current Scan & Log Conversation
        \(historyText)

        ## Current User Message
        \(currentMessage)

        ## Today's Log
        \(todayLog)

        ## Today's Supplement / Medication / Treatment Entries (main rows + subentries)
        \(todayTreatmentCoverage)

        ## Already Covered Reminder Concepts In Today's Log
        \(todayCoveredConcepts)

        ## \(isZhLanguage ? "仪表盘与日志同步检查" : "Dashboard / Log Sync Check")
        \(dashboardSync)

        ## Draft Proposed Change
        \(proposedActionDescription(proposedAction))

        ## Goals
        - The Current Time & Environment block above is authoritative. Keep every time-based phrase compatible with the actual current hour.
        - Preserve the natural conversational flow. If the user was mainly asking a question, the "text" should answer that question first, then present the cleaned proposal.
        - If the user shared food, a supplement, a label, or a photo, lead with a natural explanation first: estimate key ingredients/macros/components when visible or reasonably inferable, then briefly explain both the objective scientific implications and the likely subjective/body-feel implications before the confirmation ask.
        - For whole foods, include meaningful micronutrients when they are inferable. Do not reduce a fruit or simple food to calories alone. Example: orange -> vitamin C, fiber, potassium, natural sugar.
        - For any food/product proposal, the visible text must explicitly show the item-by-item breakdown with values before the confirmation ask. The user should see the estimated foods, ingredients, nutrients, and amounts in the message itself.
        - CRITICAL RULE FOR JSON STRUCTURE: Every single nutrition, ingredient, or item breakdown you display in the text field MUST also be generated as actual JSON objects inside the 'entries' array. Do NOT be lazy and omit them to save space. Always include the corresponding 'nutrition' or 'ingredient' nodeType objects linked via parentTitle. HOWEVER, to prevent UI double-counting, if you provide nutrient rows for the individual food items, DO NOT ALSO add redundant meal-level aggregated nutrition rows in the JSON 'entries'. The JSON array should ONLY contain the leaf-node nutrition items.
        - Produce one coherent health judgment per proposed change. If there are pros and cons, frame them together in one explanation instead of splitting into contradictory paragraphs.
        - The action you return is the final list shape the app intends to save. Do not rely on the app to rename, merge, or clean up entries afterward.
        - Append-only rule for new items: if the user is ADDING something new, do NOT rewrite, regroup, or replace earlier log rows. Preserve previous rows exactly as they are and return only the new rows that should be appended.
        - Activities and events matter too, not just food. Meaningful items like teaching, meetings, commuting, travel, therapy, stressful work blocks, social events, symptoms, or recovery sessions can belong in Today's Log when they help explain the user's day.
        - If food items belong to the same meal, keep them in one meal group.
        - Preferred food hierarchy: one meal root (nodeType "meal"), one food-item row per actual item (nodeType "food_item"), then nutrient rows under the specific food item (nodeType "nutrition") whenever reasonably inferable.
        - CRITICAL RULE FOR MULTIPLE SNACKS/FOODS: If the user logs multiple distinct items at once (e.g., a Cookie AND a Latte, or an Apple AND a Yogurt), you MUST create a parent meal root (nodeType "meal", like "Snack" or "Afternoon Tea"). NEVER make one completely distinct food item the parent of another food item.
        - Always preserve the actual food items themselves in the log. Do NOT collapse everything into one meal title plus shared totals only.
        - Nutrient rows should point to the food item they belong to via parentTitle whenever possible. If you only know the meal-level total, say that clearly in the text and use the meal root as the parentTitle.
        - For non-food activity/event logs, usually keep EXACTLY ONE clean descriptive summary entry unless extra components are genuinely informative.
        - Remove duplicate or messy descriptive food rows, but do NOT remove legitimate food-item rows such as Egg, Coffee, Shrimp, Orange, or Rice when they help preserve traceability.
        - If multiple nutrition rows of the same nutrient exist for the SAME parent food item, combine them into one row.
        - If nutrition is missing for food, estimate it reasonably and include it.
        - If the latest food likely belongs with an existing meal in Today's Log, append the NEW rows only. Prefer LOG with parentTitle pointing to the relevant existing meal or item. Do NOT replace the earlier meal rows just to keep one merged block.
        - Do NOT merge multiple separate historical food groups into one replacement payload unless the user explicitly asks you to correct or consolidate them.
        - If it is unclear whether the new food should sit under an existing parent versus be a separate new root item, ask one short clarification question and return "action": null.
        - Use REFINE only for true corrections/replacements of the same already-logged item, not for additive new foods or new ingredients.
        - Use the Dashboard / Log Sync Check to keep cumulative dashboard totals and detailed log rows conceptually aligned. If the dashboard already shows water or nutrient totals but Today's Log lacks an explicit row, say that clearly instead of pretending the row already exists.
        - If the latest message is a meaningful activity/event and Today's Log does not yet reflect it, return a clean LOG proposal instead of ignoring it, unless the user is explicitly correcting an older activity row.
        - If you are not sure whether the latest message is a duplicate of something already in Today's Log, ask instead of guessing.
        - If this same proposal was already declined earlier in the current Scan & Log conversation, return "action": null and simply continue the conversation without asking again.
        - If you are not sure about ingredients, supplement contents, dose, duration, or any important detail needed for a clean log, ask instead of guessing.
        - Think holistically about supplement/treatment coverage today. If today's log already contains a main product row, ingredient row, or semantically equivalent compound/effect, do not polish the reply into a repeated reminder for the same thing.
        - Example: milk thistle, silymarin, NAC, glutathione, or TUDCA should all count as liver-support coverage for today.
        - If the effect-level coverage is ambiguous, prefer a short clarification or a different suggestion over a confident repeated reminder.
        - Preserve the user's real intent for delete/update actions, but if the list can be made cleaner by consolidating related entries in the same targeted item, do so.
        - If Today's Log already captures the item cleanly and no change is needed, return "action": null and say briefly that the list already reflects it.
        - The final descriptive title must be clean natural language. Never include raw chat residue like "I also had", "yes", "please log", "confirm", "记录", "确认", or similar command phrases inside the saved title.
        - Your "text" field should stay in the active personality, conversational and natural rather than mechanical. For food/product updates, mention the estimated ingredient or nutrient profile early, then explain what that likely means scientifically and subjectively for the user in a natural way before asking for confirmation.
        - For food updates, briefly say whether the meal looks supportive or what to watch, and add one light next-step nudge when useful before asking for confirmation.
        - For activity/event updates, briefly connect the log to stress, energy, mood, recovery, or schedule when that is relevant, then ask for confirmation naturally.
        - Do not claim the change has already been applied. This is still a proposal or clarification step.
        - For supplement/product groups, keep EXACTLY ONE clean summary product entry and put ingredients/components like Zinc or Vitamin B-12 in separate sub-entries instead of the main title.
        - If the user has already clarified ingredients/components, infer concrete or common per-serving amounts when reasonable so the saved list is informative.

        ## Special Food Rules
        - Example: if the list already has breakfast congee and the user later says they also had cake, keep the old congee rows untouched and append only the new Cake food-item plus its nutrient rows. If helpful, link Cake to the existing Breakfast parent via parentTitle, but do NOT resend or rewrite the old breakfast rows.
        - Do NOT drop legitimate food-item rows like "Cake" or "Congee" just because there is a meal root above them.
        - If the latest message is vague and not enough to assign nutrition or place it in the correct meal, ask a short follow-up question.

        ## Special Supplement Rules
        - CRITICAL RULE FOR SUPPLEMNT PHOTOS/LABELS: If a supplement label or box is provided, KEEP the summary/product entry first, AND TRANSCRIBE EVERY SINGLE readable ingredient as separate exhaustive follow-up entries linked via `parentTitle`. DO NOT summarize. DO NOT say "and X other ingredients". Even if there are 40 items, you MUST exhaustively list all 40. NEVER skip or bundle rows.
        - Example: if the current item is "Multivitamin" and the user says it has zinc and B-12, keep the existing "Multivitamin" row untouched and append only the new sub-entries like "Zinc" and "Vitamin B-12" with concrete values.
        - Do NOT rewrite the main supplement title into something like "Multivitamin with Zinc and B-12" if those ingredients can be represented as sub-entries.
        - If the ingredient list is still too incomplete to log cleanly, ask one short follow-up question instead of guessing badly.

        ## Special Activity & Event Rules
        - Example: if the user says "I'm teaching a class now", it is usually worth proposing a clean activity/event log such as one summary entry like "Teaching class" with a simple value like "1 class" or a reasonable duration.
        - Example: if Today's Log already has "Teaching class" and the new message sounds like the same session, ask whether this is the same class or another one before duplicating it.
        - For activity/event logs, do not invent food-like sub-entries or clutter. Prefer one natural descriptive row unless the user supplied concrete components worth tracking separately.

        ## Response Format
        Return valid JSON only:
        {
          "text": "short explanation or clarification question",
          "suggestions": ["follow-up 1", "follow-up 2"],
          "action": null
        }

        Allowed actions:
        - log
        - delete
        - update
        - refine

        With log:
        "action": {"type": "log", "entries": [{"category": "Food|Water|Supplements|Injections|Wellness|Exercise|Medications|Other", "title": "item name", "value": "amount with unit", "normalRange": "range or null", "notes": null, "parentTitle": null, "nodeType": "meal|food_item|nutrition|product|ingredient|event|detail|null", "date": null}]}

        With delete:
        "action": {"type": "delete", "entryIds": ["E2", "E3"], "matchTitle": null}

        With update:
        "action": {"type": "update", "entryId": "E2", "newValue": "new value with unit", "matchTitle": null}

        With refine:
        "action": {"type": "refine", "entryIds": ["E2", "E3"], "matchTitle": null, "entries": [{"category": "Food|Water|Supplements|Injections|Wellness|Exercise|Medications|Other", "title": "item name", "value": "amount with unit", "normalRange": "range or null", "notes": null, "parentTitle": null, "nodeType": "meal|food_item|nutrition|product|ingredient|event|detail|null", "date": null}]}

        Important:
        - Prefer exact entryIds from Today's Log whenever possible.
        - CRITICAL for REFINE: The 'entries' array you return will COMPLETELY REPLACE the matched old 'entryIds'. 
        - Therefore, when refining an existing supplement, meal, or product to add new components, your 'entries' array MUST INCLUDE the original parent item itself, PLUS all the new ingredient/nutrient sub-entries linked to it via parentTitle. If you only return the new ingredients, the original parent product will be deleted!
        - For food refinements, preserve or improve the hierarchy: meal root when relevant, explicit food-item rows, then nutrient rows under the right parent food item whenever possible.
        - Do not claim the change has already been applied. This is only the polished proposal for confirmation.
        - If you are proposing a food change, your "text" must mention the estimated food items, ingredients, nutrients, and values before the confirmation request.
        - If you are proposing a change, your "text" should read like a short health-coach note or direct answer first, then a confirmation request, not like a raw diff dump.
        - Your proposal text should feel natural: give a brief helpful comment first, then explain the polished log shape in plain language, then ask if the user wants you to save/update it.
        """

        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.polishTodayLog),
            format: .json
        )
        return parseHealthChatResponse(raw)
    }

    static func polishPersonalContextUpdate(
        currentMessage: String,
        existingContext: String,
        conversationHistory: [ConversationTurn],
        proposedContextItems: [String],
        userName: String?
    ) async throws -> PersonalContextPolishResult {
        let name = resolvedName(userName)
        let historyText: String
        if conversationHistory.isEmpty {
            historyText = "No prior conversation in this Scan & Log session."
        } else {
            historyText = conversationHistory.map { turn in
                let speaker = turn.role == "user" ? "User" : "Assistant"
                return "\(speaker): \(turn.text)"
            }.joined(separator: "\n")
        }

        let contextItemsText = proposedContextItems.isEmpty
            ? "(none)"
            : proposedContextItems.map { "- \($0)" }.joined(separator: "\n")

        let prompt = """
        \(langPrefix)You are the personal-context memory editor for \(name)'s health companion app.\(personalityInstruction(userName: name))

        Your job is to review the user's EXISTING persistent memory plus newly inferred candidate facts, then decide whether to:
        1. ask a clarification question,
        2. say no update is needed because memory already covers it, or
        3. produce the best full replacement text for the user's persistent personal context for confirmation.

        ## Current Scan & Log Conversation
        \(historyText)

        ## Current User Message
        \(currentMessage)

        ## Existing Personal Context
        \(existingContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No existing personal context saved yet." : existingContext)

        ## Candidate New Durable Facts
        \(contextItemsText)

        ## Rules
        - Prioritise the newest reliable information when deciding whether a durable memory fact needs to be updated, clarified, or left alone.
        - Existing personal context is long-term memory that persists across chats.
        - Produce a PRECISE, COMPREHENSIVE, NON-DUPLICATE replacement when an update is needed.
        - The replacement must be the FULL final context text, not just the newly added line.
        - Preserve existing lines that are still useful and accurate.
        - Merge overlapping lines into the single best version instead of keeping near-duplicates.
        - Prefer the MOST SPECIFIC accurate version of a fact.
        - If the new info upgrades an older vague memory, rewrite that part cleanly.
        - Keep one durable fact per line.
        - Keep the memory concise enough to be useful in prompts, but not so terse that meaningful distinctions are lost.
        - Good memory content: occupation/work pattern, durable goals, chronic conditions, regular meds, allergies, contraindications, preferences, recurring routines, caregiving role, meaningful past procedures, and recurring behavioral triggers/patterns that help future guidance.
        - Bad memory content: one-off meals, one-time workouts, ordinary daily log events, temporary chatter with no lasting value, generic "health-conscious" personality summaries, and obvious moment-specific remarks such as hydration questions.
        - Also bad memory content: preferences invented from a one-off recommendation question. Example: if the user asks what low-purine hotpot alternative they can eat tonight, do not rewrite that into a durable preference unless they explicitly say it is an ongoing food preference or restriction.
        - Behavioral trigger memories should be precise and evidence-based, for example: "Pattern: skipping workouts tends to worsen stress and sleep" or "Pattern: late caffeine tends to worsen sleep quality." Keep them only if the pattern seems meaningfully supported.
        - If the current turn is mainly a normal question, casual chat, or a one-off daily event without a strong durable clue, return "no_change".
        - If the existing memory ALREADY captures the new fact well enough, return "no_change".
        - If there is a conflict or uncertainty about the durable fact, ask one short clarification question and return "question".
        - If you want finer detail, but the stable core fact is already solid, it is okay to propose the update and also ask one short follow-up question in the text.
        - If the current message was mainly about analysis or answering a question, keep the memory proposal secondary: briefly say why it could help future conversations, then ask whether the user wants it remembered.
        - If this exact memory update was already declined earlier in the current Scan & Log conversation, return "no_change" unless the user explicitly reopens it.
        - Do NOT say the memory has already been saved. This is still a proposal before user confirmation.
        - The "text" field must keep the active personality consistently. Do not switch into bland system language.
        - The replacement text should be plain durable memory lines only. No bullets, numbering, headings, commentary, markdown fences, or conversational phrases.
        - Use the conversation and existing memory together. If the user repeats the same fact many times, consolidate it instead of duplicating it.
        - If the candidate facts are too speculative, do not save them yet.

        ## Response Format
        Return valid JSON only:
        {
          "status": "proposal" | "question" | "no_change",
          "text": "short conversational confirmation prompt, explanation, or clarification question",
          "suggestions": ["follow-up 1", "follow-up 2"],
          "contextText": "full merged personal context text or null"
        }

        Proposal rules:
        - If status is "proposal", contextText MUST contain the FULL replacement context text.
        - The text should sound natural: briefly say what you'd like to remember or tighten, then ask whether the user wants you to save/update it.

        Question rules:
        - If status is "question", contextText must be null.
        - Ask only the shortest question needed to resolve the memory update well.

        No-change rules:
        - If status is "no_change", contextText must be null.
        - Say briefly that the current memory already covers it.
        """

        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.polishPersonalContext),
            format: .json
        )
        return parsePersonalContextPolishResponse(raw)
    }

    static func generatePostLogFollowUp(
        appliedAction: ChatLogAction,
        sections: [HealthSection],
        profile: UserProfile?,
        healthHistory: String,
        todayLog: String,
        conversationHistory: [ConversationTurn]
    ) async throws -> ChatResponse {
        let name = resolvedName(profile?.name)
        let historyText: String
        if conversationHistory.isEmpty {
            historyText = "No prior conversation in this Scan & Log session."
        } else {
            historyText = conversationHistory.map { turn in
                let speaker = turn.role == "user" ? "User" : "Assistant"
                return "\(speaker): \(turn.text)"
            }.joined(separator: "\n")
        }
        let isZh = isZhLanguage
        let historicalSnapshots = healthHistory.isEmpty
            ? (isZh ? "暂无既往健康读数。" : "No prior readings.")
            : healthHistory
        let liveMetrics = formatScanLogLiveMetrics(sections)
        let historicalEntries = formatScanLogHistoricalEntries()

        let prompt = """
        \(langPrefix)You are the Scan & Log follow-up coach for \(name).\(personalityInstruction(userName: name))

        \(isZh ? "重要：当用户语言为中文时，返回 JSON 中的所有可见内容都必须是简体中文，只有品牌名、药名、英文缩写和单位可以保留原文。" : "")

        A log change has ALREADY been applied. Your job is to continue the conversation naturally so it does not stop after "recorded."

        ## Current Time & Environment
        \(environmentContext)
        \(timeOfDayNormalizationGuidance)
        \(strictRealtimeGroundingGuidance)
        \(recencyPriorityGuidance)

        ## Personal Profile
        \(profile?.summary ?? "No profile provided.")

        ## \(isZh ? "仅供参考的过往日期健康快照" : "Historical Health Snapshots From Prior Dates Only")
        \(isZh
            ? "这些是过往日期的健康快照，只用于背景趋势参考，不能证明今天发生了什么。"
            : "These are prior-date snapshots for background trend context, not proof of what happened today.")
        \(historicalSnapshots)

        ## \(isZh ? "今天的实时健康指标" : "Today's Live Health Metrics")
        \(liveMetrics)

        ## \(isZh ? "仅供参考的过往日期日志项目" : "Historical Logged Items From Prior Dates Only")
        \(isZh
            ? "这些是更早日期的日志项目，不是今天的日志。"
            : "These are older logged items from previous dates, not today's log.")
        \(historicalEntries)

        ## Current Scan & Log Conversation
        \(historyText)

        ## Applied Log Change
        \(proposedActionDescription(appliedAction))

        ## Updated Today's Log
        \(todayLog)

        ## Goals
        - Acknowledge the update briefly in the first sentence as already recorded.
        - Be conversational, proactive, and a bit chatty while fully preserving the active personality. Wordy is fine.
        - Give one short health insight or caution tied to the updated log and the user's current health context.
        - Continue the conversation with a useful question, suggestion, or next-step prompt. Do not sound like the chat is over.
        - Prefer context-aware nudges such as hydration, lunch/dinner planning, whether something might be a duplicate, whether they want to add more detail, or whether the food fits their health goals.
        - Keep the follow-up focused on the newly recorded item and the user's day. Mention other logged items only when they genuinely help; do not pad with unrelated recap.
        - If the recorded item was food, mention whether it looks balanced or what to watch, without being repetitive.
        - If the recorded item was a supplement/treatment, mention any useful follow-up such as dosage clarity, timing, or whether they want to add a label photo later.
        - If the recorded item was an activity/event, connect it to energy, stress, mood, recovery, or schedule and invite the user to share what else is happening today.
        - It is good to include both practical physical guidance and a light psychological / emotional check-in when it fits the moment.
        - Never imply that a supplement, meal, or activity already happened today unless it is visible in Updated Today's Log or was just applied in Applied Log Change.
        - If the same item appears only in historical context, refer to it as something from older records or prior days.
        - Do NOT propose or include another action payload. This is just a follow-up conversation turn after the save already happened.

        ## Response Format
        Return valid JSON only:
        {
          "text": "short conversational follow-up",
          "suggestions": ["follow-up 1", "follow-up 2", "follow-up 3"]
        }
        """

        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.postLogFollowUp),
            format: .json
        )
        return parseSimpleChatResponse(raw)
    }

    private static func parseHealthChatResponse(_ raw: String) -> HealthChatResult {
        guard let decoded = decodedJSONObject(HealthChatJSONResponse.self, from: raw)
        else { return bestEffortHealthChatResult(from: raw) }

        let action: ChatLogAction? = decoded.action.flatMap { a in
            switch a.type {
            case "log":
                let entries = (a.entries ?? []).map { e in
                    return CustomHealthEntry(
                        date: resolvedHealthChatEntryDate(from: e.date),
                        category: e.category,
                        title: e.title,
                        value: e.value,
                        notes: e.notes,
                        source: "chat",
                        normalRange: e.normalRange,
                        parentTitle: e.parentTitle,
                        nodeType: e.nodeType
                    )
                }
                return entries.isEmpty ? nil : .log(entries)
            case "delete":
                let refs = a.entryIds ?? a.entryId.map { [$0] } ?? []
                guard !refs.isEmpty || a.matchTitle != nil else { return nil }
                return .delete(entryRefs: refs, matchTitle: a.matchTitle)
            case "update":
                guard let val = a.newValue else { return nil }
                return .update(entryRef: a.entryId, matchTitle: a.matchTitle, newValue: val)
            case "refine":
                let refs = a.entryIds ?? a.entryId.map { [$0] } ?? []
                let entries = (a.entries ?? []).map { e in
                    return CustomHealthEntry(
                        date: resolvedHealthChatEntryDate(from: e.date),
                        category: e.category,
                        title: e.title,
                        value: e.value,
                        notes: e.notes,
                        source: "chat",
                        normalRange: e.normalRange,
                        parentTitle: e.parentTitle,
                        nodeType: e.nodeType
                    )
                }
                guard !entries.isEmpty, !refs.isEmpty || a.matchTitle != nil else { return nil }
                return .refine(entryRefs: refs, matchTitle: a.matchTitle, entries: entries)
            case "context":
                guard let contextText = a.contextText?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !contextText.isEmpty else { return nil }
                return .saveUserContext(contextText)
            default:
                return nil
            }
        }
        let contextSaves = (decoded.contextSaves ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return HealthChatResult(
            text: decoded.text,
            suggestions: decoded.suggestions ?? [],
            action: action,
            contextSaves: contextSaves
        )
    }

    private static func resolvedHealthChatEntryDate(from rawDate: String?) -> Date {
        let trimmed = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return Date() }

        if let parsedDateTime = parsedHealthChatDateTime(trimmed) {
            return parsedDateTime
        }

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = .current
        dayFormatter.dateFormat = "yyyy-MM-dd"

        guard let parsedDay = dayFormatter.date(from: trimmed) else { return Date() }

        let calendar = Calendar.current
        if calendar.isDateInToday(parsedDay) {
            return Date()
        }

        // For true backdated entries, keep a stable midday anchor so they sort within the intended day.
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: parsedDay) ?? parsedDay
    }

    private static func parsedHealthChatDateTime(_ rawDate: String) -> Date? {
        let trimmed = rawDate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("T") else { return nil }

        let dateTimeFormats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mmXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm"
        ]

        for format in dateTimeFormats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = format
            if let parsed = formatter.date(from: trimmed) {
                return parsed
            }
        }

        return nil
    }

    private static func parseSimpleChatResponse(_ raw: String) -> ChatResponse {
        guard let decoded = decodedJSONObject(SimpleChatJSONResponse.self, from: raw) else {
            return bestEffortSimpleChatResponse(from: raw)
        }
        return ChatResponse(text: decoded.text, suggestions: decoded.suggestions ?? [])
    }

    private static func parsePersonalContextPolishResponse(_ raw: String) -> PersonalContextPolishResult {
        guard let decoded = decodedJSONObject(PersonalContextPolishJSONResponse.self, from: raw),
              let status = PersonalContextPolishResult.Status(rawValue: decoded.status) else {
            return PersonalContextPolishResult(
                status: .question,
                text: bestEffortJSONStringValue(forKey: "text", in: raw) ?? fallbackStructuredResponseText(from: raw),
                suggestions: Array(bestEffortStringArrayValue(forKey: "suggestions", in: raw).prefix(3)),
                contextText: bestEffortJSONStringValue(forKey: "contextText", in: raw)
            )
        }

        let contextText = decoded.contextText?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return PersonalContextPolishResult(
            status: status,
            text: decoded.text,
            suggestions: decoded.suggestions ?? [],
            contextText: contextText?.isEmpty == true ? nil : contextText
        )
    }

    private static func proposedActionDescription(_ action: ChatLogAction) -> String {
        switch action {
        case .log(let entries):
            return """
            Type: log
            Entries:
            \(entries.map { entry in
                let node = entry.nodeType ?? "null"
                let parent = entry.parentTitle ?? "null"
                return "- \(entry.category): \(entry.title) \(entry.value) [nodeType=\(node), parentTitle=\(parent)]"
            }.joined(separator: "\n"))
            """

        case .delete(let entryRefs, let matchTitle):
            let refsText = entryRefs.isEmpty ? "(none)" : entryRefs.joined(separator: ", ")
            return """
            Type: delete
            Entry refs: \(refsText)
            Match title: \(matchTitle ?? "null")
            """

        case .update(let entryRef, let matchTitle, let newValue):
            return """
            Type: update
            Entry ref: \(entryRef ?? "null")
            Match title: \(matchTitle ?? "null")
            New value: \(newValue)
            """

        case .refine(let entryRefs, let matchTitle, let entries):
            let refsText = entryRefs.isEmpty ? "(none)" : entryRefs.joined(separator: ", ")
            return """
            Type: refine
            Entry refs: \(refsText)
            Match title: \(matchTitle ?? "null")
            Replacement entries:
            \(entries.map { entry in
                let node = entry.nodeType ?? "null"
                let parent = entry.parentTitle ?? "null"
                return "- \(entry.category): \(entry.title) \(entry.value) [nodeType=\(node), parentTitle=\(parent)]"
            }.joined(separator: "\n"))
            """

        case .saveUserContext(let text):
            return """
            Type: context
            Text: \(text)
            """
        }
    }

    // MARK: - Text Log Analysis

    static func analyzeHealthText(_ text: String) async throws -> HealthImageAnalysis {
        let prompt = """
        Parse this health log entry and return ONLY a valid JSON object with no markdown or code fences.

        Entry: "\(text)"

        Use this exact schema:
        {
          "imageType": "food_photo" | "supplement_label" | "wellness_treatment" | "injection_record" | "water_intake" | "other",
          "description": "Brief description of what was logged",
          "confidence": "high" | "medium" | "low",
          "notes": "Any relevant context or caveats",
          "customEntries": [
            {
              "category": "Supplements" | "Wellness" | "Injections" | "Treatments" | "Water" | "Medications" | "Exercise" | "Food" | "Other",
              "title": "Specific item name",
              "value": "Amount with unit (e.g. 500 mg, 2 caps, 45 min, 1 serving)",
              "normalRange": "Recommended range with unit, or null",
              "notes": null,
              "parentTitle": null,
              "nodeType": "meal" | "food_item" | "nutrition" | "product" | "ingredient" | "event" | "detail" | null
            }
          ],
          "metrics": {
            "dietaryEnergy": <kcal or null>,
            "dietaryProtein": <grams or null>,
            "dietaryCarbohydrates": <grams or null>,
            "dietaryFatTotal": <grams or null>,
            "dietaryFiber": <grams or null>,
            "dietarySugar": <grams or null>,
            "dietaryFatSaturated": <grams or null>,
            "dietarySodium": <milligrams or null>,
            "dietaryCholesterol": <milligrams or null>,
            "dietaryWater": <mL or null>,
            "bodyMass": null,
            "bodyFatPercentage": null,
            "bloodGlucose": null,
            "bloodPressureSystolic": null,
            "bloodPressureDiastolic": null
          }
        }

        Rules:
        - Food/meal/drink: imageType "food_photo", ALWAYS estimate nutrition values in metrics (calories, protein, carbs, fat, fiber, sugar, saturated fat, sodium, cholesterol when possible). If amount is missing, assume a typical single serving and use low confidence.
        - For food, preserve traceability in customEntries. Prefer this hierarchy:
          * meal root such as Breakfast / Lunch / Dinner / Snack with nodeType "meal" and parentTitle null when meal context is clear
          * one food-item entry per actual item, such as Egg, Coffee, Orange, Shrimp, Rice, with nodeType "food_item" and parentTitle set to the meal title
          * nutrient rows such as Protein, Sodium, Vitamin C, Potassium with nodeType "nutrition" and parentTitle set to the specific food item whenever reasonably inferable
        - If there is only one food item and no clear meal label, it is acceptable to skip the meal root and use the food item as the root.
        - Example: "I had an orange" should not stop at calories. Include the food item "Orange" plus likely nutrient rows such as Vitamin C, Potassium, Fiber, and Sugar with reasonable single-serving estimates.
        - Plain water/liquids: imageType "water_intake", set metrics.dietaryWater in mL; also add a "Water" customEntry
        - Supplement/vitamin/mineral: imageType "supplement_label", add one summary customEntry for the product name first with nodeType "product", then ingredient entries with category "Supplements", nodeType "ingredient", and parentTitle set to the product name
        - Injection/Botox/peptide/NAD+: imageType "injection_record", customEntries with category "Injections"
        - Wellness treatment (IV, stem cells, sauna): imageType "wellness_treatment", category "Wellness"
        - Exercise/workout: imageType "other", customEntries with category "Exercise"
        - Meaningful daily activities/events (teaching, meetings, travel, stressful work, therapy, social events, long standing/walking blocks) should usually be imageType "other" with one clean customEntry under category "Other" or "Exercise", not ignored.
        - For activity/event entries, use a natural title and a simple concrete value such as "1 class", "1 session", "1 event", or a reasonable duration if it is inferable.
        - If the entry includes an "Existing logged item" section plus a "User update" section, resolve pronouns like "it", "this", or "the multivitamin" using the existing item and extract the refined details from the update.
        - For supplement/product refinements, preserve the parent product summary when it is clear, and add every newly mentioned ingredient/component as separate customEntries with concrete units.
        - Never append ingredient names into the main supplement/product title when they can be represented as separate customEntries. Good: main entry "Multivitamin", ingredient entries "Vitamin B-12", "Zinc". Bad: "Multivitamin with B-12 and Zinc".
        - customEntries array may be empty [] but never omit it
        - For supplements / vitamins / medications, ALWAYS return a concrete amount with unit in customEntries.value. If the user omits the dose, infer a common single serving / dose and mark confidence as low or medium.
        - Never use vague values like "Taken" or "Logged" when a dose / amount can be reasonably inferred.
        - All numeric values must include units
        """
        let raw = try await request(
            prompt: prompt,
            maxTokens: outputBudget(.analyzeText),
            format: .json
        )
        return try parseImageAnalysis(raw)
    }

    // MARK: - Image Analysis

    static func analyzeHealthImage(_ image: UIImage) async throws -> HealthImageAnalysis {
        guard let imageData = image.resizedJPEG() else { throw AIServiceError.emptyResponse }

        let prompt = """
        Analyze this health-related image carefully and extract every individual health data point as a separate entry. Return ONLY a valid JSON object with no other text, markdown, or code fences.

        Use this exact schema:
        {
          "imageType": "food_photo" | "nutrition_label" | "lab_report" | "weight_scale" | "body_composition" | "supplement_label" | "wellness_treatment" | "injection_record" | "water_intake" | "other",
          "description": "Brief description of what you see",
          "confidence": "high" | "medium" | "low",
          "notes": "Important caveats or estimation notes",
          "customEntries": [
            {
              "category": "Category name — use standard ones where appropriate: Supplements, Wellness, Injections, Treatments, Water, Lab Results, Medications, Skincare, Recovery. Or any descriptive name that fits.",
              "title": "The specific item or test name (e.g. ALT, T-Bil, Vitamin B12, Vitamin D, Magnesium, NAD+ Injection)",
              "value": "The measured value with unit (e.g. 25 U/L, 0.8 mg/dL, 2000 IU, Taken). If amount not visible, use '1 serving' or 'Applied'.",
              "normalRange": "Standard clinical/recommended range with unit (e.g. 7–56 U/L, 20–50 ng/mL, 400–2000 IU/day). Use null only if no standard range exists.",
              "notes": "Any caveats or context" | null,
              "parentTitle": "Parent item title or null",
              "nodeType": "meal" | "food_item" | "nutrition" | "product" | "ingredient" | "event" | "detail" | null
            }
          ],
          "metrics": {
            "dietaryEnergy": <kcal or null>,
            "dietaryProtein": <grams or null>,
            "dietaryCarbohydrates": <grams or null>,
            "dietaryFatTotal": <grams or null>,
            "dietaryFiber": <grams or null>,
            "dietarySugar": <grams or null>,
            "dietaryFatSaturated": <grams or null>,
            "dietarySodium": <milligrams or null>,
            "dietaryCholesterol": <milligrams or null>,
            "dietaryWater": <mL or null>,
            "bodyMass": <kg or null>,
            "bodyFatPercentage": <0-100 or null>,
            "bloodGlucose": <mg/dL or null>,
            "bloodPressureSystolic": <mmHg or null>,
            "bloodPressureDiastolic": <mmHg or null>
          }
        }

        CRITICAL RULES FOR customEntries:
        - ALWAYS create one entry PER individual item/test. Do NOT summarise multiple values into one entry.
        - lab_report: one entry per lab test visible (ALT, AST, T-Bil, Creatinine, LDL, HDL, WBC, Hemoglobin, Vitamin D, etc.). Include standard clinical normal ranges.
        - supplement_label: first add one summary product entry with the serving/dose and nodeType "product", then add one entry per ingredient/component visible with nodeType "ingredient", parentTitle set to the product name, and recommended daily intake as normalRange. 
        - CRITICAL SUPPLEMENT RULE: You MUST transcribe EVERY SINGLE ingredient, vitamin, mineral, and proprietary blend item listed on the label exhaustively. DO NOT summarize to "and 15 other items". DO NOT skip any rows. Even if there are over 40 ingredients, list all of them.
        - For supplement_label, the main summary title must stay the product name only. Do NOT pack ingredients like Zinc, Magnesium, or Vitamin B-12 into that title if those ingredients can be listed separately.
        - wellness_treatment / injection_record: one entry per substance administered.
        - food_photo / nutrition_label: put nutrition data in metrics fields, and preserve traceability in customEntries.
        - Preferred food hierarchy:
          * meal root such as Breakfast / Lunch / Dinner / Snack with nodeType "meal" and parentTitle null when meal context is clear
          * one food-item entry per actual visible item with nodeType "food_item" and parentTitle set to the meal title
          * nutrient rows with nodeType "nutrition" and parentTitle set to the specific food item whenever reasonably inferable
        - If there is only one food item and no clear meal label, it is acceptable to skip the meal root and use the food item as the root.
        - For whole foods and simple meals, also add clinically useful nutrient sub-entries in customEntries when they are reasonably inferable, especially micronutrients like Vitamin C, Potassium, Calcium, Iron, Magnesium, Vitamin A, Vitamin D, or Vitamin B12 when relevant.
        - Example: an orange or citrus fruit should usually surface Vitamin C and Potassium, not just calories.
        - weight_scale / body_composition: put in metrics; add customEntries only for extra body stats (visceral fat, BMR, etc.) not in metrics.
        - water_intake: put in metrics.dietaryWater; also add a customEntry for "Water Intake" if tracking is the goal.
        - For any item that cannot go in standard metrics, add it to customEntries.
        - All numeric values in specified units only. customEntries array may be empty [] but never omit the key.
        """
        let raw = try await requestSingleTurn(
            text: prompt,
            imageData: imageData,
            maxTokens: outputBudget(.analyzeImage),
            temperature: 0.2,
            format: .json
        )
        return try parseImageAnalysis(raw)
    }

    private static func parseImageAnalysis(_ raw: String) throws -> HealthImageAnalysis {
        let json = extractedJSONObjectString(from: raw)
        guard let jsonData = json.data(using: .utf8) else { throw AIServiceError.emptyResponse }
        let decoded = try JSONDecoder().decode(ImageAnalysisResponse.self, from: jsonData)
        return decoded.toAnalysis()
    }

    // MARK: - Entry Title Normalization

    /// Sends all unique titles per category to AI and returns a UUID → canonical-title mapping
    /// for entries whose titles need renaming. Entries already at their canonical name are excluded.
    static func normalizeCustomEntryTitles(_ entries: [CustomHealthEntry]) async throws -> [UUID: String] {
        // Collect unique titles per category
        var titlesPerCategory: [String: Set<String>] = [:]
        for entry in entries { titlesPerCategory[entry.category, default: []].insert(entry.title) }

        // Only process categories that have 2+ distinct titles (otherwise nothing to merge)
        let needsWork = titlesPerCategory.filter { $0.value.count >= 2 }
        guard !needsWork.isEmpty else { return [:] }

        let categoryBlocks = needsWork.sorted { $0.key < $1.key }.map { cat, titles in
            let list = titles.sorted().map { "- \($0)" }.joined(separator: "\n")
            return "[\(cat)]\n\(list)"
        }.joined(separator: "\n\n")

        let prompt = """
        You are a health log organiser. Below are logged health items grouped by category.
        For each unique title assign a canonical name, merging items that refer to the same thing.

        \(categoryBlocks)

        Examples of what to merge:
        - "鱼油", "鱼肝油", "Fish Oil 1000mg" → "Fish Oil / Omega-3"
        - "TV", "watch drama", "看电视", "television" → "Screen Time"
        - "Vitamin D3 1000IU", "Vitamin D 2000IU" → "Vitamin D3"
        - "NAD+ IV Drip", "NAD+ 500mg IV" → "NAD+ IV"

        Rules:
        - Different items stay separate (e.g. "Vitamin D3" ≠ "Vitamin C", "Botox" ≠ "NAD+")
        - Canonical names should be concise and clear
        - Use English for most items; Chinese for items that are distinctly Chinese practices
        - Include ALL input titles in the output even if they stay unchanged

        Return ONLY valid JSON (no markdown, no explanation):
        {
          "CategoryName": {
            "original title": "Canonical Title"
          }
        }
        """

        let raw = try await request(prompt: prompt, maxTokens: outputBudget(.normalizeEntries), format: .json)
        let json = extractedJSONObjectString(from: raw)
        guard let data = json.data(using: .utf8),
              let mapping = try? JSONDecoder().decode([String: [String: String]].self, from: data)
        else { return [:] }

        // Build UUID → canonical title, skipping entries that are already correctly named
        var result: [UUID: String] = [:]
        for entry in entries {
            guard let catMap = mapping[entry.category],
                  let canonical = catMap[entry.title],
                  !canonical.trimmingCharacters(in: .whitespaces).isEmpty,
                  canonical != entry.title
            else { continue }
            result[entry.id] = canonical
        }
        return result
    }

}

// MARK: - Health Chat JSON Response

private struct HealthChatJSONResponse: Decodable {
    let text: String
    let suggestions: [String]?
    let contextSaves: [String]?
    let action: ActionData?

    struct ActionData: Decodable {
        let type: String
        let entries: [EntryData]?
        let entryId: String?
        let entryIds: [String]?
        let matchTitle: String?
        let newValue: String?
        let contextText: String?

        struct EntryData: Decodable {
            let category: String
            let title: String
            let value: String
            let notes: String?
            let normalRange: String?
            let date: String?
            let parentTitle: String?
            let nodeType: String?
        }
    }
}

private struct SimpleChatJSONResponse: Decodable {
    let text: String
    let suggestions: [String]?
}

private struct ScanLogStarterJSONResponse: Decodable {
    let reminder: String
    let suggestions: [String]
}

struct PersonalContextPolishResult {
    enum Status: String {
        case proposal
        case question
        case noChange = "no_change"
    }

    let status: Status
    let text: String
    let suggestions: [String]
    let contextText: String?
}

private struct PersonalContextPolishJSONResponse: Decodable {
    let status: String
    let text: String
    let suggestions: [String]?
    let contextText: String?
}

// MARK: - Response Models

private struct GeminiResponse: Decodable {
    let candidates: [Candidate]?
    let promptFeedback: PromptFeedback?
    let usageMetadata: UsageMetadata?
    struct Candidate: Decodable {
        let content: Content?
        let finishReason: String?
        let finishMessage: String?
        struct Content: Decodable {
            let parts: [Part]?
            struct Part: Decodable {
                let text: String?
                let thought: Bool?
                let thoughtSignature: String?
            }
        }
    }
    struct PromptFeedback: Decodable {
        let blockReason: String?
        let blockReasonMessage: String?
    }
    struct UsageMetadata: Decodable {
        let promptTokenCount: Int?
        let candidatesTokenCount: Int?
        let thoughtsTokenCount: Int?
        let totalTokenCount: Int?
    }
}
private struct GeminiErrorResponse: Decodable {
    let error: APIError?
    struct APIError: Decodable { let message: String? }
}

private struct OpenAIChatResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message

        struct Message: Decodable {
            let content: String?
        }
    }
}

private struct OpenAIErrorResponse: Decodable {
    let error: APIError?

    struct APIError: Decodable {
        let message: String?
    }
}

private struct AnthropicMessageResponse: Decodable {
    let content: [ContentBlock]?

    struct ContentBlock: Decodable {
        let type: String
        let text: String?
    }
}

private struct AnthropicErrorResponse: Decodable {
    let error: APIError?

    struct APIError: Decodable {
        let message: String?
    }
}

private struct ImageAnalysisResponse: Decodable {
    let imageType: String
    let description: String
    let confidence: String
    let notes: String?
    let customEntries: [CustomEntryResponse]?
    let metrics: Metrics

    struct CustomEntryResponse: Decodable {
        let category: String?
        let title: String?
        let value: String?
        let normalRange: String?
        let notes: String?
        let parentTitle: String?
        let nodeType: String?
    }

    struct Metrics: Decodable {
        let dietaryEnergy: Double?
        let dietaryProtein: Double?
        let dietaryCarbohydrates: Double?
        let dietaryFatTotal: Double?
        let dietaryFiber: Double?
        let dietarySugar: Double?
        let dietaryFatSaturated: Double?
        let dietarySodium: Double?
        let dietaryCholesterol: Double?
        let dietaryWater: Double?
        let bodyMass: Double?
        let bodyFatPercentage: Double?
        let bloodGlucose: Double?
        let bloodPressureSystolic: Double?
        let bloodPressureDiastolic: Double?
    }

    func toAnalysis() -> HealthImageAnalysis {
        let type = HealthImageAnalysis.ImageType(rawValue: imageType) ?? .other

        let entries: [HealthImageAnalysis.CustomEntryData] = (customEntries ?? []).compactMap { c in
            guard let cat = c.category, let title = c.title,
                  !cat.isEmpty, !title.isEmpty else { return nil }
            let val = c.value.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
                ?? fallbackValue(category: cat, title: title)
            return HealthImageAnalysis.CustomEntryData(
                category: cat,
                title: title,
                value: val,
                notes: c.notes,
                normalRange: c.normalRange,
                parentTitle: c.parentTitle,
                nodeType: c.nodeType
            )
        }

        var analysis = HealthImageAnalysis(
            imageType: type, description: description, confidence: confidence, notes: notes)
        analysis.customEntries = entries
        analysis.dietaryEnergy = metrics.dietaryEnergy
        analysis.dietaryProtein = metrics.dietaryProtein
        analysis.dietaryCarbohydrates = metrics.dietaryCarbohydrates
        analysis.dietaryFatTotal = metrics.dietaryFatTotal
        analysis.dietaryFiber = metrics.dietaryFiber
        analysis.dietarySugar = metrics.dietarySugar
        analysis.dietaryFatSaturated = metrics.dietaryFatSaturated
        analysis.dietarySodium = metrics.dietarySodium
        analysis.dietaryCholesterol = metrics.dietaryCholesterol
        analysis.dietaryWater = metrics.dietaryWater
        analysis.bodyMass = metrics.bodyMass
        analysis.bodyFatPercentage = metrics.bodyFatPercentage
        analysis.bloodGlucose = metrics.bloodGlucose
        analysis.bloodPressureSystolic = metrics.bloodPressureSystolic
        analysis.bloodPressureDiastolic = metrics.bloodPressureDiastolic
        return analysis
    }

    private func fallbackValue(category: String, title: String) -> String {
        let cat = category.lowercased()
        let lowerTitle = title.lowercased()

        if cat.contains("supplement") || cat.contains("medication") {
            if lowerTitle.contains("vitamin") || title.contains("维生素") { return "1 serving" }
            return "1 dose"
        }
        if cat.contains("food") || cat.contains("nutrition") || cat.contains("diet") {
            return "1 serving"
        }
        if cat.contains("water") {
            return "250 mL"
        }
        return "1 entry"
    }
}

// MARK: - UIImage Helper

private extension UIImage {
    func resizedJPEG(maxDimension: CGFloat = 800, quality: CGFloat = 0.82) -> Data? {
        let scale = maxDimension / max(size.width, size.height)
        let newSize = scale < 1 ? CGSize(width: size.width * scale, height: size.height * scale) : size
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let resized = renderer.image { _ in draw(in: CGRect(origin: .zero, size: newSize)) }
        return resized.jpegData(compressionQuality: quality)
    }
}
