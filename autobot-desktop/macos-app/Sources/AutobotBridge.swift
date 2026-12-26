import AppKit
import Foundation
import SwiftUI

struct QuickTaskItem: Codable, Identifiable, Hashable {
    var id: String
    var label: String
    var prompt: String
    var schedule: String?
    var enabled: Bool = true
    var schedule_kind: String = "manual" // "manual" | "interval" | "daily" | "weekdays" | "weekly"
    var interval_minutes: Int? = nil
    var time_of_day: String? = nil       // "HH:MM"
    var weekday: Int? = nil              // 0=Mon..6=Sun
    var last_scheduled_at: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, label, prompt, schedule, enabled, schedule_kind, interval_minutes, time_of_day, weekday, last_scheduled_at
    }

    init(
        id: String,
        label: String,
        prompt: String,
        schedule: String? = nil,
        enabled: Bool = true,
        schedule_kind: String = "manual",
        interval_minutes: Int? = nil,
        time_of_day: String? = nil,
        weekday: Int? = nil,
        last_scheduled_at: String? = nil
    ) {
        self.id = id
        self.label = label
        self.prompt = prompt
        self.schedule = schedule
        self.enabled = enabled
        self.schedule_kind = schedule_kind
        self.interval_minutes = interval_minutes
        self.time_of_day = time_of_day
        self.weekday = weekday
        self.last_scheduled_at = last_scheduled_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        prompt = try c.decode(String.self, forKey: .prompt)
        schedule = try c.decodeIfPresent(String.self, forKey: .schedule)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        schedule_kind = try c.decodeIfPresent(String.self, forKey: .schedule_kind) ?? "manual"
        interval_minutes = try c.decodeIfPresent(Int.self, forKey: .interval_minutes)
        time_of_day = try c.decodeIfPresent(String.self, forKey: .time_of_day)
        weekday = try c.decodeIfPresent(Int.self, forKey: .weekday)
        last_scheduled_at = try c.decodeIfPresent(String.self, forKey: .last_scheduled_at)
    }

    var isScheduledActive: Bool {
        enabled && schedule_kind != "manual"
    }

    var displaySchedule: String {
        if let s = schedule, !s.isEmpty { return s }
        return schedule_kind == "manual" ? "On demand" : "Scheduled"
    }
}

struct BotCapabilities: Codable, Hashable {
    var screen_vision: Bool
    var computer_control: Bool
    var files_clipboard: Bool
    var shell_automation: Bool
    var optimus_ops: Bool
}

struct ModelOption: Codable, Identifiable, Hashable {
    let id: String
    let label: String
    let note: String?
}

struct AutobotSummary: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var role: String
    var color: String
    var shape: String?
    var expression: String
    var model: String?
    var instructions: String?
    var safety_mode: String
    var capabilities: BotCapabilities
    var quick_tasks: [QuickTaskItem]
    var run_count: Int

    var resolvedShape: String { BotPalette.canonicalShape(for: shape ?? "duo") }
}

struct OptimusPermissions: Codable, Equatable {
    var optimus_ops: Bool = true
    var computer_use: Bool = true
    var files_clipboard: Bool = true
    var shell_automation: Bool = true
    var change_proposals: Bool = true
}

struct OptimusAuthSession: Codable, Equatable {
    var signed_in: Bool = false
    var token: String? = nil
    var user_name: String? = nil
    var user_email: String? = nil
    var user_initials: String? = nil
    var team_name: String? = nil
    var apps: [String] = []
    var permissions: OptimusPermissions = OptimusPermissions()
    var signed_in_at: String? = nil
}

struct AutobotsPayload: Codable {
    let bots: [AutobotSummary]
    let maxBots: Int
    let defaultModel: String?
    let availableModels: [ModelOption]?
    let provider: String?
    let hud: HudSettingsModel?
    let auth: OptimusAuthSession?
}

struct PersistedToolItem: Codable {
    let id: String?
    let name: String
    let status: String?
    let detail: String?
}

struct PersistedChatMessage: Codable {
    let id: String
    let botId: String
    let role: String
    let text: String
    let time: String
    let tools: [PersistedToolItem]?
}

struct PersistedMessagesResponse: Codable {
    let messages: [PersistedChatMessage]
}

struct ToolEventItem: Identifiable {
    let id: String
    let name: String
    var status: String // "running" | "ok" | "error"
    var detail: String
}

struct ApprovalItem: Identifiable {
    let id: String
    let action: String
    let risk: String
    let summary: String
    var state: String // "pending" | "approved" | "rejected"
}

struct ChatMessage: Identifiable {
    let id = UUID()
    let role: String // "user" | "bot"
    var text: String
    let time: String
    var streaming: Bool = false
    var tools: [ToolEventItem] = []
    var toolsExpanded: Bool = false
    var approvals: [ApprovalItem] = []
    var screenshotData: Data? = nil
    var screenshotCaption: String? = nil
}

struct ActivityEntry: Identifiable {
    let id = UUID()
    let time: String
    let action: String
    let status: String
    let detail: String
}

@MainActor
final class CreateBotDraftModel: ObservableObject {
    @Published var isPresented = false
    @Published var editingBotId: String? = nil
    @Published var name = ""
    @Published var role = "Pfizer Digital Assistant"
    @Published var shape = "duo"
    @Published var color = "blue"
    @Published var saving = false
    @Published var errorMessage: String? = nil

