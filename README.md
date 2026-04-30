# OnlyYou

OnlyYou is a SwiftUI iPhone app for health tracking, AI-assisted analysis, and conversational logging. It combines HealthKit data, a structured daily log, photo and text capture, personalized AI chat, and multi-provider model support into one personal health companion.

This repository is source-available for noncommercial use. See [LICENSE](LICENSE).

## Key Features

- AI-powered **nutrition analysis** from text or food photos
- Automatic **sleep tracking** and detailed stage breakdowns
- **Personalized real-time reminders** and context-aware guidance
- **Daily rating and trend** views for tracking your long-term progress
- Always-on **emotional support** through natural wellness chat with selectable virtual humans and tailored conversation tones
- **Record and track everything**: from meals, moods, and daily routines to medical records, health reports, and nutritional supplements. The AI gathers context and knows you better the more you chat
- **All-in-one health dashboard** with collapsible sections combining HealthKit metrics and all your deeply personal logged data
- AI health report with iterative follow-up chat
- Nested daily logging for meals, foods, and supplements, featuring **AI-analyzed nutrition** and ingredients
- Quick Log shortcuts for repeated items
- Gemini, OpenAI, and Anthropic model support

## What OnlyYou Does

- Dashboard
  - Reads HealthKit data into a compact, section-based health dashboard.
  - Shows AI-generated daily tips informed by current metrics, time, and weather.
  - Tracks overall and section health scores with history views.
- AI Report
  - Generates a structured health report with section-level scoring and narrative analysis.
  - Supports follow-up report chat grounded in the current report and the latest user context.
- Scan & Log
  - Lets you describe meals, supplements, symptoms, activities, emotions, or events in natural language.
  - Supports photo input for food, supplements, labels, and other health-related images.
  - Proposes structured log changes with confirmation before saving.
  - Keeps day-specific logs separate from longer-term personal context.
- Personalization
  - Supports English and Simplified Chinese.
  - Supports different AI avatars, conversation tones, themes, and AI providers.
  - Persists user profile details and durable context for future chats.

## Screenshots

<table>
  <tr>
    <td align="center" width="33%">
      <img src="screenshots/main_dashboard.PNG" width="220"/><br/>
      <b>Dashboard</b><br/>
      <sub>HealthKit metrics grouped into sections such as activity, heart, body, sleep, nutrition, and mindfulness, with an AI tip header and overall score.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/AI_report.PNG" width="220"/><br/>
      <b>AI Report</b><br/>
      <sub>A structured AI health report with per-section scores, narrative analysis, and personalized recommendations.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/AI_report2.PNG" width="220"/><br/>
      <b>Report Chat</b><br/>
      <sub>Follow-up conversation on top of the current report, with suggested questions and provider-backed AI responses.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="screenshots/scan_log.PNG" width="220"/><br/>
      <b>Scan &amp; Log</b><br/>
      <sub>A natural chat interface for logging meals, supplements, activities, symptoms, and other health context with confirmation before saving.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/photoscan.PNG" width="220"/><br/>
      <b>Food Photo Analysis</b><br/>
      <sub>Food recognition with estimated nutrition and ingredient breakdown before the app proposes log updates.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/photoscan2.PNG" width="220"/><br/>
      <b>Supplement Photo Analysis</b><br/>
      <sub>Reads supplement names, dosage, and ingredient details from labels and can turn them into structured daily log entries.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="screenshots/today_log.PNG" width="220"/><br/>
      <b>Today's Log</b><br/>
      <sub>A structured daily log that keeps confirmed entries visible and traceable, including nested food and nutrient details.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/quick_log.PNG" width="220"/><br/>
      <b>Quick Log</b><br/>
      <sub>Frequently used shortcuts for rapid re-logging of common items and actions.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/setting.PNG" width="220"/><br/>
      <b>Theme and Personality</b><br/>
      <sub>Theme color, dark mode, language, avatar, and conversation tone settings for the AI companion.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="screenshots/setting2.PNG" width="220"/><br/>
      <b>AI Provider Setup</b><br/>
      <sub>Switch between Gemini, OpenAI, and Anthropic, and choose the model used by the app.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/personal_info.PNG" width="220"/><br/>
      <b>Personal Profile</b><br/>
      <sub>Stores name, age, background, and durable user context so AI conversations stay grounded in who the user is.</sub>
    </td>
    <td align="center" width="33%">
      <img src="screenshots/emotion_chat.PNG" width="220"/><br/>
      <b>Wellness Conversation</b><br/>
      <sub>The AI can respond conversationally to stress, fatigue, or mood in addition to structured health logging.</sub>
    </td>
  </tr>
</table>

## Architecture Overview

- `OnlyYou/OnlyYouApp.swift`
  - App entry point and tab wiring.
- `OnlyYou/ContentView.swift`
  - Main health dashboard.
- `OnlyYou/HealthDashboardViewModel.swift`
  - Dashboard orchestration and refresh flow.
- `OnlyYou/HealthKitService.swift`
  - HealthKit reads and metric mapping.
- `OnlyYou/ReportView.swift`
  - AI report UI and report chat.
- `OnlyYou/ReportViewModel.swift`
  - Report generation, caching, and follow-up chat state.
- `OnlyYou/PhotoAnalysisView.swift`
  - Scan & Log chat UI.
- `OnlyYou/PhotoAnalysisViewModel.swift`
  - Scan & Log conversation, confirmation, and mutation logic.
- `OnlyYou/GeminiService.swift`
  - Shared prompt building, provider transport, parsing, and structured AI output handling.
- `OnlyYou/CustomHealthStore.swift`
  - Storage for user-created and AI-created log entries.
- `OnlyYou/DailyChatStore.swift`
  - Daily log persistence and prompt-ready formatting.
- `OnlyYou/HealthMemoryStore.swift`
  - Historical health snapshots for longitudinal context.
- `OnlyYou/HealthScoreStore.swift`
  - Overall and section score history.
- `OnlyYou/UserProfile.swift`
  - User profile and persistent personal context.
- `OnlyYou/SettingsView.swift`
  - Theme, language, provider, model, profile, avatar, and tone settings.

## Requirements

- Xcode 15 or later
- iOS 17.0 deployment target
- iPhone or iOS Simulator
- HealthKit access for dashboard metrics
- At least one supported AI provider API key for AI features

## Setup

1. Open `OnlyYou.xcodeproj` in Xcode.
2. Set your signing team and bundle identifier.
3. Build and run on an iPhone or simulator.
4. Grant HealthKit permissions when prompted.
5. Open Settings and add an API key for Gemini, OpenAI, or Anthropic.
6. Choose the active provider, model, language, avatar, and tone.

## AI Providers

The app currently supports:

- Gemini
- OpenAI
- Anthropic

Prompt logic is shared at the app layer, while transport and response parsing are provider-specific.

## Data and Privacy

- HealthKit data is read only after user authorization.
- Daily logs, profile data, and app preferences are stored locally on device.
- AI provider API keys are stored locally in the iOS keychain.
- Depending on the feature, prompts may include:
  - current dashboard metrics
  - today's log
  - recent health history
  - persistent user context
  - current local time and weather

If you plan to ship this app or adapt it for real users, review the prompt payloads, retention behavior, and privacy posture for your own compliance requirements.

## Product Notes

- OnlyYou is not a medical device.
- It is not a substitute for professional medical advice, diagnosis, or treatment.
- AI-generated suggestions and analyses should be treated as informational only.

## License

This repository is available under a noncommercial source-available license. Commercial use is not permitted without separate written permission from the copyright holder.

See [LICENSE](LICENSE) for the full terms.
