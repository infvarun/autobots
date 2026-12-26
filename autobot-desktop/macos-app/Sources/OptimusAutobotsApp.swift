import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURL: ((URL) -> Void)?
    private var markStatusItem: NSStatusItem?
    private var onMarkScreenAction: (() -> Void)?
    private var onClearPinsAction: (() -> Void)?
    private var onOpenMainWindowAction: (() -> Void)?

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            onOpenURL?(url)
        }
    }

    @MainActor
    func installMenuBarMarkItem(
        onMark: @escaping () -> Void,
        onClear: @escaping () -> Void,
        onOpenApp: @escaping () -> Void
    ) {
        self.onMarkScreenAction = onMark
        self.onClearPinsAction = onClear
        self.onOpenMainWindowAction = onOpenApp
        guard markStatusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            let img = NSImage(systemSymbolName: "pencil.tip.crop.circle", accessibilityDescription: "Mark Screen")
            img?.isTemplate = true
            btn.image = img
            btn.toolTip = "Mark Screen & Ask Inline (⌃⇧A) · Right-click for options"
            btn.target = self
            btn.action = #selector(handleMarkStatusItemClick(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.markStatusItem = item
    }

    @MainActor
    @objc private func handleMarkStatusItemClick(_ sender: NSStatusBarButton) {
        let ev = NSApp.currentEvent
        let isRightClick = ev?.type == .rightMouseUp || (ev?.modifierFlags.contains(.control) == true)
        if isRightClick, let item = markStatusItem {
            let menu = NSMenu()
            let markItem = NSMenuItem(title: "Mark Screen & Ask Inline (⌃⇧A)", action: #selector(menuMarkScreen), keyEquivalent: "")
            markItem.target = self
            let clearItem = NSMenuItem(title: "Clear Screen Pins", action: #selector(menuClearPins), keyEquivalent: "")
            clearItem.target = self
            let openItem = NSMenuItem(title: "Open Optimus Autobots", action: #selector(menuOpenApp), keyEquivalent: "")
            openItem.target = self
            menu.addItem(markItem)
            menu.addItem(clearItem)
            menu.addItem(.separator())
            menu.addItem(openItem)
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            onMarkScreenAction?()
        }
    }

    @MainActor @objc private func menuMarkScreen() { onMarkScreenAction?() }
    @MainActor @objc private func menuClearPins() { onClearPinsAction?() }
    @MainActor @objc private func menuOpenApp() { onOpenMainWindowAction?() }
}

@main
struct OptimusAutobotsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var bridge = AutobotBridge()

    var body: some Scene {
        Window("Optimus Autobots", id: "main") {
            RootWorkspaceView(
                bridge: bridge,
                draft: bridge.createDraft,
                routineDraft: bridge.routineDraft,
                onAppearSetup: { openMain in
                    appDelegate.onOpenURL = { url in
                        Task { @MainActor in bridge.handleDeepLink(url) }
                    }
                    appDelegate.installMenuBarMarkItem(
                        onMark: { bridge.startMarkScreen(hideMainWindow: false) },
                        onClear: { bridge.clearScreenAnnotations() },
                        onOpenApp: { openMain() }
                    )
                }
            )
                .frame(minWidth: 900, idealWidth: 1140, minHeight: 580, idealHeight: 740)
                .onOpenURL { url in
                    bridge.handleDeepLink(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            AutobotMenuPopover(bridge: bridge)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: bridge.takeoverHUD.model.active ? "bolt.circle.fill" : (bridge.connected ? "cpu.fill" : "cpu"))
                Text(bridge.connected ? "\(bridge.bots.count)/\(bridge.maxBots)" : "Off")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Root Gate (Optimus Web Sign-In or Calm 3-Pane App)

struct RootWorkspaceView: View {
    @ObservedObject var bridge: AutobotBridge
    @ObservedObject var draft: CreateBotDraftModel
    @ObservedObject var routineDraft: RoutineDraftModel
    let onAppearSetup: (@escaping () -> Void) -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if bridge.authSession.signed_in || bridge.skippedSignIn {
                ThreePaneWorkspace(bridge: bridge)
            } else {
                OptimusSignInView(bridge: bridge)
            }
        }
        .onAppear {
            onAppearSetup {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .sheet(isPresented: $draft.isPresented) {
            CreateBotSheet(draft: draft) {
                bridge.saveDraftBot()
            }
        }
        .sheet(isPresented: $routineDraft.isPresented) {
            RoutineEditorSheet(
                draft: routineDraft,
                botName: bridge.selectedBot?.name ?? "Autobot",
                accent: BotPalette.color(for: bridge.selectedBot?.color ?? "blue"),
                onSave: { bridge.saveRoutineDraft() },
                onDelete: routineDraft.editingId.map { id in
                    { bridge.deleteRoutine(id: id) }
                }
            )
        }
    }
}

struct OptimusSignInView: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        VStack(spacing: 22) {
            Spacer()

            BotAvatarView(shape: "duo", colorId: "blue", size: 88, active: false)

            VStack(spacing: 6) {
                Text("Welcome to Optimus Autobots")
                    .font(.system(size: 22, weight: .bold))
                Text("Sign in via Optimus Web to inherit your Pfizer Digital teams, apps, and permissions.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            VStack(spacing: 10) {
                Button {
                    bridge.signInWithOptimus()
                } label: {
                    HStack(spacing: 8) {
                        if bridge.waitingForWebAuth {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.up.right.square.fill")
                        }
                        Text(bridge.waitingForWebAuth ? "Waiting for approval in Optimus Web…" : "Sign in with Optimus")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(BotPalette.pfizerBlue))
                }
                .buttonStyle(.plain)
                .disabled(bridge.waitingForWebAuth)

                Button("Continue locally without web sign-in") {
                    bridge.skippedSignIn = true
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle().fill(bridge.connected ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text(bridge.connected ? "Connected to local Optimus Harness" : "Waiting for Optimus Harness on \(bridge.serverURL)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Calm 3-Pane Desktop Workspace (Inspired by Screenshots)

struct ThreePaneWorkspace: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        HStack(spacing: 0) {
            LeftBotRail(bridge: bridge)
            Divider().opacity(0.45)
            CenterChatCanvas(bridge: bridge)
            if bridge.showInspector {
                InspectorResizeHandle(bridge: bridge)
                RightBotInspector(bridge: bridge)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Interactive drag handle allowing smooth horizontal resizing of the right Activity/Config pane.
struct InspectorResizeHandle: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(bridge.inspectorDividerHovering ? BotPalette.pfizerBlue.opacity(0.45) : Color.primary.opacity(0.11))
                .frame(width: bridge.inspectorDividerHovering ? 2 : 1)
        }
        .frame(width: 7)
        .contentShape(Rectangle())
        .onHover { inside in
            bridge.inspectorDividerHovering = inside
            if inside {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if bridge.inspectorDragStartWidth == nil {
                        bridge.inspectorDragStartWidth = bridge.inspectorWidth
                    }
                    let start = bridge.inspectorDragStartWidth ?? bridge.inspectorWidth
                    let proposed = start - value.translation.width
                    bridge.inspectorWidth = min(max(proposed, 300), 560)
                }
                .onEnded { _ in
                    bridge.inspectorDragStartWidth = nil
                }
        )
        .help("Drag to resize settings panel")
    }
}

// MARK: - Left Slim Icon Rail (Up to 5 Autobots)

struct LeftBotRail: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        VStack(spacing: 12) {
            // Space for macOS traffic lights
            Spacer().frame(height: 22)

            OptimusRailBadge()
                .help("Optimus Digital Platform")
                .onTapGesture { bridge.openConsole() }

            VStack(spacing: 8) {
                ForEach(bridge.bots) { bot in
                    let isSelected = bridge.selectedBot?.id == bot.id
                    let isRunning = bridge.runningBotId == bot.id
                    Button {
                        bridge.selectBot(bot)
                    } label: {
                        BotAvatarView(shape: bot.resolvedShape, colorId: bot.color, size: 32, active: isRunning)
                            .frame(width: 44, height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.08) : .clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(isRunning ? BotPalette.color(for: bot.color).opacity(0.6) : .clear, lineWidth: 1.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("\(bot.name) · \(bot.role)")
                }
            }

            Spacer()

            VStack(spacing: 14) {
                Button {
                    bridge.createDraft.openNew()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(bridge.bots.count >= bridge.maxBots ? .tertiary : .secondary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .disabled(bridge.bots.count >= bridge.maxBots)
                .help(bridge.bots.count >= bridge.maxBots ? "Maximum of \(bridge.maxBots) Autobots reached" : "Create new Bot (\(bridge.bots.count)/\(bridge.maxBots))")

                Button {
                    bridge.openConsole()
                } label: {
                    Image(systemName: "globe")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .help("Open Optimus Web Console")

                // Optimus Signed-In Avatar
                Button {
                    bridge.showAccountMenu.toggle()
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Circle()
                            .fill(BotPalette.pfizerBlue)
                            .frame(width: 34, height: 34)
                            .overlay(
                                Text(bridge.authSession.user_initials ?? "OP")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            )
                        Circle()
                            .fill(bridge.authSession.signed_in ? Color.green : Color.orange)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $bridge.showAccountMenu) {
                    AccountPermissionsPopover(bridge: bridge)
                }
            }
            .padding(.bottom, 14)
        }
        .frame(width: 64)
        .background(Color.primary.opacity(0.025))
    }
}

struct AccountPermissionsPopover: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if bridge.authSession.signed_in {
                Text(bridge.authSession.user_name ?? "Optimus User")
                    .font(.headline)
                Text(bridge.authSession.user_email ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let team = bridge.authSession.team_name {
                    Text("Team: \(team)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                Text("Permissions from Optimus Web")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    permLine("ServiceNow & Dynatrace Ops", bridge.authSession.permissions.optimus_ops)
                    permLine("Computer Use & Vision", bridge.authSession.permissions.computer_use)
                    permLine("Files & Clipboard", bridge.authSession.permissions.files_clipboard)
                    permLine("Automations & Shell", bridge.authSession.permissions.shell_automation)
                }
                Divider()
                HStack {
                    Button("Update in Optimus Web") {
                        bridge.showAccountMenu = false
                        bridge.signInWithOptimus()
                    }
                    .controlSize(.small)
                    Spacer()
                    Button("Sign out") {
                        bridge.signOutOptimus()
                    }
                    .controlSize(.small)
                }
            } else {
                Text("Not signed in via Optimus Web")
                    .font(.subheadline.weight(.semibold))
                Button("Sign in with Optimus") {
                    bridge.showAccountMenu = false
                    bridge.signInWithOptimus()
                }
                .buttonStyle(.borderedProminent)
                .tint(BotPalette.pfizerBlue)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    private func permLine(_ title: String, _ granted: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: granted ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(granted ? .green : .secondary)
                .font(.caption)
            Text(title).font(.caption)
        }
    }
}

// MARK: - Center Clean Chat Canvas

struct CenterChatCanvas: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        VStack(spacing: 0) {
            // Top calm pill bar
            HStack {
                Spacer()
                if let bot = bridge.selectedBot {
                    HStack(spacing: 8) {
                        Button {
                            bridge.showInspector = true
                            bridge.inspectorTab = "activity"
                        } label: {
                            HStack(spacing: 8) {
                                BotAvatarView(shape: bot.resolvedShape, colorId: bot.color, size: 22)
                                Text(bot.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
                            )
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Menu {
                            ForEach(bridge.availableModels) { opt in
                                Button {
                                    bridge.setBotModel(opt.id)
                                } label: {
                                    HStack {
                                        Text(opt.note != nil ? "\(opt.label) — \(opt.note!)" : opt.label)
                                        if bridge.activeModelId(for: bot) == opt.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "cpu")
                                    .font(.system(size: 11))
                                    .foregroundStyle(BotPalette.color(for: bot.color))
                                Text(bridge.activeModelLabel(for: bot))
                                    .font(.system(size: 12, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.primary.opacity(0.045)))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Switch model for \(bot.name)")
                    }
                }
                Spacer()
            }
            .overlay(alignment: .trailing) {
                HStack(spacing: 8) {
                    Button {
                        bridge.startMarkScreen(hideMainWindow: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "pencil.tip.crop.circle")
                                .font(.system(size: 13))
                            Text("Mark")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Draw on screen & ask inline (⌃⇧A)")

                    Button {
                        bridge.clearChatForSelectedBot()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 13))
                            .frame(width: 30, height: 30)
                            .background(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(bridge.runningBotId != nil)
                    .help("New chat (clears this bot's chat & short-term memory)")

                    Button("Open Web") {
                        bridge.openConsole()
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                    .buttonStyle(.plain)

                    if !bridge.showInspector {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { bridge.showInspector = true }
                        } label: {
                            Image(systemName: "sidebar.right")
                                .font(.system(size: 14))
                                .frame(width: 30, height: 30)
                                .background(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.trailing, 18)
            }
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Message stream (editorial reading column, auto-scrolls to newest message)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(bridge.currentMessages) { msg in
                            ChatBubbleRow(
                                message: msg,
                                accent: BotPalette.color(for: bridge.selectedBot?.color ?? "blue"),
                                copied: bridge.copiedMessageId == msg.id,
                                busy: bridge.runningBotId != nil,
                                onApprove: { aid in bridge.decideApproval(id: aid, approved: true) },
                                onReject: { aid in bridge.decideApproval(id: aid, approved: false) },
                                onToggleTools: { bridge.toggleToolsExpanded(msgId: msg.id) },
                                onCopy: { bridge.copyMessageText(msg.text, id: msg.id) },
                                onEdit: { bridge.loadIntoComposer(msg.text) },
                                onResend: { bridge.sendPrompt(msg.text) }
                            )
                            .id(msg.id)
                        }
                        Color.clear.frame(height: 1).id("chat-bottom")
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 34)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
                .onChange(of: bridge.currentMessages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("chat-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: bridge.currentMessages.last?.text ?? "") { _, _ in
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }

            // Two-tier luminous enterprise composer (inspired by Screenshot 1)
            if let bot = bridge.selectedBot {
                let accent = BotPalette.color(for: bot.color)
                let busy = bridge.runningBotId != nil
                let hasText = !bridge.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let safetyLabel: String = {
                    switch bot.safety_mode {
                    case "autonomous": return "Full auto"
                    case "ask_all": return "Ask first"
                    default: return "Safe auto"
                    }
                }()
                let enterpriseBlue = Color(red: 0.14, green: 0.25, blue: 0.85)

                ZStack(alignment: .top) {
                    // Soft ambient top-edge horizon glow behind the card (signature luminous look)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    enterpriseBlue.opacity(0.18),
                                    accent.opacity(0.22),
                                    Color.cyan.opacity(0.16),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 18)
                        .blur(radius: 12)
                        .padding(.horizontal, 18)
                        .offset(y: -5)

                    VStack(spacing: 10) {
                        // Top row: spacious multi-line input
                        TextField("Ask \(bot.name) anything — or click Mark to annotate screen", text: $bridge.composerText, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14.5))
                            .lineLimit(1...5)
                            .onSubmit {
                                if !busy && hasText {
                                    bridge.sendPrompt(bridge.composerText)
                                }
                            }
                            .disabled(busy)
                            .padding(.horizontal, 16)
                            .padding(.top, 14)

                        // Bottom control strip inside the composer card
                        HStack(spacing: 10) {
                            // '+' Routines & Actions menu
                            Menu {
                                ForEach(bot.quick_tasks) { qt in
                                    Button(qt.label) {
                                        bridge.sendPrompt(qt.prompt)
                                    }
                                }
                                if !bot.quick_tasks.isEmpty { Divider() }
                                Button("Mark Screen & Ask Inline (⌃⇧A)") {
                                    bridge.startMarkScreen(hideMainWindow: true)
                                }
                                Button("New Chat") {
                                    bridge.clearChatForSelectedBot()
                                }
                                Button("Preview Takeover HUD") {
                                    bridge.previewTakeoverHUD()
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(Color.primary.opacity(0.05)))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .frame(width: 28)
                            .help("Routines & quick actions")

                            // Integrated Model selector right inside composer (matches Screenshot 1!)
                            Menu {
                                ForEach(bridge.availableModels) { opt in
                                    Button {
                                        bridge.setBotModel(opt.id)
                                    } label: {
                                        HStack {
                                            Text(opt.note != nil ? "\(opt.label) — \(opt.note!)" : opt.label)
                                            if bridge.activeModelId(for: bot) == opt.id {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "sparkle")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(
                                            LinearGradient(
                                                colors: [enterpriseBlue, accent],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                    Text(bridge.activeModelLabel(for: bot))
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Color(nsColor: MarkdownParser.enterpriseSlateNS))
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.primary.opacity(0.035)))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Switch model for \(bot.name)")

                            Spacer()

                            // Safety policy pill (matches Screenshot 1's shield mode pill!)
                            Menu {
                                Button("Safe auto (auto read-only)") { bridge.setBotSafetyMode("auto_readonly") }
                                Button("Full auto (autonomous)") { bridge.setBotSafetyMode("autonomous") }
                                Button("Ask first (confirm every action)") { bridge.setBotSafetyMode("ask_all") }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: bot.safety_mode == "autonomous" ? "bolt.shield" : "checkmark.shield")
                                        .font(.system(size: 11.5))
                                    Text(safetyLabel)
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Desktop safety policy")

                            // Mark Screen shortcut icon
                            Button {
                                bridge.startMarkScreen(hideMainWindow: true)
                            } label: {
                                Image(systemName: "pencil.tip.crop.circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Color(nsColor: MarkdownParser.enterpriseSlateNS))
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .help("Draw on screen & ask inline (⌃⇧A)")

                            // Luminous Send orb + Stop square when busy
                            if busy {
                                Button {
                                    bridge.stopActiveRun()
                                } label: {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color(red: 0.86, green: 0.30, blue: 0.28))
                                        .frame(width: 14, height: 14)
                                        .frame(width: 34, height: 34)
                                        .background(Circle().fill(Color.red.opacity(0.12)))
                                }
                                .buttonStyle(.plain)
                                .help("Stop active run")
                            } else {
                                Button {
                                    bridge.sendPrompt(bridge.composerText)
                                } label: {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(
                                            Circle().fill(
                                                LinearGradient(
                                                    colors: hasText ? [enterpriseBlue, accent] : [enterpriseBlue.opacity(0.35), accent.opacity(0.35)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                        )
                                        .shadow(color: hasText ? enterpriseBlue.opacity(0.28) : .clear, radius: 6, y: 2)
                                }
                                .buttonStyle(.plain)
                                .disabled(!hasText)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .shadow(color: Color(red: 0.12, green: 0.18, blue: 0.45).opacity(0.09), radius: 16, y: 4)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        enterpriseBlue.opacity(0.22),
                                        Color.primary.opacity(0.10),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.1
                            )
                    )
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 26)
                .padding(.bottom, 18)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ChatBubbleRow: View {
    let message: ChatMessage
    let accent: Color
    let copied: Bool
    let busy: Bool
    let onApprove: (String) -> Void
    let onReject: (String) -> Void
    let onToggleTools: () -> Void
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onResend: () -> Void

    private var trailSlate: Color {
        Color(nsColor: MarkdownParser.adaptiveColor(
            light: NSColor(calibratedRed: 0.38, green: 0.41, blue: 0.66, alpha: 1.0),
            dark: NSColor(calibratedRed: 0.64, green: 0.69, blue: 0.94, alpha: 1.0)
        ))
    }

    private func toolTrailSummary() -> String {
        let names = Array(
            NSOrderedSet(array: message.tools.map {
                $0.name
                    .replacingOccurrences(of: "desktop_", with: "")
                    .replacingOccurrences(of: "drawio_", with: "draw.io ")
                    .replacingOccurrences(of: "_", with: " ")
            })
        ).compactMap { $0 as? String }
        let preview = names.prefix(3).joined(separator: ", ")
        let countLabel = "\(message.tools.count) \(message.tools.count == 1 ? "action" : "actions")"
        return preview.isEmpty ? countLabel : "\(countLabel) · \(preview)"
    }

    var body: some View {
        VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 8) {
            if message.role == "user" {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(message.text)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [accent, accent.opacity(0.88)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: accent.opacity(0.18), radius: 8, y: 3)
                        )
                        .frame(maxWidth: 520, alignment: .trailing)

                    HStack(spacing: 12) {
                        Button(action: onCopy) {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(copied ? .green : .secondary)
                        }
                        .buttonStyle(.plain)

                        Button(action: onEdit) {
                            Label("Edit", systemImage: "pencil")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)

                        Button(action: onResend) {
                            Label("Resend", systemImage: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(busy ? .tertiary : .secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    // Guarded approval cards
                    ForEach(message.approvals) { apr in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: apr.state == "pending" ? "shield.lefthalf.filled" : "checkmark.shield.fill")
                                    .foregroundStyle(apr.state == "pending" ? accent : .green)
                                Text(apr.state == "pending" ? "Permission requested" : (apr.state == "approved" ? "Approved" : "Rejected"))
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(apr.risk.uppercased())
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange.opacity(0.18)))
                            }
                            Text(apr.summary).font(.system(size: 13))
                            if apr.state == "pending" {
                                HStack(spacing: 8) {
                                    Button("Approve & Run") { onApprove(apr.id) }
                                        .buttonStyle(.borderedProminent)
                                        .tint(accent)
                                        .controlSize(.small)
                                    Button("Reject") { onReject(apr.id) }
                                        .controlSize(.small)
                                }
                            }
                        }
                        .padding(13)
                        .background(RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.28), lineWidth: 1))
                    }

                    // Quiet editorial disclosure trail (inspired directly by Screenshot 1!)
                    if !message.tools.isEmpty {
                        let runningTool = message.tools.last(where: { $0.status == "running" })
                        VStack(alignment: .leading, spacing: 6) {
                            Button(action: onToggleTools) {
                                HStack(spacing: 6) {
                                    if runningTool != nil {
                                        ProgressView().controlSize(.mini)
                                        Text(runningTool!.name.replacingOccurrences(of: "desktop_", with: "").replacingOccurrences(of: "_", with: " "))
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(trailSlate)
                                    } else {
                                        Text(toolTrailSummary())
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(trailSlate)
                                    }
                                    Image(systemName: message.toolsExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(trailSlate.opacity(0.8))
                                }
                            }
                            .buttonStyle(.plain)

                            if message.toolsExpanded {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(message.tools) { t in
                                        HStack(spacing: 8) {
                                            Image(systemName: t.status == "ok" ? "checkmark.circle" : (t.status == "error" ? "xmark.circle" : "circle.dotted"))
                                                .font(.system(size: 12))
                                                .foregroundStyle(t.status == "ok" ? trailSlate : (t.status == "error" ? .red : accent))
                                            Text(t.name)
                                                .font(.system(size: 12, design: .monospaced))
                                                .foregroundStyle(t.status == "running" ? .primary : trailSlate)
                                            Spacer(minLength: 8)
                                            Text(t.detail)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .padding(.leading, 4)
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    // Crisp screenshot thumbnail card
                    if let data = message.screenshotData, let nsImg = NSImage(data: data) {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(nsImage: nsImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: 380, maxHeight: 210)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                                .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
                            if let cap = message.screenshotCaption {
                                Text(cap).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Full-width editorial enterprise Markdown output (NO boxy gray bubble!)
                    if !message.text.isEmpty || message.streaming {
                        if message.streaming && message.text.isEmpty {
                            HStack(spacing: 7) {
                                ProgressView().controlSize(.mini)
                                Text("Working")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(trailSlate)
                            }
                            .padding(.vertical, 2)
                        } else {
                            RichMarkdownView(text: message.text, accent: accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if !message.streaming && !message.text.isEmpty && message.text != "Hey! What are we working on together?" {
                            HStack(spacing: 12) {
                                Button(action: onCopy) {
                                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(copied ? .green : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 2)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading)
    }
}

// MARK: - Right Collapsible Bot Inspector (Activity | Config + HUD Settings)

struct RightBotInspector: View {
    @ObservedObject var bridge: AutobotBridge

    var body: some View {
        VStack(spacing: 0) {
            // Top bar: gear + close (exact screenshot rhythm)
            HStack {
                Button {
                    bridge.inspectorTab = (bridge.inspectorTab == "config") ? "activity" : "config"
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("Bot & HUD Configuration")

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { bridge.showInspector = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            if let bot = bridge.selectedBot {
                ScrollView {
                    VStack(spacing: 18) {
                        // Centered Bot Identity
                        VStack(spacing: 8) {
                            BotAvatarView(
                                shape: bot.resolvedShape,
                                colorId: bot.color,
                                size: 80,
                                active: bridge.runningBotId == bot.id
                            )
                            .onTapGesture { bridge.createDraft.openEdit(bot) }
                            .help("Click to change avatar or name")

                            Text(bot.name)
                                .font(.system(size: 18, weight: .bold))
                            Text(bot.role)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 4)

                        // Segmented Pill: Activity | Config
                        HStack(spacing: 4) {
                            segPill("Activity", id: "activity")
                            segPill("Config", id: "config")
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))

                        if bridge.inspectorTab == "activity" {
                            inspectorActivity(bot: bot)
                        } else {
                            inspectorConfig(bot: bot)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
        }
        .frame(width: bridge.inspectorWidth)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func hudToggleRow(_ title: String, isOn: Binding<Bool>, onChanged: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: isOn.wrappedValue) { _, _ in onChanged() }
        }
    }

    private func segPill(_ label: String, id: String) -> some View {
        let active = bridge.inspectorTab == id
        return Button {
            bridge.inspectorTab = id
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? Color(nsColor: .controlBackgroundColor) : .clear))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inspectorActivity(bot: AutobotSummary) -> some View {
        let accent = BotPalette.color(for: bot.color)

        // Routines & Scheduled Tasks Card
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Routines")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    bridge.routineDraft.openNew()
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                ForEach(bot.quick_tasks) { qt in
                    HStack(spacing: 10) {
                        Image(systemName: qt.isScheduledActive ? "clock.badge.checkmark" : (qt.schedule_kind != "manual" && !qt.enabled ? "pause.circle" : "bolt.circle"))
                            .font(.system(size: 13.5))
                            .foregroundStyle(qt.isScheduledActive ? accent : .secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(qt.label)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(qt.displaySchedule)
                                .font(.system(size: 10.5))
                                .foregroundStyle(qt.isScheduledActive ? accent.opacity(0.9) : .secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { bridge.sendPrompt(qt.prompt) }

                        HStack(spacing: 6) {
                            Button {
                                bridge.sendPrompt(qt.prompt)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(accent)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(accent.opacity(0.10)))
                            }
                            .buttonStyle(.plain)
                            .help("Run routine now")

                            Button {
                                bridge.routineDraft.openEdit(qt)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(Color.primary.opacity(0.05)))
                            }
                            .buttonStyle(.plain)
                            .help("Edit & schedule routine")

                            Button {
                                bridge.deleteRoutine(id: qt.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .help("Delete routine")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)

                    if qt.id != bot.quick_tasks.last?.id {
                        Divider().opacity(0.45).padding(.leading, 34)
                    }
                }

                if bot.quick_tasks.isEmpty {
                    Button {
                        bridge.routineDraft.openNew()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "calendar.badge.plus").foregroundStyle(accent)
                            Text("Create or schedule a routine").font(.system(size: 12.5))
                            Spacer()
                        }
                        .padding(12)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }

        // Computer Card (matches "Bot's computer" card in screenshot!)
        VStack(alignment: .leading, spacing: 8) {
            Text("Computer")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(bot.name)’s computer")
                            .font(.system(size: 13, weight: .semibold))
                        Text(bridge.takeoverHUD.model.active ? "Controlling…" : (bridge.connected ? "Ready · \(DesktopActions.screenSizeString())" : "Asleep"))
                            .font(.caption)
                            .foregroundStyle(bridge.connected ? .secondary : .tertiary)
                    }
                    Spacer()
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.primary.opacity(0.08), Color.primary.opacity(0.16)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 56, height: 38)
                        BotAvatarView(shape: bot.resolvedShape, colorId: bridge.connected ? bot.color : "gray", size: 22)
                    }
                }

                HStack(spacing: 8) {
                    Button("Preview HUD") {
                        bridge.previewTakeoverHUD()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)

                    Spacer()

                    Button("HUD Settings") {
                        bridge.inspectorTab = "config"
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }

        // macOS & Optimus Permissions card
        VStack(alignment: .leading, spacing: 8) {
            Text("Permissions")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                HStack {
                    Image(systemName: bridge.authSession.signed_in ? "checkmark.shield.fill" : "person.crop.circle.badge.questionmark")
                        .foregroundStyle(bridge.authSession.signed_in ? .green : .orange)
                    Text(bridge.authSession.signed_in ? "Inherited from Optimus Web" : "Sign in via Optimus Web")
                        .font(.caption.weight(.medium))
                    Spacer()
                }
                Divider().opacity(0.4)
                HStack(spacing: 6) {
                    permButton("Screen", ok: bridge.screenRecordingOK, pane: "Privacy_ScreenCapture")
                    permButton("Control", ok: bridge.accessibilityOK, pane: "Privacy_Accessibility")
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private func inspectorConfig(bot: AutobotSummary) -> some View {
        let accent = BotPalette.color(for: bot.color)

        // Computer Use HUD Settings (clean aligned rows + full-width stacked pickers)
        VStack(alignment: .leading, spacing: 8) {
            Text("Computer Use HUD")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                hudToggleRow("Hide window while controlling", isOn: $bridge.hudSettings.auto_hide_window) {
                    bridge.saveHudSettings()
                }
                hudToggleRow("Show top-center Bot pill", isOn: $bridge.hudSettings.show_top_pill) {
                    bridge.saveHudSettings()
                }
                hudToggleRow("Soothing edge glow", isOn: $bridge.hudSettings.edge_glow_enabled) {
                    bridge.saveHudSettings()
                }

                if bridge.hudSettings.edge_glow_enabled {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Glow target")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $bridge.hudSettings.edge_glow_target) {
                            Text("Active Browser").tag("browser")
                            Text("Full Screen").tag("screen")
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .onChange(of: bridge.hudSettings.edge_glow_target) { _, _ in bridge.saveHudSettings() }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Glow intensity")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(round(bridge.hudSettings.edge_glow_intensity * 100)))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bridge.hudSettings.edge_glow_intensity, in: 0.3...1.0)
                            .tint(accent)
                            .onChange(of: bridge.hudSettings.edge_glow_intensity) { _, _ in bridge.saveHudSettings() }
                    }
                }

                Divider().opacity(0.4)

                hudToggleRow("Miro-style smooth pointer", isOn: $bridge.hudSettings.miro_pointer_enabled) {
                    bridge.saveHudSettings()
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Motion feel")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $bridge.hudSettings.animation_speed) {
                        Text("Soothing").tag("soothing")
                        Text("Balanced").tag("balanced")
                        Text("Snappy").tag("snappy")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .onChange(of: bridge.hudSettings.animation_speed) { _, _ in bridge.saveHudSettings() }
                }

                Divider().opacity(0.4)

                HStack(spacing: 8) {
                    Image(systemName: "pencil.tip.crop.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text("Mark Screen is in the top macOS menu bar (⌃⇧A)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Mark") {
                        bridge.startMarkScreen(hideMainWindow: true)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }

                Button {
                    bridge.previewTakeoverHUD()
                } label: {
                    Label("Test Takeover HUD", systemImage: "play.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }

        // Bot-Specific Config
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(bot.name) Config")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Edit Avatar") { bridge.createDraft.openEdit(bot) }
                    .font(.caption)
                    .buttonStyle(.link)
            }

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Model")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $bridge.editModel) {
                        ForEach(bridge.availableModels) { opt in
                            Text(opt.label).tag(opt.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: bridge.editModel) { _, newVal in
                        if !newVal.isEmpty { bridge.setBotModel(newVal) }
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Safety policy")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $bridge.editSafety) {
                        Text("Ask first").tag("ask_all")
                        Text("Safe auto").tag("auto_readonly")
                        Text("Full auto").tag("autonomous")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Bot instructions")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $bridge.editInstructions)
                        .font(.system(size: 12))
                        .frame(height: 88)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                }

                HStack {
                    Button("Remove Bot", role: .destructive) {
                        bridge.deleteSelectedBot()
                    }
                    .controlSize(.small)
                    .disabled(bridge.bots.count <= 1)

                    Spacer()

                    Button("Save") {
                        bridge.saveBotConfig()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BotPalette.pfizerBlue)
                    .controlSize(.small)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
    }

    private func permButton(_ title: String, ok: Bool, pane: String) -> some View {
        Button {
            DesktopActions.openPrivacySettings(pane)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(ok ? .green : .orange)
                    .font(.caption)
                Text(title).font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Compact Menu Bar Extra

struct AutobotMenuPopover: View {
    @ObservedObject var bridge: AutobotBridge
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Optimus Autobots").font(.headline)
                    HStack(spacing: 6) {
                        Circle().fill(bridge.connected ? Color.green : Color.orange).frame(width: 7, height: 7)
                        Text(bridge.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Mark") {
                    bridge.startMarkScreen(hideMainWindow: false)
                }
                .controlSize(.small)
                Button("Clear Pins") {
                    bridge.clearScreenAnnotations()
                }
                .controlSize(.small)
            }

            Divider()

            ForEach(bridge.bots) { bot in
                HStack(spacing: 8) {
                    BotAvatarView(shape: bot.resolvedShape, colorId: bot.color, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bot.name).font(.subheadline.weight(.semibold))
                        Text(bot.role).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button("Chat") {
                        bridge.selectBot(bot)
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    .controlSize(.mini)
                }
            }

            Divider()

            HStack {
                Button("Open App") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(BotPalette.pfizerBlue)
                .controlSize(.small)

                Button("Optimus Web") { bridge.openConsole() }
                    .controlSize(.small)

                Spacer()

                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

// MARK: - Create / Edit & Schedule Routine Sheet

struct RoutineEditorSheet: View {
    @ObservedObject var draft: RoutineDraftModel
    let botName: String
    let accent: Color
    let onSave: () -> Void
    let onDelete: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.editingId == nil ? "Create Routine" : "Edit Routine")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Automate recurring or one-click workflows for \(botName)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    draft.isPresented = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }

            // Name
            VStack(alignment: .leading, spacing: 5) {
                Text("Routine name")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("e.g. Morning LabTrack Health Check", text: $draft.label)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    )
            }

            // Prompt
            VStack(alignment: .leading, spacing: 5) {
                Text("Instructions / Prompt")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: $draft.prompt)
                    .font(.system(size: 13))
                    .frame(height: 92)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    )
            }

            // Schedule Section
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Schedule")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if draft.scheduleKind != "manual" {
                        HStack(spacing: 6) {
                            Text(draft.enabled ? "Active" : "Paused")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(draft.enabled ? accent : .secondary)
                            Toggle("", isOn: $draft.enabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    }
                }

                Picker("", selection: $draft.scheduleKind) {
                    Text("On demand").tag("manual")
                    Text("Interval").tag("interval")
                    Text("Daily").tag("daily")
                    Text("Weekdays").tag("weekdays")
                    Text("Weekly").tag("weekly")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)

                if draft.scheduleKind == "interval" {
                    HStack {
                        Text("Repeat frequency")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: $draft.intervalMinutes) {
                            ForEach(RoutineDraftModel.intervalChoices, id: \.mins) { item in
                                Text(item.title).tag(item.mins)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 170)
                    }
                } else if draft.scheduleKind == "daily" || draft.scheduleKind == "weekdays" || draft.scheduleKind == "weekly" {
                    HStack(spacing: 12) {
                        if draft.scheduleKind == "weekly" {
                            HStack(spacing: 6) {
                                Text("Day")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $draft.weekday) {
                                    ForEach(Array(RoutineDraftModel.weekdayLabels.enumerated()), id: \.offset) { idx, name in
                                        Text(name).tag(idx)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 125)
                            }
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Text("Run at")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                            DatePicker("", selection: $draft.scheduledTime, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                                .datePickerStyle(.compact)
                        }
                    }
                }

                // Live schedule preview strip
                HStack(spacing: 7) {
                    Image(systemName: draft.scheduleKind == "manual" ? "bolt.circle" : (draft.enabled ? "clock.badge.checkmark" : "pause.circle"))
                        .font(.system(size: 12))
                        .foregroundStyle(draft.scheduleKind != "manual" && draft.enabled ? accent : .secondary)
                    Text(draft.scheduleSummary)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )

            // Footer buttons
            HStack(spacing: 10) {
                if let onDelete {
                    Button("Delete", role: .destructive) {
                        onDelete()
                    }
                    .controlSize(.regular)
                }

                Spacer()

                Button("Cancel") {
                    draft.isPresented = false
                }
                .keyboardShortcut(.cancelAction)

                let canSave = !draft.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(draft.editingId == nil ? "Create Routine" : "Save Routine") {
                    onSave()
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(!canSave)
            }
        }
        .padding(22)
        .frame(width: 470)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