    func openNew() {
        editingBotId = nil
        name = ""
        role = "Pfizer Digital Assistant"
        shape = "duo"
        color = "blue"
        errorMessage = nil
        isPresented = true
    }

    func openEdit(_ bot: AutobotSummary) {
        editingBotId = bot.id
        name = bot.name
        role = bot.role
        shape = BotPalette.canonicalShape(for: bot.resolvedShape)
        color = bot.color
        errorMessage = nil
        isPresented = true
    }
}

@MainActor
final class RoutineDraftModel: ObservableObject {
    @Published var isPresented = false
    @Published var editingId: String? = nil
    @Published var label = ""
    @Published var prompt = ""
    @Published var enabled = true
    @Published var scheduleKind = "manual" // "manual" | "interval" | "daily" | "weekdays" | "weekly"
    @Published var intervalMinutes = 30
    @Published var scheduledTime: Date = RoutineDraftModel.defaultDate(hour: 9, minute: 0)
    @Published var weekday = 0 // 0=Mon..6=Sun

    static let weekdayLabels = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    static let intervalChoices: [(mins: Int, title: String)] = [
        (15, "Every 15 minutes"),
        (30, "Every 30 minutes"),
        (60, "Every 1 hour"),
        (120, "Every 2 hours"),
        (240, "Every 4 hours"),
        (360, "Every 6 hours"),
    ]

    static func defaultDate(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps) ?? Date()
    }

    static func parseTime(_ hhmm: String?) -> Date {
        guard let raw = hhmm, !raw.isEmpty else { return defaultDate(hour: 9, minute: 0) }
        let parts = raw.split(separator: ":")
        if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) {
            return defaultDate(hour: h, minute: m)
        }
        return defaultDate(hour: 9, minute: 0)
    }

    var formattedTimeOfDay: String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: scheduledTime)
        return String(format: "%02d:%02d", comps.hour ?? 9, comps.minute ?? 0)
    }

    var scheduleSummary: String {
        if scheduleKind == "manual" { return "On demand (run manually)" }
        if !enabled { return "Paused" }
        switch scheduleKind {
        case "interval":
            if intervalMinutes >= 60 && intervalMinutes % 60 == 0 {
                let hrs = intervalMinutes / 60
                return hrs == 1 ? "Every 1 hour" : "Every \(hrs) hours"
            }
            return "Every \(intervalMinutes) minutes"
        case "daily":
            return "Daily · \(formattedTimeOfDay)"
        case "weekdays":
            return "Weekdays (Mon–Fri) · \(formattedTimeOfDay)"
        case "weekly":
            let day = (0..<Self.weekdayLabels.count).contains(weekday) ? Self.weekdayLabels[weekday] : "Monday"
            return "Every \(day) · \(formattedTimeOfDay)"
        default:
            return "On demand"
        }
    }

    func openNew() {
        editingId = nil
        label = ""
        prompt = ""
        enabled = true
        scheduleKind = "manual"
        intervalMinutes = 30
        scheduledTime = Self.defaultDate(hour: 9, minute: 0)
        weekday = 0
        isPresented = true
    }

    func openEdit(_ task: QuickTaskItem) {
        editingId = task.id
        label = task.label
        prompt = task.prompt
        enabled = task.enabled
        scheduleKind = task.schedule_kind
        intervalMinutes = task.interval_minutes ?? 30
        scheduledTime = Self.parseTime(task.time_of_day)
        weekday = task.weekday ?? 0
        isPresented = true
    }

    func buildTask(preserving existing: QuickTaskItem?) -> QuickTaskItem {
        let tid = editingId ?? "rt-\(UUID().uuidString.prefix(6))"
        let kind = scheduleKind
        let tod: String? = (kind == "daily" || kind == "weekdays" || kind == "weekly") ? formattedTimeOfDay : nil
        let iv: Int? = (kind == "interval") ? intervalMinutes : nil
        let wd: Int? = (kind == "weekly") ? weekday : nil
        return QuickTaskItem(
            id: tid,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            schedule: nil,
            enabled: enabled,
            schedule_kind: kind,
            interval_minutes: iv,
            time_of_day: tod,
            weekday: wd,
            last_scheduled_at: existing?.last_scheduled_at
        )
    }
}

