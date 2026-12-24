import SwiftUI

/// An agent's own page: whether it is ready, what its new sessions start with, and,
/// folded away, where it is installed.
struct RuntimeSetupView: View {
    @ObservedObject var model: AppModel
    let runtime: RuntimeKind
    @State private var installationPath: String?
    @State private var installationError: String?
    @State private var configuredAgents: [String] = []
    @State private var showsDetails: Bool
    @State private var checking = false

    init(model: AppModel, runtime: RuntimeKind, showsDetails: Bool = false) {
        self.model = model
        self.runtime = runtime
        _showsDetails = State(initialValue: showsDetails)
    }

    private var quiet: Color { PanelTheme.pick(CompanionStyle.tertiary, CompanionStyle.secondary, CompanionStyle.secondary) }

    var body: some View {
        let scroll = ScrollView {
            VStack(alignment: .leading, spacing: PanelTheme.pick(18, 18, 14)) {
                if !runtime.isSupported {
                    Text("Update the app to set up \(runtime.rawValue). Its saved conversation and profile remain intact.")
                        .foregroundStyle(CompanionStyle.secondary)
                } else {
                    connection
                    if model.readyRuntimes.contains(runtime), runtime.capabilities.modelSelection { StartingModelSettings(model: model, runtime: runtime) }
                    if runtime == .openclaw { agents }
                    details
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
        }
        Group {
            if PanelTheme.current == .refined { scroll.scrollEdgeFade() } else { scroll }
        }
        .settingsInfo()
        // Before the first frame, so the page never says "Not installed" until it has looked.
        .onAppear { detectInstallation() }
        .onChange(of: model.runtimeSettingsRevision) { detectInstallation() }
        .onChange(of: runtime) { detectInstallation() }
    }

    // MARK: Connection

    private enum Readiness { case pending, connected, ready, failed(String), found, missing }

    private var state: Readiness {
        let status = model.connectionStatus(for: runtime)
        if model.runtimeSettingsPending.contains(runtime) { return .pending }
        if status.connected { return .connected }
        if model.readyRuntimes.contains(runtime) { return .ready }
        if status.message != RuntimeRouter.connectsOnDemand { return .failed(status.message) }
        return installationPath == nil ? .missing : .found
    }

    private var connection: some View {
        let state = self.state
        let title: String, detail: String, action: String
        // The button is the next step only where there is one.
        var next = false, failed = false
        switch state {
        case .pending: (title, detail, action, next) = ("Reconnect to use your changes", "Running sessions finish first.", "Reconnect", true)
        case .connected: (title, detail, action) = ("Connected", "Uses your own \(runtime.title) setup.", "Check again")
        case .ready: (title, detail, action) = ("Ready", "Starts when you send a message.", "Check again")
        case .failed(let reason): (title, detail, action, failed) = ("Could not connect", reason, "Check again", true)
        case .found: (title, detail, action, next) = ("Found on this Mac", "Sign in with \(runtime.title) itself, then connect it here.", "Connect", true)
        case .missing: (title, detail, action) = ("Not installed", "Install \(runtime.title) and sign in there first.", "Check again")
        }
        return SettingsGroup {
            HStack(spacing: 12) {
                AgentLogo(runtime: runtime, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(failed ? CompanionStyle.amber : CompanionStyle.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if checking { ProgressView().controlSize(.small) }
                if case .missing = state, let url = runtime.setupURL {
                    Button("How to install") { NSWorkspace.shared.open(url) }.buttonStyle(NotchPillButtonStyle(prominent: true, small: true))
                }
                Button(action, action: check)
                    .buttonStyle(NotchPillButtonStyle(prominent: next, small: true)).fixedSize().disabled(checking)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    private func check() {
        checking = true
        Task {
            if case .pending = state { await model.reconnect() } else { await model.connectRuntime(runtime) }
            detectInstallation()
            checking = false
        }
    }

    // MARK: OpenClaw's agent

    private var agents: some View {
        let selected = RuntimeProfileIdentity.decodeOpenClaw(RuntimeRoute.defaultProfile(.openclaw)).agent
        return SettingsGroup("Agent") {
            if configuredAgents.isEmpty {
                Text("Configure an agent in OpenClaw, then check again.").foregroundStyle(CompanionStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 11)
            }
            ForEach(configuredAgents, id: \.self) { agent in
                Button { model.setOpenClawAgent(agent) } label: {
                    HStack(spacing: 8) {
                        Text(agent)
                        Spacer(minLength: 0)
                        if selected == agent { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
                    }
                    .padding(.horizontal, 14).frame(height: 38)
                }
                .buttonStyle(NotchRowButtonStyle(cornerRadius: PanelTheme.pick(CompanionStyle.Radius.card, 12, CompanionStyle.radius)))
                .accessibilityAddTraits(selected == agent ? .isSelected : [])
            }
        }
    }

    // MARK: Details

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showsDetails.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showsDetails ? 90 : 0)).frame(width: 10)
                    Text("Installation and profile")
                }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(CompanionStyle.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pressableCursor().padding(.leading, 4)
            .accessibilityValue(showsDetails ? "Expanded" : "Collapsed")
            if showsDetails {
                SettingsGroup {
                    if runtime != .openclaw {
                        location("Installation", runtime.installationLocation, path: installationPath ?? runtime.installationLocation.saved() ?? "Not found")
                    }
                    if runtime.usesNativeProfileOnly {
                        location("Profile folder", nil, path: RuntimeRoute.defaultProfile(runtime), divider: true)
                    } else {
                        location("Profile folder", runtime.profileLocation,
                                 path: RuntimeProfileIdentity.directory(RuntimeRoute.defaultProfile(runtime), runtime: runtime), divider: runtime != .openclaw)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let installationError { Text(installationError).foregroundStyle(CompanionStyle.amber) }
                    Text(runtime.capabilityNote)
                    if let limit = model.modelCatalogs[ModelCatalogKey(route: RuntimeRoute(runtime: runtime), cwd: model.workspacePath)]?.configuredContextWindow {
                        Text("Context limit set in \(runtime.title): \(limit.formatted()) tokens.")
                    }
                    Text("A new profile folder applies to new sessions. Earlier conversations keep theirs. Notch Companion never asks for your \(runtime.title) login.")
                    if installationPath != nil, let url = runtime.setupURL {
                        Button("Open the setup guide") { NSWorkspace.shared.open(url) }.buttonStyle(NotchPillButtonStyle(small: true))
                    }
                }
                .font(.system(size: 11.5)).foregroundStyle(quiet).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            }
        }
    }

    /// A folder or program the agent uses, its path underneath, and the way to change it.
    private func location(_ title: String, _ setting: RuntimeLocation?, path: String, divider: Bool = false) -> some View {
        VStack(spacing: 0) {
            if divider {
                Rectangle().fill(PanelTheme.pick(Color.white.opacity(0.06), CompanionStyle.separator, CompanionStyle.rule)).frame(height: 0.5).padding(.leading, 14)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    Text((path as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(quiet)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let setting {
                    if setting.saved() != nil {
                        Button("Automatic") { model.resetRuntimeLocation(setting) }
                            .buttonStyle(NotchPillButtonStyle(small: true))
                            .accessibilityLabel("Use automatic \(setting.title.lowercased())")
                    }
                    Button("Choose…") { model.chooseRuntimeLocation(setting) }
                        .buttonStyle(NotchPillButtonStyle(small: true))
                        .accessibilityLabel("Choose \(setting.title.lowercased())")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private func detectInstallation() {
        guard runtime.isSupported else { return }
        do {
            let environment = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser
            if runtime == .hermes {
                installationPath = try RuntimeInstallation.hermes(environment: environment, userHome: home,
                                                                  configuredSource: runtime.installationLocation.saved()).source.path
            } else if runtime == .openclaw {
                let profile = RuntimeProfileIdentity.decodeOpenClaw(RuntimeRoute.defaultProfile(runtime)).directory
                configuredAgents = try OpenClawConfiguration.configuredAgents(profileID: profile)
                installationPath = profile
            } else {
                installationPath = try RuntimeInstallation.executable(for: runtime, environment: environment, userHome: home,
                                                                     configuredExecutable: runtime.installationLocation.saved()).path
            }
            installationError = nil
        } catch {
            installationPath = nil
            installationError = error.localizedDescription
            // A location you chose that no longer works is yours to change.
            if runtime.installationLocation.saved() != nil { showsDetails = true }
        }
    }
}

/// The model and reasoning effort an agent's new sessions start with.
struct StartingModelSettings: View {
    @ObservedObject var model: AppModel
    let runtime: RuntimeKind

    var body: some View {
        let key = ModelCatalogKey(route: RuntimeRoute(runtime: runtime), cwd: model.workspacePath)
        let catalog = model.modelCatalogs[key]
        let chosen = model.startingModel(key.route)
        let shown = chosen ?? catalog?.defaultModel
        let option = shown.flatMap { catalog?.option(for: $0) }
        let loading = model.loadingModelCatalogs.contains(key)
        let native = catalog?.defaultModel.map { catalog?.title(for: $0) ?? $0.model }
        SettingsGroup("New sessions start with") {
            SettingsRow("Model", info: "The model every new \(runtime.title) session starts with. You can still switch in each session. This changes nothing in \(runtime.title) itself.") {
                HStack(spacing: 8) {
                    if loading { ProgressView().controlSize(.mini) }
                    Menu {
                        modelMenu(catalog, native: native, chosen: chosen, key: key)
                    } label: {
                        MenuLabel(title: chosen.map { catalog?.title(for: $0) ?? $0.model } ?? native ?? "\(runtime.title)'s own")
                    }
                    .notchMenu()
                    .disabled(catalog == nil)
                    .accessibilityLabel("Model")
                }
            }
            if let option, !option.reasoningEfforts.isEmpty {
                SettingsRow("Reasoning effort", info: "How long the model thinks before it answers. More effort is slower and uses more of your plan.", divider: true) {
                    Menu {
                        Picker("Reasoning effort", selection: effort(option, key: key, chosen: chosen)) {
                            Text("Automatic").tag(String?.none)
                            Divider()
                            ForEach(option.reasoningEfforts, id: \.self) { Text(RuntimeModelOption.effortTitle($0)).tag(Optional($0)) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    } label: {
                        let offered = chosen?.reasoningEffort.flatMap { option.reasoningEfforts.contains($0) ? $0 : nil }
                        MenuLabel(title: offered.map(RuntimeModelOption.effortTitle) ?? "Automatic")
                    }
                    .notchMenu()
                    .accessibilityLabel("Reasoning effort")
                }
            }
            if let message = model.modelCatalogErrors[key] ?? unavailable(chosen, in: catalog) {
                HStack(spacing: 8) {
                    Text(message).foregroundStyle(CompanionStyle.amber).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Try again") { Task { await model.loadModels(for: key, refresh: true) } }
                        .buttonStyle(NotchPillButtonStyle(small: true)).disabled(loading)
                }
                .font(.system(size: 11.5)).padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
        .task(id: key) { await model.loadModels(for: key, reread: runtime == .hermes) }
    }

    @ViewBuilder private func modelMenu(_ catalog: RuntimeModelCatalog?, native: String?, chosen: RuntimeModelChoice?, key: ModelCatalogKey) -> some View {
        let selection = Binding(get: { chosen?.id }) { id in
            var next = id.flatMap { id in catalog?.models.first { $0.id == id } }?.choice
            // The effort carries over to a model that has it.
            if let effort = chosen?.reasoningEffort, let picked = next, catalog?.option(for: picked)?.reasoningEfforts.contains(effort) == true { next?.reasoningEffort = effort }
            model.setStartingModel(next, for: key.route)
        }
        Picker("Model", selection: selection) {
            Text("\(runtime.title)'s own default" + (native.map { " (\($0))" } ?? "")).tag(String?.none)
        }
        .pickerStyle(.inline).labelsHidden()
        let sections = RuntimeModelCatalog.sections(catalog?.models ?? [])
        ForEach(sections) { section in
            let models = Picker(section.title, selection: selection) {
                ForEach(section.options) { Text($0.title).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline).labelsHidden()
            if sections.count > 1 { Menu(section.title) { models } } else { models }
        }
        Divider()
        Button("Refresh the list") { Task { await model.loadModels(for: key, refresh: true) } }
    }

    private func effort(_ option: RuntimeModelOption, key: ModelCatalogKey, chosen: RuntimeModelChoice?) -> Binding<String?> {
        Binding(get: { chosen?.reasoningEffort }) { effort in
            guard chosen != nil || effort != nil else { return }
            // An effort needs a model beside it; the agent's own default becomes an explicit choice.
            var next = chosen ?? option.choice
            next.reasoningEffort = effort
            model.setStartingModel(next, for: key.route)
        }
    }

    private func unavailable(_ choice: RuntimeModelChoice?, in catalog: RuntimeModelCatalog?) -> String? {
        guard let choice, let catalog, !catalog.models.isEmpty, catalog.option(for: choice) == nil else { return nil }
        return "\(runtime.title) no longer offers \(choice.model). New sessions use its own default until you choose another."
    }
}

/// A pill that opens a menu.
struct MenuLabel: View {
    var title: String

    var body: some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(CompanionStyle.faint)
        }
    }
}

extension View {
    func notchMenu() -> some View { menuStyle(.button).menuIndicator(.hidden).buttonStyle(NotchPillButtonStyle(small: true)) }
}