@MainActor
final class AutobotBridge: ObservableObject {
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "optimus.serverURL") }
    }
    @Published var consoleURL: String {
        didSet { UserDefaults.standard.set(consoleURL, forKey: "optimus.consoleURL") }
    }
    @Published var connected = false
    @Published var statusText = "Connecting…"
    @Published var bots: [AutobotSummary] = []
    @Published var maxBots = 5
    @Published var defaultModel = "gpt-5.4"
    @Published var availableModels: [ModelOption] = [
        ModelOption(id: "gpt-5.4", label: "GPT-5.4 (Computer Use)", note: "Native pixel-exact computer use"),
        ModelOption(id: "gpt-5.5", label: "GPT-5.5 (Computer Use)", note: "Flagship reasoning + computer use"),
        ModelOption(id: "gpt-5.4-mini", label: "GPT-5.4 mini (Fast CUA)", note: "Fast native computer use"),
        ModelOption(id: "gpt-4.1", label: "GPT-4.1", note: "General tools & chat"),
        ModelOption(id: "gpt-4o", label: "GPT-4o", note: "Multimodal chat"),
        ModelOption(id: "o4-mini", label: "o4-mini", note: "Fast reasoning"),
    ]
    @Published var selectedBotId: String? = nil
    @Published var authSession = OptimusAuthSession()
    @Published var waitingForWebAuth = false
    @Published var skippedSignIn = false
    @Published var hudSettings = HudSettingsModel()

    // Calm 3-pane UI state (no @State macros needed)
    @Published var showInspector = true
    @Published var inspectorTab = "activity" // "activity" | "config"
    @Published var inspectorWidth: CGFloat = 356 {
        didSet { UserDefaults.standard.set(Double(inspectorWidth), forKey: "optimus.inspectorWidth") }
    }
    var inspectorDragStartWidth: CGFloat? = nil
    @Published var inspectorDividerHovering = false
    @Published var showAccountMenu = false
    @Published var showAddRoutine = false
    @Published var newRoutineLabel = ""
    @Published var newRoutinePrompt = ""
    @Published var composerText = ""
    @Published var editInstructions = ""
    @Published var editRole = ""
    @Published var editSafety = "auto_readonly"
    @Published var editModel = ""

    @Published var messagesByBot: [String: [ChatMessage]] = [:]
    @Published var loadedHistoryBots: Set<String> = []
    @Published var copiedMessageId: UUID? = nil
    @Published var activity: [ActivityEntry] = []
    @Published var activeRunId: String? = nil
    @Published var runningBotId: String? = nil
    @Published var accessibilityOK = false
    @Published var screenRecordingOK = false

    let createDraft = CreateBotDraftModel()
    let routineDraft = RoutineDraftModel()
    let takeoverHUD = TakeoverHUDController()
    let annotator = ScreenAnnotatorController()

    private var wsTask: URLSessionWebSocketTask?
    private var loopTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var authPollTask: Task<Void, Never>?
    private var shouldRun = true
    private var isInlineRunActive = false

    var selectedBot: AutobotSummary? {
        bots.first { $0.id == selectedBotId } ?? bots.first
    }

    var currentMessages: [ChatMessage] {
        guard let bot = selectedBot else { return [] }
        return messagesByBot[bot.id] ?? [
            ChatMessage(
                role: "bot",
                text: "Hey! What are we working on together?",
                time: "Today"
            )
        ]
    }

    init() {
        self.serverURL = UserDefaults.standard.string(forKey: "optimus.serverURL") ?? "http://127.0.0.1:8787"
        self.consoleURL = UserDefaults.standard.string(forKey: "optimus.consoleURL") ?? "http://localhost:5173"
        let savedWidth = UserDefaults.standard.double(forKey: "optimus.inspectorWidth")
        if savedWidth >= 300 && savedWidth <= 560 {
            self.inspectorWidth = CGFloat(savedWidth)
        }
        takeoverHUD.setTakeOverHandler { [weak self] in
            Task { @MainActor in
                self?.stopActiveRun()
            }
        }
        takeoverHUD.onTakeoverVisibilityChanged = { [weak self] active in
            self?.annotator.setTemporarilyHiddenForTakeover(active)
        }
        DesktopActions.onPointerTarget = { [weak self] label, x, y in
            Task { @MainActor in
                self?.takeoverHUD.updateAction(label: label, action: "click", x: Double(x), y: Double(y))
            }
        }
        DesktopActions.onAnnotateScreen = { [weak self] items, replace, ttl in
            MainActor.assumeIsolated {
                self?.annotator.applyBotAnnotations(items, replace: replace, ttlSeconds: ttl) ?? 0
            }
        }
        DesktopActions.onClearAnnotations = { [weak self] in
            MainActor.assumeIsolated {
                self?.annotator.clearBotAnnotations()
            }
        }
        annotator.onSubmitInlineQuestion = { [weak self] question, capture, history in
            self?.sendInlineAnnotationPrompt(question: question, capture: capture, history: history)
        }
        annotator.onApproveInline = { [weak self] aid, ok in
            self?.decideApproval(id: aid, approved: ok)
        }
        annotator.onStopInlineRun = { [weak self] in
            self?.stopActiveRun()
        }
        annotator.setFloatingDockVisible(false)
        refreshPermissions()
        start()
    }

    func selectBot(_ bot: AutobotSummary) {
        selectedBotId = bot.id
        editRole = bot.role
        editInstructions = bot.instructions ?? ""
        editSafety = bot.safety_mode
        editModel = bot.model ?? defaultModel
        showAddRoutine = false
        annotator.syncBot(name: bot.name, color: bot.color, shape: bot.resolvedShape)
        if !loadedHistoryBots.contains(bot.id) {
            Task { await loadChatHistory(for: bot.id) }
        }
    }

    func startMarkScreen(hideMainWindow: Bool) {
        if let bot = selectedBot {
            annotator.syncBot(name: bot.name, color: bot.color, shape: bot.resolvedShape)
        }
        annotator.enterMarkMode(hideMainWindows: hideMainWindow, appendToExisting: false)
    }

    func clearScreenAnnotations() {
        annotator.clearAllAnnotations()
    }

    func loadChatHistory(for botId: String, force: Bool = false) async {
        if !force && loadedHistoryBots.contains(botId) { return }
        guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(botId)/messages") else { return }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            let decoded = try JSONDecoder().decode(PersistedMessagesResponse.self, from: data)
            loadedHistoryBots.insert(botId)
            guard !decoded.messages.isEmpty else { return }
            let mapped: [ChatMessage] = decoded.messages.map { m in
                let mappedTools = (m.tools ?? []).enumerated().map { idx, t in
                    ToolEventItem(
                        id: t.id ?? "h-\(idx)",
                        name: t.name,
                        status: t.status ?? "ok",
                        detail: t.detail ?? "Done"
                    )
                }
                return ChatMessage(
                    role: m.role,
                    text: m.text,
                    time: m.time,
                    streaming: false,
                    tools: mappedTools
                )
            }
            // Don't overwrite if a live run is actively streaming on this bot
            if runningBotId != botId {
                messagesByBot[botId] = mapped
            }
        } catch {
            // Leave existing messages on transient error
        }
    }

    func clearChatForSelectedBot() {
        guard let bot = selectedBot, runningBotId == nil else { return }
        messagesByBot[bot.id] = [
            ChatMessage(role: "bot", text: "Hey! What are we working on together?", time: "Today")
        ]
        Task {
            for suffix in ["messages", "memory"] {
                if let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)/\(suffix)") {
                    var req = URLRequest(url: url)
                    req.httpMethod = "DELETE"
                    _ = try? await URLSession.shared.data(for: req)
                }
            }
        }
    }

    func copyMessageText(_ text: String, id: UUID) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        copiedMessageId = id
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if copiedMessageId == id {
                copiedMessageId = nil
            }
        }
    }

    func loadIntoComposer(_ text: String) {
        composerText = text
    }

    func activeModelId(for bot: AutobotSummary) -> String {
        if let m = bot.model, !m.isEmpty { return m }
        return defaultModel
    }

    func activeModelLabel(for bot: AutobotSummary) -> String {
        let mid = activeModelId(for: bot)
        return availableModels.first(where: { $0.id == mid })?.label ?? mid
    }

    func setBotModel(_ modelId: String) {
        guard let bot = selectedBot else { return }
        editModel = modelId
        // Optimistic local update for instant UI responsiveness
        if let idx = bots.firstIndex(where: { $0.id == bot.id }) {
            bots[idx].model = modelId
        }
        Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": modelId])
            _ = try? await URLSession.shared.data(for: req)
            await fetchFleet()
        }
    }

    func setBotSafetyMode(_ mode: String) {
        guard let bot = selectedBot else { return }
        editSafety = mode
        if let idx = bots.firstIndex(where: { $0.id == bot.id }) {
            bots[idx].safety_mode = mode
        }
        Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["safety_mode": mode])
            _ = try? await URLSession.shared.data(for: req)
            await fetchFleet()
        }
    }

    func refreshPermissions() {
        accessibilityOK = DesktopActions.accessibilityGranted()
        screenRecordingOK = DesktopActions.screenRecordingGranted()
    }

    func start() {
        shouldRun = true
        loopTask?.cancel()
        pollTask?.cancel()
        loopTask = Task { await connectionLoop() }
        pollTask = Task { await fleetPollLoop() }
    }

    func stop() {
        shouldRun = false
        loopTask?.cancel()
        pollTask?.cancel()
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        connected = false
        statusText = "Asleep"
    }

    func reconnect() {
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        connected = false
        start()
    }

    func openConsole() {
        if let url = URL(string: consoleURL) {
            NSWorkspace.shared.open(url)
        }
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "optimus-autobots" else { return }
        NSApp.activate(ignoringOtherApps: true)
        if url.host == "auth" {
            Task { await fetchFleet() }
            waitingForWebAuth = false
        }
    }

    // MARK: - Sign in via Optimus Web

    func signInWithOptimus() {
        waitingForWebAuth = true
        authPollTask?.cancel()
        authPollTask = Task {
            let base = cleanBaseURL()
            let origin = consoleURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "http://localhost:5173"
            guard let url = URL(string: "\(base)/api/autobots/auth/start?consoleOrigin=\(origin)") else {
                waitingForWebAuth = false
                return
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            do {
                let (data, _) = try await URLSession.shared.data(for: req)
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let state = obj["state"] as? String,
                      let webUrlStr = obj["webUrl"] as? String,
                      let webURL = URL(string: webUrlStr) else {
                    waitingForWebAuth = false
                    return
                }
                NSWorkspace.shared.open(webURL)

                for _ in 0..<120 {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let pollURL = URL(string: "\(base)/api/autobots/auth/poll/\(state)") else { continue }
                    if let (pd, _) = try? await URLSession.shared.data(from: pollURL),
                       let pObj = try? JSONSerialization.jsonObject(with: pd) as? [String: Any],
                       (pObj["status"] as? String) == "authorized" {
                        await fetchFleet()
                        waitingForWebAuth = false
                        NSApp.activate(ignoringOtherApps: true)
                        return
                    }
                }
            } catch {
                waitingForWebAuth = false
            }
            waitingForWebAuth = false
        }
    }

    func signOutOptimus() {
        Task {
            let base = cleanBaseURL()
            guard let url = URL(string: "\(base)/api/autobots/auth/logout") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            _ = try? await URLSession.shared.data(for: req)
            authSession = OptimusAuthSession()
            skippedSignIn = false
            showAccountMenu = false
        }
    }

    // MARK: - Fleet & HUD Sync

    private func cleanBaseURL() -> String {
        serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func wsEndpoint() -> URL? {
        let base = cleanBaseURL()
        let wsBase: String
        if base.hasPrefix("https://") {
            wsBase = "wss://" + base.dropFirst("https://".count)
        } else if base.hasPrefix("http://") {
            wsBase = "ws://" + base.dropFirst("http://".count)
        } else {
            wsBase = "ws://" + base
        }
        return URL(string: wsBase + "/api/autobots/agent/ws")
    }

    func fetchFleet() async {
        guard let url = URL(string: cleanBaseURL() + "/api/autobots") else { return }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            let payload = try JSONDecoder().decode(AutobotsPayload.self, from: data)
            self.bots = payload.bots
            self.maxBots = payload.maxBots
            if let dm = payload.defaultModel, !dm.isEmpty {
                self.defaultModel = dm
            }
            if let am = payload.availableModels, !am.isEmpty {
                self.availableModels = am
            }
            if let h = payload.hud {
                self.hudSettings = h
                self.takeoverHUD.updateSettings(h)
                self.annotator.setFloatingDockVisible(h.show_annotation_dock)
            }
            if let a = payload.auth {
                self.authSession = a
            }
            if selectedBotId == nil || !payload.bots.contains(where: { $0.id == selectedBotId }),
               let first = payload.bots.first {
                selectBot(first)
            } else if let cur = selectedBot {
                annotator.syncBot(name: cur.name, color: cur.color, shape: cur.resolvedShape)
                if editRole.isEmpty { editRole = cur.role }
                if editInstructions.isEmpty { editInstructions = cur.instructions ?? "" }
                if !loadedHistoryBots.contains(cur.id) {
                    await loadChatHistory(for: cur.id)
                }
            }
        } catch {
            // Keep cached fleet on transient network hiccup
        }
    }

    func saveHudSettings() {
        takeoverHUD.updateSettings(hudSettings)
        annotator.setFloatingDockVisible(hudSettings.show_annotation_dock)
        Task {
            guard let url = URL(string: cleanBaseURL() + "/api/autobots/hud") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONEncoder().encode(hudSettings)
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    func saveDraftBot() {
        let trimmed = createDraft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            createDraft.errorMessage = "Please name your Autobot."
            return
        }
        createDraft.saving = true
        createDraft.errorMessage = nil
        Task {
            let base = cleanBaseURL()
            let isEdit = createDraft.editingBotId != nil
            let endpoint = isEdit ? "\(base)/api/autobots/\(createDraft.editingBotId!)" : "\(base)/api/autobots"
            guard let url = URL(string: endpoint) else { return }
            var req = URLRequest(url: url)
            req.httpMethod = isEdit ? "PUT" : "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "name": trimmed,
                "role": createDraft.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Pfizer Digital Assistant"
                    : createDraft.role.trimmingCharacters(in: .whitespacesAndNewlines),
                "shape": createDraft.shape,
                "color": createDraft.color,
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 500
                guard (200...299).contains(code) else {
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let err = obj["error"] as? String {
                        createDraft.errorMessage = err
                    } else {
                        createDraft.errorMessage = "Could not save Autobot (HTTP \(code))."
                    }
                    createDraft.saving = false
                    return
                }
                let saved = try? JSONDecoder().decode(AutobotSummary.self, from: data)
                await fetchFleet()
                if let saved { selectBot(saved) }
                createDraft.saving = false
                createDraft.isPresented = false
            } catch {
                createDraft.errorMessage = error.localizedDescription
                createDraft.saving = false
            }
        }
    }

    func saveBotConfig() {
        guard let bot = selectedBot else { return }
        Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "role": editRole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? bot.role : editRole,
                "instructions": editInstructions,
                "safety_mode": editSafety,
                "model": editModel.isEmpty ? defaultModel : editModel,
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            _ = try? await URLSession.shared.data(for: req)
            await fetchFleet()
        }
    }

    func saveRoutineDraft() {
        guard let bot = selectedBot else { return }
        let label = routineDraft.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = routineDraft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !prompt.isEmpty else { return }

        var tasks = bot.quick_tasks
        if let editId = routineDraft.editingId, let idx = tasks.firstIndex(where: { $0.id == editId }) {
            tasks[idx] = routineDraft.buildTask(preserving: tasks[idx])
        } else {
            tasks.append(routineDraft.buildTask(preserving: nil))
        }
        routineDraft.isPresented = false
        updateBotQuickTasks(botId: bot.id, tasks: tasks)
    }

    func toggleRoutineEnabled(id: String) {
        guard let bot = selectedBot else { return }
        var tasks = bot.quick_tasks
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].enabled.toggle()
        updateBotQuickTasks(botId: bot.id, tasks: tasks)
    }

    func deleteRoutine(id: String) {
        guard let bot = selectedBot else { return }
        let tasks = bot.quick_tasks.filter { $0.id != id }
        if routineDraft.editingId == id {
            routineDraft.isPresented = false
        }
        updateBotQuickTasks(botId: bot.id, tasks: tasks)
    }

    private func updateBotQuickTasks(botId: String, tasks: [QuickTaskItem]) {
        Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(botId)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let payload: [[String: Any]] = tasks.map { t in
                var dict: [String: Any] = [
                    "id": t.id,
                    "label": t.label,
                    "prompt": t.prompt,
                    "enabled": t.enabled,
                    "schedule_kind": t.schedule_kind,
                ]
                if let s = t.schedule { dict["schedule"] = s }
                if let iv = t.interval_minutes { dict["interval_minutes"] = iv }
                if let tod = t.time_of_day { dict["time_of_day"] = tod }
                if let wd = t.weekday { dict["weekday"] = wd }
                if let last = t.last_scheduled_at { dict["last_scheduled_at"] = last }
                return dict
            }
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["quick_tasks": payload])
            _ = try? await URLSession.shared.data(for: req)
            await fetchFleet()
        }
    }

    func deleteSelectedBot() {
        guard let bot = selectedBot else { return }
        Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "DELETE"
            _ = try? await URLSession.shared.data(for: req)
            messagesByBot.removeValue(forKey: bot.id)
            selectedBotId = nil
            await fetchFleet()
        }
    }

    // MARK: - Chat & Streaming Runs

    func sendPrompt(_ text: String) {
        guard let bot = selectedBot else { return }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, runningBotId == nil else { return }
        composerText = ""

        var list = messagesByBot[bot.id] ?? [
            ChatMessage(role: "bot", text: "Hey! What are we working on together?", time: "Today")
        ]
        list.append(ChatMessage(role: "user", text: cleaned, time: shortTime()))
        let botMsg = ChatMessage(role: "bot", text: "", time: shortTime(), streaming: true)
        let botMsgId = botMsg.id
        list.append(botMsg)
        messagesByBot[bot.id] = list
        runningBotId = bot.id
        isInlineRunActive = true

        runTask?.cancel()
        runTask = Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)/run") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["prompt": cleaned])

            do {
                let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                        $0.text = "Could not reach Optimus Harness."
                        $0.streaming = false
                    }
                    runningBotId = nil
                    return
                }
                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    guard line.hasPrefix("data:") else { continue }
                    let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard let d = raw.data(using: .utf8),
                          let ev = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                          let t = ev["type"] as? String else { continue }

                    switch t {
                    case "run_start":
                        activeRunId = ev["runId"] as? String
                    case "delta":
                        if let chunk = ev["text"] as? String {
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.text += chunk }
                        }
                    case "message":
                        if let content = ev["content"] as? String, !content.isEmpty {
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.text = content }
                        }
                    case "tool_start":
                        let tid = (ev["toolCallId"] as? String) ?? UUID().uuidString
                        let tname = (ev["toolName"] as? String) ?? "tool"
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            $0.tools.append(ToolEventItem(id: tid, name: tname, status: "running", detail: "Running…"))
                        }
                    case "tool_end":
                        let tid = (ev["toolCallId"] as? String) ?? ""
                        let ok = (ev["success"] as? Bool) ?? true
                        let detail = (ev["error"] as? String) ?? (ok ? "Done" : "Failed")
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            if let idx = $0.tools.firstIndex(where: { $0.id == tid }) {
                                $0.tools[idx].status = ok ? "ok" : "error"
                                $0.tools[idx].detail = detail
                            }
                        }
                    case "approval_required":
                        let aid = (ev["approvalId"] as? String) ?? UUID().uuidString
                        let action = (ev["action"] as? String) ?? "action"
                        let risk = (ev["risk"] as? String) ?? "medium"
                        let summary = (ev["summary"] as? String) ?? "Approve desktop action"
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            $0.approvals.append(ApprovalItem(id: aid, action: action, risk: risk, summary: summary, state: "pending"))
                        }
                        // Bring window back if hidden so user can tap Approve cleanly
                        if takeoverHUD.model.active {
                            takeoverHUD.endTakeover(restoreWindow: true)
                        }
                    case "approval_resolved":
                        let aid = (ev["approvalId"] as? String) ?? ""
                        let ok = (ev["approved"] as? Bool) ?? false
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            if let idx = $0.approvals.firstIndex(where: { $0.id == aid }) {
                                $0.approvals[idx].state = ok ? "approved" : "rejected"
                            }
                        }
                    case "screenshot":
                        if let b64 = ev["imageBase64"] as? String, let imgData = Data(base64Encoded: b64) {
                            let appName = ev["activeApp"] as? String
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                                $0.screenshotData = imgData
                                $0.screenshotCaption = appName.map { "Captured · \($0)" } ?? "Desktop capture"
                            }
                        }
                    case "error":
                        if let msg = ev["message"] as? String {
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                                $0.text = $0.text.isEmpty ? "Error: \(msg)" : "\($0.text)\n\nError: \(msg)"
                            }
                        }
                    case "done":
                        if let ans = ev["answer"] as? String, !ans.isEmpty {
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.text = ans }
                        }
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.streaming = false }
                    default:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled {
                    mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                        $0.text = $0.text.isEmpty ? "Stopped: \(error.localizedDescription)" : $0.text
                        $0.streaming = false
                    }
                }
            }
            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.streaming = false }
            runningBotId = nil
            activeRunId = nil
            if takeoverHUD.model.active {
                takeoverHUD.endTakeover(restoreWindow: true)
            }
            await fetchFleet()
        }
    }

    func sendInlineAnnotationPrompt(question: String, capture: AnnotatedCapturePayload, history: [[String: String]]) {
        guard let bot = selectedBot else {
            annotator.finishInlineRun(errorMessage: "No Autobot selected.")
            return
        }
        guard runningBotId == nil else {
            annotator.finishInlineRun(errorMessage: "Another Autobot run is already in progress.")
            return
        }

        // Mirror inline turn into the bot's main chat view (including marked screenshot thumbnail!)
        var list = messagesByBot[bot.id] ?? [
            ChatMessage(role: "bot", text: "Hey! What are we working on together?", time: "Today")
        ]
        list.append(ChatMessage(role: "user", text: "[Screen Mark] \(question)", time: shortTime()))
        var botMsg = ChatMessage(role: "bot", text: "", time: shortTime(), streaming: true)
        botMsg.screenshotData = capture.fullImageData
        botMsg.screenshotCaption = "Marked · \(capture.activeApp)"
        let botMsgId = botMsg.id
        list.append(botMsg)
        messagesByBot[bot.id] = list
        runningBotId = bot.id
        isInlineRunActive = true

        let annotationDict: [String: Any] = [
            "fullImageBase64": capture.fullImageBase64,
            "cropImageBase64": capture.cropImageBase64,
            "mime": capture.mime,
            "markKind": capture.markKind,
            "markRect": [
                "x": Int(capture.markRect.minX),
                "y": Int(capture.markRect.minY),
                "width": Int(capture.markRect.width),
                "height": Int(capture.markRect.height),
            ],
            "activeApp": capture.activeApp,
            "screen": capture.screen,
            "threadHistory": history,
        ]

        runTask?.cancel()
        runTask = Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/\(bot.id)/run") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "prompt": question,
                "annotation": annotationDict,
            ])

            var finalError: String? = nil
            do {
                let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    finalError = "Could not reach Optimus Harness."
                    mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                        $0.text = finalError ?? ""
                        $0.streaming = false
                    }
                    annotator.finishInlineRun(errorMessage: finalError)
                    runningBotId = nil
                    return
                }
                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    guard line.hasPrefix("data:") else { continue }
                    let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard let d = raw.data(using: .utf8),
                          let ev = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                          let t = ev["type"] as? String else { continue }

                    switch t {
                    case "run_start":
                        activeRunId = ev["runId"] as? String
                    case "delta":
                        if let chunk = ev["text"] as? String {
                            annotator.appendInlineDelta(chunk)
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.text += chunk }
                        }
                    case "message":
                        if let content = ev["content"] as? String, !content.isEmpty {
                            annotator.setInlineFinalText(content)
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.text = content }
                        }
                    case "tool_start":
                        let tid = (ev["toolCallId"] as? String) ?? UUID().uuidString
                        let tname = (ev["toolName"] as? String) ?? "tool"
                        annotator.addInlineToolEvent(id: tid, name: tname)
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            $0.tools.append(ToolEventItem(id: tid, name: tname, status: "running", detail: "Running…"))
                        }
                    case "tool_end":
                        let tid = (ev["toolCallId"] as? String) ?? ""
                        let ok = (ev["success"] as? Bool) ?? true
                        let detail = (ev["error"] as? String) ?? (ok ? "Done" : "Failed")
                        annotator.finishInlineToolEvent(id: tid, ok: ok, detail: detail)
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            if let idx = $0.tools.firstIndex(where: { $0.id == tid }) {
                                $0.tools[idx].status = ok ? "ok" : "error"
                                $0.tools[idx].detail = detail
                            }
                        }
                    case "approval_required":
                        let aid = (ev["approvalId"] as? String) ?? UUID().uuidString
                        let action = (ev["action"] as? String) ?? "action"
                        let risk = (ev["risk"] as? String) ?? "medium"
                        let summary = (ev["summary"] as? String) ?? "Approve desktop action"
                        let item = ApprovalItem(id: aid, action: action, risk: risk, summary: summary, state: "pending")
                        annotator.addInlineApproval(item)
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.approvals.append(item) }
                    case "approval_resolved":
                        let aid = (ev["approvalId"] as? String) ?? ""
                        let ok = (ev["approved"] as? Bool) ?? false
                        annotator.resolveInlineApproval(id: aid, approved: ok)
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                            if let idx = $0.approvals.firstIndex(where: { $0.id == aid }) {
                                $0.approvals[idx].state = ok ? "approved" : "rejected"
                            }
                        }
                    case "error":
                        if let msg = ev["message"] as? String {
                            finalError = msg
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                                $0.text = $0.text.isEmpty ? "Error: \(msg)" : "\($0.text)\n\nError: \(msg)"
                            }
                        }
                    case "done":
                        if let ans = ev["answer"] as? String, !ans.isEmpty {
                            annotator.setInlineFinalText(ans)
                            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.text = ans }
                        }
                        mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.streaming = false }
                    default:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled {
                    finalError = error.localizedDescription
                    mutateBotMsg(botId: bot.id, msgId: botMsgId) {
                        $0.text = $0.text.isEmpty ? "Stopped: \(error.localizedDescription)" : $0.text
                        $0.streaming = false
                    }
                }
            }
            mutateBotMsg(botId: bot.id, msgId: botMsgId) { $0.streaming = false }
            annotator.finishInlineRun(errorMessage: finalError)
            runningBotId = nil
            activeRunId = nil
            isInlineRunActive = false
            if takeoverHUD.model.active {
                takeoverHUD.endTakeover(restoreWindow: false)
            }
            await fetchFleet()
        }
    }

    func stopActiveRun() {
        if let rid = activeRunId {
            Task {
                guard let url = URL(string: "\(cleanBaseURL())/api/autobots/runs/\(rid)/abort") else { return }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                _ = try? await URLSession.shared.data(for: req)
            }
        }
        if let bid = runningBotId, var list = messagesByBot[bid] {
            for i in list.indices where list[i].streaming {
                list[i].streaming = false
                if list[i].text.isEmpty {
                    list[i].text = "Stopped."
                }
            }
            messagesByBot[bid] = list
        }
        let wasInline = isInlineRunActive
        runTask?.cancel()
        runningBotId = nil
        activeRunId = nil
        isInlineRunActive = false
        annotator.finishInlineRun()
        if takeoverHUD.model.active {
            takeoverHUD.endTakeover(restoreWindow: !wasInline)
        }
    }

    func decideApproval(id: String, approved: Bool) {
        Task {
            guard let url = URL(string: "\(cleanBaseURL())/api/autobots/approvals/\(id)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["approved": approved])
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    func toggleToolsExpanded(msgId: UUID) {
        guard let bot = selectedBot else { return }
        mutateBotMsg(botId: bot.id, msgId: msgId) { $0.toolsExpanded.toggle() }
    }

    func previewTakeoverHUD() {
        let bot = selectedBot
        takeoverHUD.runDemoPreview(
            botName: bot?.name ?? "Bumblebee",
            botColor: bot?.color ?? "pink",
            botShape: bot?.resolvedShape ?? "drop"
        )
    }

    private func mutateBotMsg(botId: String, msgId: UUID, _ mutate: (inout ChatMessage) -> Void) {
        guard var list = messagesByBot[botId],
              let idx = list.firstIndex(where: { $0.id == msgId }) else { return }
        mutate(&list[idx])
        messagesByBot[botId] = list
    }

    private func shortTime() -> String {
        let df = DateFormatter()
        df.dateFormat = "h:mm a"
        return df.string(from: Date())
    }

    // MARK: - WebSocket Loop

    private func connectionLoop() async {
        var backoff: UInt64 = 1
        while shouldRun && !Task.isCancelled {
            guard let url = wsEndpoint() else {
                statusText = "Invalid URL"
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                continue
            }
            statusText = "Connecting…"
            let session = URLSession(configuration: .default)
            let task = session.webSocketTask(with: url)
            self.wsTask = task
            task.resume()

            do {
                try await sendJSON(DesktopActions.hostHelloPayload(), over: task)
                connected = true
                statusText = "Ready · \(DesktopActions.screenSizeString())"
                backoff = 1
                await fetchFleet()

                while shouldRun && !Task.isCancelled {
                    let msg = try await task.receive()
                    switch msg {
                    case .string(let text):
                        await handleIncoming(text, over: task)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            await handleIncoming(text, over: task)
                        }
                    @unknown default:
                        break
                    }
                }
            } catch {
                connected = false
                if shouldRun {
                    statusText = "Asleep"
                    try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                    backoff = min(backoff * 2, 8)
                }
            }
            task.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }
    }

    private func fleetPollLoop() async {
        while shouldRun && !Task.isCancelled {
            await fetchFleet()
            refreshPermissions()
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
    }

    private func sendJSON(_ obj: [String: Any], over task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let str = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(str))
    }

    private func handleIncoming(_ text: String, over task: URLSessionWebSocketTask) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = json["type"] as? String else { return }

        switch kind {
        case "hello_ack":
            connected = true
            statusText = "Ready · \(DesktopActions.screenSizeString())"
        case "hud_start":
            let name = (json["botName"] as? String) ?? "Autobot"
            let color = (json["botColor"] as? String) ?? "blue"
            let shape = BotPalette.canonicalShape(for: (json["botShape"] as? String) ?? "duo")
            let status = (json["status"] as? String) ?? "Controlling computer…"
            takeoverHUD.beginTakeover(botName: name, botColor: color, botShape: shape, status: status)
        case "hud_action":
            let label = (json["label"] as? String) ?? "Working…"
            let action = (json["action"] as? String) ?? "inspect"
            let x = (json["x"] as? Double) ?? (json["x"] as? Int).map(Double.init)
            let y = (json["y"] as? Double) ?? (json["y"] as? Int).map(Double.init)
            takeoverHUD.updateAction(label: label, action: action, x: x, y: y)
        case "hud_end":
            takeoverHUD.endTakeover(restoreWindow: !isInlineRunActive)
        case "routine_finished":
            let finishedBotId = json["botId"] as? String
            await fetchFleet()
            if let bid = finishedBotId {
                await loadChatHistory(for: bid)
            }
        case "exec":
            guard let rid = json["requestId"] as? String,
                  let action = json["action"] as? String else { return }
            let params = (json["params"] as? [String: Any]) ?? [:]
            let entry = ActivityEntry(time: shortTime(), action: action, status: "running", detail: "Running…")
            activity.insert(entry, at: 0)
            if activity.count > 25 { activity = Array(activity.prefix(25)) }

            let result: ActionResult = await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    cont.resume(returning: DesktopActions.execute(action: action, params: params))
                }
            }
            if let idx = activity.firstIndex(where: { $0.id == entry.id }) {
                activity[idx] = ActivityEntry(
                    time: entry.time,
                    action: action,
                    status: result.ok ? "ok" : "error",
                    detail: result.ok ? "Done" : (result.error ?? "Failed")
                )
            }
            var payload: [String: Any] = ["type": "result", "requestId": rid, "ok": result.ok]
            if let d = result.data { payload["data"] = d }
            if let e = result.error { payload["error"] = e }
            try? await sendJSON(payload, over: task)
        default:
            break
        }
    }
}
