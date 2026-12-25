import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var sessions: [CompanionSession] = [] { didSet { glanceCache = nil; liveCache = nil; noticedCache = nil; indicatorCache = nil; moodCache = nil; wakeSessionsThatNeedYou(since: oldValue) } }
    @Published var currentID: String? {
        didSet {
            moodCache = nil
            // Leaving a session counts as seeing it, so it never archives the moment it stops being the selection.
            if let oldValue, oldValue != currentID { update(oldValue) { $0.lastSeenAt = Date() } }
            acknowledgeVisibleSession(); refreshConnection()
        }
    }
    @Published var expanded = false
    @Published var notchPresentation = NotchPresentation.restingPlaceholder
    @Published var composerFocusRequest = 0
    /// Sessions whose native fork or side chat is being created.
    @Published var forkingSessionIDs: Set<String> = []
    /// Waiting for its composer to put it at the caret.
    @Published var composerInsertion: ComposerInsertion?
    /// Harness commands for the `/` list, in memory: per session, and per profile and folder for drafts.
    @Published var commandCatalogs: [String: [RuntimeCommand]] = [:]
    @Published var hovering = false
    @Published var openOnHover = UserDefaults.standard.object(forKey: "notch.openOnHover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(openOnHover, forKey: "notch.openOnHover") }
    }
    /// The hover glance is the presented tier (the full panel is `expanded`).
    @Published var glancing = false
    @Published var hoverPreview = HoverPreview(rawValue: UserDefaults.standard.string(forKey: HoverPreview.key) ?? "") ?? .glance {
        didSet { UserDefaults.standard.set(hoverPreview.rawValue, forKey: HoverPreview.key) }
    }
    /// Announcements and the edge aura for finished, failed, and waiting sessions.
    @Published var statusEffects = UserDefaults.standard.object(forKey: "notch.statusEffects") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(statusEffects, forKey: "notch.statusEffects")
            if !statusEffects { announcement = nil; panelToast = nil }
        }
    }
    /// Trackpad: swipe down on the notch to open, up to close.
    @Published var swipeGestures = UserDefaults.standard.object(forKey: "notch.swipeGestures") as? Bool ?? true {
        didSet { UserDefaults.standard.set(swipeGestures, forKey: "notch.swipeGestures") }
    }
    /// The resting notch's contour leans toward a nearby pointer.
    @Published var pointerPull = UserDefaults.standard.object(forKey: "notch.pointerPull") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pointerPull, forKey: "notch.pointerPull") }
    }
    /// Stepped with the gaze at up to 60 Hz. It publishes on its own object, so a moving
    /// pointer redraws the contour and not every view of the model.
    let notchPullState = NotchPullState()
    var notchPull: NotchPull {
        get { notchPullState.pull }
        set { notchPullState.pull = newValue }
    }
    /// A working or waiting session shown in the resting band's right shoulder.
    @Published var liveActivityEnabled = UserDefaults.standard.object(forKey: LiveActivity.enabledKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(liveActivityEnabled, forKey: LiveActivity.enabledKey) }
    }
    /// A compact right-side announcement or a larger popup.
    @Published var updateStyle = NotchUpdateStyle.popup {
        didSet { preferences.set(updateStyle.rawValue, forKey: NotchUpdateStyle.key) }
    }
    @Published var companionAppearance = CompanionAppearance.mascot {
        didSet { preferences.set(companionAppearance.rawValue, forKey: CompanionAppearance.key) }
    }
    /// The host is presenting the current announcement on the popup stage.
    @Published var staging = false
    /// Which mascot Mascot brings; Pip's former users get Mote.
    @Published var mascotCharacter = MascotCharacter.mote {
        didSet { preferences.set(mascotCharacter.rawValue, forKey: MascotCharacter.key) }
    }
    var mascotLibrary: MascotLibrary { MascotLibrary.library(mascotCharacter) }
    /// A character whose sprites are not bundled falls back to the eyes.
    var mascotEnabled: Bool { companionAppearance == .mascot && mascotLibrary.isAvailable }
    @Published private(set) var announcement: NotchAnnouncement?
    /// Another session's result, named inside the open panel.
    @Published var panelToast: NotchAnnouncement?
    /// Settings → macOS notifications; tests capture them instead.
    var postSystemNotice: (SystemNotice) -> Void = { SystemNotifications.shared.post($0) }
    var removeSystemNotices: ([String]) -> Void = { SystemNotifications.shared.remove($0) }
    /// The eased gaze, stepped at up to 60 Hz. Unpublished: the eyes' own timeline reads it
    /// each frame, and Reduce Motion, which pauses that timeline, holds it at zero.
    var pointerOffset = CGSize.zero
    /// Set by the host after a quiet spell with nobody near; the eyes doze.
    @Published var drowsy = false
    /// A file is over the notch or just landed; the eyes widen toward it.
    @Published var receivingFile = false
    /// Counts accepted attachments (drop, picker, SnapShot), never browsing stored ones.
    @Published private(set) var attachmentEvent = 0
    /// The notch composer's attach button on the session page, in whole-notch
    /// coordinates, and the geometry it was measured on. A drop always lands on
    /// the session page, so this is where the dropped file glides.
    var attachButtonFrame: (frame: CGRect, geometry: NotchGeometry)?
    /// Counts the pointer touching the visible eyes or mascot; each one boops them.
    @Published var pokeEvent = 0
    @Published private(set) var fileDropChoice: FileDropChoice?
    @Published var geometry: NotchGeometry?
    @Published var reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @Published var connection = false
    @Published var connectionMessage = "Connects when you send a message."
    @Published var projectTrustSessionID: String?
    /// Finished turns whose work the user unfolded, shared by the notch and full window.
    @Published var expandedWork: Set<String> = []
    /// Change cards the user opened or closed ("session:turn"), for this run; others follow the default.
    @Published var changeDisclosure: [String: Bool] = [:]
    @Published var defaultRuntime: RuntimeKind = .hermes {
        didSet { preferences.set(defaultRuntime.rawValue, forKey: "runtime.default") }
    }
    /// The model and effort new sessions start with, by route; none is the harness's own default.
    @Published private var startingModels: [String: RuntimeModelChoice] = [:] {
        didSet { preferences.set(try? JSONEncoder().encode(startingModels), forKey: Self.startingModelsKey) }
    }
    @Published var showModelPicker = false {
        didSet { preferences.set(showModelPicker, forKey: "notch.showModelPicker") }
    }
    @Published var showContextUsage = false {
        didSet { preferences.set(showContextUsage, forKey: "notch.showContextUsage") }
    }
    @Published var showPermissionModes = false {
        didSet { preferences.set(showPermissionModes, forKey: "notch.showPermissionModes") }
    }
    @Published var showUsage = false {
        didSet { preferences.set(showUsage, forKey: "notch.showUsage") }
    }
    @Published var showSnapShot = false {
        didSet { preferences.set(showSnapShot, forKey: "notch.showSnapShot") }
    }
    /// The composer's microphone button; the dictation shortcut works either way.
    @Published var showDictation = true {
        didSet { preferences.set(showDictation, forKey: "notch.showDictation") }
    }
    /// A BCP 47 language for dictation; nil follows the system language.
    @Published var dictationLanguage: String? {
        didSet { preferences.set(dictationLanguage, forKey: Dictation.languageKey) }
    }
    @Published var dictationEngine = DictationEngine.system {
        didSet { preferences.set(dictationEngine.rawValue, forKey: DictationEngine.key) }
    }
    let dictation = Dictation()
    /// Mirrors `dictation.sessionID`, so the composer can offer Send while words are still coming.
    @Published private(set) var dictatingSessionID: String?
    @Published var openShortcut: KeyShortcut? {
        didSet { ShortcutAction.openPanel.save(openShortcut, preferences); shortcutsChanged?() }
    }
    @Published var dictateShortcut: KeyShortcut? {
        didSet { ShortcutAction.dictate.save(dictateShortcut, preferences); shortcutsChanged?() }
    }
    @Published var askShortcut: KeyShortcut? {
        didSet { ShortcutAction.ask.save(askShortcut, preferences); shortcutsChanged?() }
    }
    /// Hold to ask: the words finalized so far, shown in the notch's listening
    /// island. They stay while the island closes; the host clears them after.
    @Published var quickAsk: String?
    /// The hold shortcut is down, or its last words are being finalized: the
    /// listening island is the presented tier.
    @Published private(set) var asking = false { didSet { if oldValue != asking { askingChanged?() } } }
    var askingChanged: (() -> Void)?
    static let quickAskID = "quick-ask"
    /// The one Settings recorder waiting for keys; no shortcut fires meanwhile.
    @Published var recordingShortcut: ShortcutAction? { didSet { if oldValue != recordingShortcut { shortcutsChanged?() } } }
    /// Shortcuts macOS refused because another app holds them.
    @Published var unavailableShortcuts: Set<ShortcutAction> = []
    var shortcutsChanged: (() -> Void)?
    private var composingSessionIDs = Set<String>()
    @Published private var heldDictation: [String: String] = [:]
    /// The window that was in front when the notch last opened.
    @Published var snapShotSource: SnapShotSource?
    @Published var snapShotNeedsPermission = false
    /// Last reported account limits per runtime, kept across launches with their report times.
    @Published private(set) var rateLimits: [String: [RuntimeRateLimit]] = [:] {
        didSet { preferences.set(try? JSONEncoder().encode(rateLimits), forKey: "usage.rateLimits") }
    }
    @Published private(set) var rateLimitErrors: [String: String] = [:]
    @Published private(set) var refreshingRateLimits = false
    @Published var modelCatalogs: [ModelCatalogKey: RuntimeModelCatalog] = [:]
    @Published private(set) var loadingModelCatalogs: Set<ModelCatalogKey> = []
    @Published private(set) var modelCatalogErrors: [ModelCatalogKey: String] = [:]
    @Published var errorMessage: String? { didSet { if errorMessage != oldValue { limitNoticeSessionIDs = [] } } }
    /// The sessions whose account limit stop `errorMessage` reports: one limit stops several with the same words.
    private var limitNoticeSessionIDs: Set<String> = []
    @Published var page: PanelPage = .session { didSet { acknowledgeVisibleSession() } }
    @Published var requests: [PendingRequest] = [] { didSet { glanceCache = nil; liveCache = nil; moodCache = nil } }
    @Published var submitting = false
    @Published var sessionSearch = ""
    @Published var sessionFilter: SessionFilter = .all
    @Published var autoArchiveAfter = SessionAutoArchive.halfDay {
        didSet { preferences.set(autoArchiveAfter.rawValue, forKey: SessionAutoArchive.key); glanceCache = nil }
    }
    /// The one session row whose inline actions are open.
    @Published var sessionActionsID: String? { didSet { snoozeChoicesShown = false } }
    /// That row shows its snooze choices in place of its actions.
    @Published var snoozeChoicesShown = false { didSet { customSnoozeShown = false } }
    /// Those choices show the date-and-time picker instead.
    @Published var customSnoozeShown = false
    /// The latest archive, snooze or unpin, undoable for a few seconds.
    @Published var sessionUndo: SessionUndo?
    var sessionUndoTimer: Task<Void, Never>?
    /// Sleeps until the earliest snoozed session's wake.
    var snoozeTimer: Task<Void, Never>?
    @Published var removeWorktrees = WorktreeCleanup.archived {
        didSet { preferences.set(removeWorktrees.rawValue, forKey: WorktreeCleanup.key) }
    }
    /// Draft folders' branches for New worktree; absent outside Git.
    @Published var gitBranches: [String: GitBranches] = [:]
    var worktreeTimer: Task<Void, Never>?
    /// Sleeps until the next Resume at reset is due.
    var resumeTimer: Task<Void, Never>?
    /// Turns the user stopped this run; a limit failure arriving for one schedules nothing.
    var stoppedTurns: Set<String> = []
    /// Sessions last reopened without complete native history, where a later native message would be invisible.
    var unverifiedHistory: Set<String> = []
    /// Sessions whose native compaction is running.
    @Published var compactingSessionIDs: Set<String> = []
    /// Sessions whose Edit from here rewind is running.
    @Published var rewindingSessionIDs: Set<String> = []
    /// Sessions restoring files natively; no session in the same checkout may start a turn meanwhile.
    var restoringFilesSessionIDs: Set<String> = []
    /// Settings → Continue after a usage limit.
    @Published var resumeAutomatically = false {
        didSet { preferences.set(resumeAutomatically, forKey: Self.resumeAutomaticallyKey) }
    }
    /// Settings → Keep the Mac awake while agents work.
    @Published var keepAwake = true {
        didSet { preferences.set(keepAwake, forKey: Self.keepAwakeKey); updateKeepAwake() }
    }
    var awakeUntil = Date.distantPast
    /// Held while the Mac is kept from idle sleep.
    var awakeActivity: NSObjectProtocol?
    /// Each session's Commit, Push and Open pull request state, shared by the notch and full window.
    var gitActionControllers: [String: GitActionsController] = [:]
    /// Scheduled tasks, saved beside the session registry.
    @Published var scheduledTasks: [ScheduledTask] = []
    /// A tasks file this build cannot read is never overwritten.
    var scheduledTasksUnreadable = false
    /// The scheduled task open in its form (new or existing), and the one asking to be deleted.
    @Published var scheduledEditing: ScheduledTask?
    @Published var scheduledDeleting: String?
    /// Wakes for the next scheduled run or pull request poll.
    var automationTimer: Task<Void, Never>?
    var automationObservers: [(NotificationCenter, NSObjectProtocol)] = []
    /// Each watched pull request's polling, by session; in memory only.
    @Published var pullRequestPolls: [String: PullRequestPoll] = [:]
    var pullRequestPolling: Set<String> = []
    /// Runs `gh`; tests inject a fake.
    var pullRequestRunner: ([String]) async throws -> String = { try await PullRequestEvents.gh($0) }
    var worktreeCleanupTask: Task<Void, Never>?
    /// When each session's worktree removal was last tried, so a kept one waits an hour.
    var worktreeAttempts: [String: Date] = [:]
    /// Worktrees being recreated, by session.
    var worktreeRestores: [String: Task<Void, Error>] = [:]
    @Published private(set) var deferredOperation: DeferredOperation?
    @Published private(set) var answeringRequestIDs: Set<String> = []
    @Published private(set) var runtimeSettingsRevision = 0
    @Published private(set) var runtimeSettingsPending: Set<RuntimeKind> = []
    @Published private(set) var configuredRuntimeProfiles: [String: String] = [:]
    @Published var workspacePath: String = UserDefaults.standard.string(forKey: "workspacePath") ?? AppPaths.workspace.path
    var togglePanel: (() -> Void)?
    var dismissPanel: (() -> Void)?
    var activatePanel: (() -> Void)?
    var openFullSession: (() -> Void)?
    var dismissStage: (() -> Void)?
    var requestOpenPanel: (() -> Void)?
    var terminateApplication: (() -> Void)?
    /// Tests inject a choice without presenting native UI.
    var activeOperationDecision: ((DeferredOperation) -> ActiveOperationChoice)?
    var modelChangeDecision: ((String) -> Bool)?
    var fullAccessDecision: ((String) -> Bool)?
    var startFreshDecision: ((String) -> Bool)?
    var rewindDecision: ((String, Bool) -> RewindChoice)?
    var snapShotCapture: ((SnapShotSource, URL) async throws -> URL)?

    let client: any RuntimeTransport
    private var persistTask: Task<Void, Never>?
    private var saveDeadline: ContinuousClock.Instant?
    private var changeRevisions: [String: UUID] = [:]
    private var changeTasks: [String: Task<Void, Never>] = [:]
    /// Each session's assistant message that opened its current native turn.
    private var nativeTurnStarts: [String: String] = [:]
    private var connecting = false
    private var connectGeneration = UUID()
    var lastCompletion: [String: Date] = [:]
    /// This turn's latest runtime notice per session: a failed turn's reason
    /// when its terminal event carries none (Codex, ACP).
    private var turnNotices: [String: String] = [:]
    private var notchSessionVisible = false
    private var fullSessionVisible = false
    private var fullConversationVisible = true
    let storageURL: URL
    private let playsSounds: Bool
    let preferences: UserDefaults
    private var persistenceBlocked = false
    private lazy var registry = RegistryWriter(url: storageURL)
    private var deferredOperationTask: Task<Void, Never>?
    private var executingOperation = false
    private var showingOperationAlert = false
    private var submittingSessionID: String?
    /// Delegation sends to sessions other than the composer's.
    var backgroundSubmissions: Set<String> = []
    var backgroundSendErrors: [String: String] = [:]
    /// Keyed agent sends under way, so a concurrent retry sends nothing new.
    var sendsInFlight: Set<String> = []
    func isSubmitting(_ id: String) -> Bool { submittingSessionID == id || backgroundSubmissions.contains(id) }
    @Published var delegationEnabled = true {
        didSet { preferences.set(delegationEnabled, forKey: "delegation.enabled") }
    }
    let delegationServer = DelegationServer()
    /// MCP clients outside the app (Settings → Let other apps use your sessions), off by default.
    @Published var outsideClientsEnabled = false {
        didSet { preferences.set(outsideClientsEnabled, forKey: OutsideClients.enabledKey); outsideClientsChanged() }
    }
    @Published var outsideClients: [OutsideClient] = []
    /// The loopback endpoint outside clients use, while they are allowed.
    @Published var outsideURL: URL?
    /// A token just created, shown once until the user dismisses it; never saved.
    @Published var revealedOutsideToken: RevealedOutsideToken?
    /// Sessions blocked on a delegation wait, counted per open wait.
    @Published var delegationWaits: [String: Int] = [:]
    /// Sessions being waited on; their questions reach the waiter, not a notice.
    var delegationWaitTargets: [String: Int] = [:]
    /// Wakes (by child) and queued messages (by ID) whose send failed this run; retried after a restart.
    var failedDeliveries: Set<String> = []
    /// Parents whose running turn refused a steered wake; theirs wait for the turn to end.
    var steerRefused: Set<String> = []
    /// Child creations in flight by task ID, so a retry joins the first call.
    var delegationCreations: [String: (parentID: String, task: Task<String, Error>)] = [:]
    /// What a connected installation reported about hosting delegation (OpenCode 1.x cannot).
    var delegationHosting: [RuntimeRoute: Bool] = [:]
    var unfinishedParents: Set<String> = []
    /// Sessions whose adapter was sent a mode; Inherit then asks it to restore once.
    var permissionOverrides: Set<String> = []
    var unfinishedChildren: [String: Set<String>] = [:]
    /// Views re-evaluate on every publication of the model; derive glance
    /// text only when sessions or requests actually change.
    private var glanceCache: [GlanceEntry]?
    private var liveCache: LiveActivity??
    /// `noticedSessions`, the indicators and the mood, which the host's 60 Hz tick and several views read.
    var noticedCache: [CompanionSession]?
    private var indicatorCache: [SessionIndicator]?
    private var moodCache: CompanionMood?

    var current: CompanionSession? { sessions.first { $0.id == currentID } }
    func fileDropSession(_ id: String) -> CompanionSession? {
        sessions.first { $0.id == id && !$0.isArchived }
    }
    var currentRequest: PendingRequest? { requests.first { $0.sessionID == current?.runtimeID } }
    var currentWorkspacePath: String { current?.workspacePath ?? workspacePath }
    var currentFailedAgent: ChildAgent? { current?.failedCurrentAgents.first }
    var hasActiveWork: Bool {
        // A detached historical input remains protected from retry, but there
        // is no owned frontend to interrupt. Live uncertain sends still count.
        submitting || !backgroundSubmissions.isEmpty || !delegationCreations.isEmpty
            || sessions.contains { $0.isBusy || ($0.pendingSubmission != nil && $0.runtimeID != nil) } || !unfinishedParents.isEmpty
            || unfinishedChildren.values.contains(where: { !$0.isEmpty })
            || sessions.contains { $0.runtime.isSupported && $0.pendingSubmission == nil && $0.queuedSends.contains { $0.waitsForIdle && isDeliverable($0) } }
    }
    var visibleSessions: [CompanionSession] {
        let query = sessionSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        return topLevelSessions.filter { session in
            let matchesFilter: Bool
            switch sessionFilter {
            // A search covers every session, archived ones included.
            case .all: matchesFilter = !query.isEmpty || !(session.isArchived || session.snoozedUntil != nil || isAutoArchived(session, now: now))
            case .needsYou: matchesFilter = session.displayState == .waiting || session.hasUnreadFailure
            case .unread: matchesFilter = session.hasUnreadResult && !session.isBusy
            case .archived: matchesFilter = session.isArchived || isAutoArchived(session, now: now)
            case .snoozed: matchesFilter = session.snoozedUntil != nil
            }
            return matchesFilter && (query.isEmpty || session.matches(query))
        }
    }
    /// Archived by hand or by the auto-archive setting: what the Archived chip lists.
    var archivedCount: Int {
        let now = Date()
        return topLevelSessions.filter { $0.isArchived || isAutoArchived($0, now: now) }.count
    }
    /// Dormant sessions leave the default list; the selection and live work stay.
    func isAutoArchived(_ session: CompanionSession, now: Date = Date()) -> Bool {
        session.id != currentID && !isSubmitting(session.id) && !unfinishedParents.contains(session.id)
            && (unfinishedChildren[session.id]?.isEmpty ?? true) && session.isDormant(after: autoArchiveAfter.interval, now: now)
    }
    /// A session's project is its working folder (for a worktree session, the folder it branched from);
    /// drafts without one use the default.
    func projectPath(of session: CompanionSession) -> String {
        URL(fileURLWithPath: session.worktree?.project ?? session.workspacePath ?? workspacePath).standardizedFileURL.path
    }
    /// Visible sessions grouped by project, both in the stable session order;
    /// the default list puts pinned sessions in their own group first.
    var visibleProjects: [SessionProject] {
        let pinsGrouped = sessionFilter == .all && sessionSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var projects: [SessionProject] = []
        for session in visibleSessions {
            if pinsGrouped && session.isPinned {
                if projects.first?.pinned == true { projects[0].sessions.append(session) }
                else { projects.insert(SessionProject(path: "", sessions: [session], pinned: true), at: 0) }
                continue
            }
            let path = projectPath(of: session)
            if let index = projects.firstIndex(where: { $0.path == path }) { projects[index].sessions.append(session) }
            else { projects.append(SessionProject(path: path, sessions: [session])) }
        }
        return projects
    }
    /// The session at a place in Your sessions, counted from 1: what ⌘1 to ⌘9 open.
    func listedSession(_ number: Int) -> CompanionSession? {
        let listed = visibleProjects.flatMap(\.sessions)
        return listed.indices.contains(number - 1) ? listed[number - 1] : nil
    }
    var draft: String {
        get { current?.draft ?? "" }
        set { mutateCurrent { $0.draft = newValue }; scheduleSave() }
    }
    /// App-owned children appear only inside their parent, never as rows or indicators of their own.
    var topLevelSessions: [CompanionSession] { sessions.filter { $0.parentSessionID == nil } }
    var activeCount: Int { sessions.lazy.filter { $0.parentSessionID == nil && $0.isBusy }.count }
    var collapsedStatus: CollapsedStatus { CollapsedStatus.resolve(sessions: noticedSessions) }
    var sessionIndicators: [SessionIndicator] {
        if let indicatorCache { return indicatorCache }
        let indicators = SessionIndicator.resolve(sessions: noticedSessions)
        indicatorCache = indicators
        return indicators
    }
    var unreadResultCount: Int { noticedSessions.filter { $0.hasUnreadResult && !$0.isBusy }.count }
    var glanceEntries: [GlanceEntry] {
        if let glanceCache { return glanceCache }
        // shortcut: cached until sessions change, so a session turning dormant meanwhile stays until then.
        let entries = SessionDigest.entries(sessions: noticedSessions.filter { !isAutoArchived($0) }, requests: requests)
        glanceCache = entries
        return entries
    }
    var glanceSummary: GlanceSummary { GlanceSummary(sessions: noticedSessions) }
    /// The working and waiting sessions' glyphs, when the setting allows it.
    var liveActivity: LiveActivity? {
        guard liveActivityEnabled else { return nil }
        if let liveCache { return liveCache }
        let activity = LiveActivity.resolve(sessions: topLevelSessions)
        liveCache = .some(activity)
        return activity
    }
    /// Resting dots: sessions shown in the live activity have none of their own.
    var restingIndicators: [SessionIndicator] {
        guard let geometry, geometry.showsLiveActivity else { return sessionIndicators }
        return sessionIndicators.filter { !geometry.liveSessionIDs.contains($0.id) }
    }
    var overallState: WorkState {
        if !requests.isEmpty { return .waiting }
        if activeCount > 0 { return .working }
        return current?.displayState ?? .idle
    }
    /// What the eyes show when nothing is announced and they are not dozing.
    var companionMood: CompanionMood {
        if let moodCache { return moodCache }
        let mood = CompanionMood.resolve(overall: overallState, current: current)
        moodCache = mood
        return mood
    }

    init(storageURL: URL = AppPaths.sessions, playsSounds: Bool = true, client: (any RuntimeTransport)? = nil,
         preferences: UserDefaults = .standard) {
        self.client = client ?? RuntimeRouter()
        self.storageURL = storageURL
        self.playsSounds = playsSounds
        self.preferences = preferences
        let savedUpdateStyle = preferences.string(forKey: NotchUpdateStyle.key)
        updateStyle = NotchUpdateStyle(rawValue: savedUpdateStyle ?? "") ?? (savedUpdateStyle == "shoulder" ? .compact : .popup)
        autoArchiveAfter = SessionAutoArchive(rawValue: preferences.string(forKey: SessionAutoArchive.key) ?? "") ?? .halfDay
        removeWorktrees = WorktreeCleanup(rawValue: preferences.string(forKey: WorktreeCleanup.key) ?? "") ?? .archived
        companionAppearance = CompanionAppearance(rawValue: preferences.string(forKey: CompanionAppearance.key) ?? "")
            ?? (updateStyle == .compact ? .eyes : .mascot)
        mascotCharacter = MascotCharacter(rawValue: preferences.string(forKey: MascotCharacter.key) ?? "") ?? .mote
        // Freeze the former combined choice before either independent setting changes.
        preferences.set(companionAppearance.rawValue, forKey: CompanionAppearance.key)
        preferences.set(updateStyle.rawValue, forKey: NotchUpdateStyle.key)
        configuredRuntimeProfiles = preferences.dictionary(forKey: "runtime.configuredProfiles") as? [String: String] ?? [:]
        defaultRuntime = RuntimeKind(rawValue: preferences.string(forKey: "runtime.default") ?? "hermes") ?? .hermes
        startingModels = preferences.data(forKey: Self.startingModelsKey).flatMap { try? JSONDecoder().decode([String: RuntimeModelChoice].self, from: $0) } ?? [:]
        showModelPicker = preferences.object(forKey: "notch.showModelPicker") as? Bool ?? true
        showContextUsage = preferences.object(forKey: "notch.showContextUsage") as? Bool ?? true
        showPermissionModes = preferences.bool(forKey: "notch.showPermissionModes")
        showUsage = preferences.bool(forKey: "notch.showUsage")
        resumeAutomatically = preferences.bool(forKey: Self.resumeAutomaticallyKey)
        keepAwake = preferences.object(forKey: Self.keepAwakeKey) as? Bool ?? true
        showSnapShot = preferences.bool(forKey: "notch.showSnapShot")
        showDictation = preferences.object(forKey: "notch.showDictation") as? Bool ?? true
        dictationLanguage = preferences.string(forKey: Dictation.languageKey)
        dictationEngine = DictationEngine(rawValue: preferences.string(forKey: DictationEngine.key) ?? "") ?? .system
        dictation.$sessionID.assign(to: &$dictatingSessionID)
        openShortcut = ShortcutAction.openPanel.load(preferences)
        dictateShortcut = ShortcutAction.dictate.load(preferences)
        askShortcut = ShortcutAction.ask.load(preferences)
        rateLimits = preferences.data(forKey: "usage.rateLimits").flatMap { try? JSONDecoder().decode([String: [RuntimeRateLimit]].self, from: $0) } ?? [:]
        try? AppPaths.prepare()
        let loaded = registry.load()
        if let loaded {
            let saved = loaded.sessions
            let backup = storageURL.appendingPathExtension("before-runtimes")
            if let data = loaded.legacy, !FileManager.default.fileExists(atPath: backup.path) {
                do { try data.write(to: backup, options: .withoutOverwriting); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path) }
                catch { persistenceBlocked = true; errorMessage = "Could not back up existing history: \(error.localizedDescription)" }
            }
            sessions = saved.map { session in
                var copy = session
                copy.runtimeID = nil
                // A Resume at reset is still sent at launch once due.
                for index in copy.queuedSends.indices where copy.queuedSends[index].isUserMessage && copy.queuedSends[index].resumesTurnID == nil {
                    copy.queuedSends[index].paused = true
                }
                if copy.pendingSubmission == nil {
                    if copy.queuedSends.contains(where: { $0.id == copy.stagedSubmission?.message.id }) { copy.stagedSubmission = nil }
                    else { copy.restoreStagedSubmission() }
                }
                copy.pauseGoalForLaunch()
                // Delivered before the quit, or an unconfirmed send whose staged copy holds its text for Check last send.
                // Without staged text (an agent's message, a notice, an older registry's entry) it waits for Check last send.
                copy.queuedSends.removeAll { queued in
                    session.pendingSubmission?.id == queued.id
                        ? session.stagedSubmission?.message.id == queued.id && session.stagedSubmission?.draft != nil
                        : session.messages.contains { $0.id == queued.id }
                }
                if copy.runtime == .opencode, !["opencode-http-v1", "opencode-http-v2"].contains(copy.runtimeInfo?.nativeInterface ?? ""),
                   copy.isBusy, copy.nativeActivityUnverified == nil {
                    copy.nativeActivityUnverified = "OpenCode was active when this frontend ended. Its ACP interface cannot verify background child completion. Continue the exact session in native OpenCode."
                }
                copy.messages.removeAll { $0.role == "assistant" && $0.questions == nil && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                if copy.isBusy { copy.state = .interrupted }
                for index in copy.tools.indices where [.working, .waiting].contains(copy.tools[index].state) { copy.tools[index].state = .interrupted }
                for index in copy.agents.indices where [.working, .waiting].contains(copy.agents[index].state) { copy.agents[index].state = .interrupted }
                // A turn the quit cut short, or an older save's last one, keeps how it ended.
                copy.recordUnreportedOutcome()
                return copy
            }
            // Restoring can turn a busy snoozed session into an unconfirmed send or unverified work.
            wakeSessionsThatNeedYou(since: saved)
            if !loaded.unreadable.isEmpty {
                errorMessage = "\(loaded.unreadable.count) saved \(loaded.unreadable.count == 1 ? "session" : "sessions") could not be read. The files were left untouched in \(RegistryWriter.folder(for: storageURL).path)."
            }
        }
        if let refusal = loaded?.refusal {
            // Shown, but never saved over what the other copy keeps.
            persistenceBlocked = true
            errorMessage = refusal.localizedDescription
        } else if loaded == nil, FileManager.default.fileExists(atPath: storageURL.path) {
            persistenceBlocked = true
            errorMessage = "Existing session history could not be read. It has been left untouched; restore it before starting new work."
        }
        // Upgrade existing successful companion sessions without launching any
        // native runtime or treating an installation alone as configured.
        if preferences.object(forKey: "runtime.configuredProfiles") == nil {
            for session in sessions where !session.isLegacyPrivate && session.runtime.isSupported
                && session.storedID != nil && session.pendingSubmission == nil
                && session.messages.contains(where: { $0.role == "assistant" && !$0.text.isEmpty }) {
                let profile = RuntimeRoute.defaultProfile(session.runtime, defaults: preferences)
                if session.route.profileID == profile { configuredRuntimeProfiles[session.runtime.rawValue] = profile }
            }
            preferences.set(configuredRuntimeProfiles, forKey: "runtime.configuredProfiles")
        }
        wakeDueSessions()
        resumeTimerNeedsUpdate()
        currentID = sessions.first(where: { !$0.isArchived && $0.snoozedUntil == nil && $0.parentSessionID == nil })?.id ?? topLevelSessions.first?.id ?? sessions.first?.id
        if sessions.isEmpty { var session = CompanionSession(); session.runtime = newDraftRuntime; session.profileID = RuntimeRoute.defaultProfile(session.runtime, defaults: preferences); applyNativeWorkspace(to: &session); applyStartingModel(to: &session); sessions = [session]; currentID = session.id }
        delegationEnabled = preferences.object(forKey: "delegation.enabled") as? Bool ?? true
        configureDelegation()
        loadOutsideClients()
        startWorktreeCleanup()
        loadScheduledTasks()
        startAutomations()
        self.client.onEvent = { [weak self] name, payload in self?.receive(name, payload: payload) }
        self.client.onConnectionChange = { [weak self] connected, message in
            guard let self else { return }
            if self.client is RuntimeRouter {
                self.refreshConnection()
            } else {
                self.connection = connected
                self.connectionMessage = connected ? "Runtime connected" : (message ?? "Runtime disconnected")
            }
            if !connected {
                self.unfinishedParents.removeAll()
                self.unfinishedChildren.removeAll()
                for session in self.sessions { self.delegationServer.revoke(sessionID: session.id) }
                for index in self.sessions.indices {
                    self.sessions[index].runtimeID = nil
                    if self.sessions[index].isBusy { self.sessions[index].state = .interrupted; self.sessions[index].recordUnreportedOutcome() }
                    for child in self.sessions[index].agents.indices where [.working, .waiting].contains(self.sessions[index].agents[child].state) { self.sessions[index].agents[child].state = .interrupted }
                    for tool in self.sessions[index].tools.indices where [.working, .waiting].contains(self.sessions[index].tools[tool].state) { self.sessions[index].tools[tool].state = .interrupted }
                }
                self.requests.removeAll()
                self.syncDelegatedChildren()
                self.scheduleSave()
                self.scheduleDeferredOperationIfIdle()
            }
        }
        // Off the main thread, so the first save after launch need not write every session a quit left open.
        if loaded != nil { saveLater() }
    }

    func connectionStatus(for runtime: RuntimeKind) -> (connected: Bool, message: String) {
        if let router = client as? RuntimeRouter { return router.status(RuntimeRoute(runtime: runtime, profileID: RuntimeRoute.defaultProfile(runtime, defaults: preferences))) }
        return (connection, connectionMessage)
    }

    var readyRuntimes: [RuntimeKind] {
        RuntimeKind.allCases.filter {
            // Resolving a profile reads the environment and the real path, so only for a configured harness.
            guard !runtimeSettingsPending.contains($0), let configured = configuredRuntimeProfiles[$0.rawValue] else { return false }
            return configured == RuntimeRoute.defaultProfile($0, defaults: preferences)
        }
    }

    /// What the session's harness last reported, else what it reported for another session in the same profile and folder.
    func composerCommands(for session: CompanionSession?) -> [RuntimeCommand] {
        guard let session else { return [] }
        return commandCatalogs[Self.commandCatalogKey(session, own: true)] ?? commandCatalogs[Self.commandCatalogKey(session, own: false)] ?? []
    }

    static func commandCatalogKey(_ session: CompanionSession, own: Bool) -> String {
        (own ? session.id + "|" : "") + session.route.eventKey + "|" + (session.workspacePath ?? "")
    }

    var currentDraftNeedsSetup: Bool {
        current.map { canChangeRuntime($0.id) && !readyRuntimes.contains($0.runtime) } ?? true
    }

    var newDraftRuntime: RuntimeKind {
        let ready = readyRuntimes
        return ready.contains(defaultRuntime) ? defaultRuntime : ready.first ?? defaultRuntime
    }

    /// The harness a new draft would use, or nil when none is set up yet.
    var newSessionRuntimeTitle: String? {
        let ready = readyRuntimes
        return ready.isEmpty ? nil : (ready.contains(defaultRuntime) ? defaultRuntime : ready[0]).title
    }

    private func setRuntimeReady(_ runtime: RuntimeKind, ready: Bool) {
        let profile = RuntimeRoute.defaultProfile(runtime, defaults: preferences)
        guard ready ? configuredRuntimeProfiles[runtime.rawValue] != profile : configuredRuntimeProfiles[runtime.rawValue] != nil else { return }
        if ready { configuredRuntimeProfiles[runtime.rawValue] = profile }
        else { configuredRuntimeProfiles.removeValue(forKey: runtime.rawValue) }
        preferences.set(configuredRuntimeProfiles, forKey: "runtime.configuredProfiles")
    }

    func chooseReadyRuntime(_ runtime: RuntimeKind, for id: String) {
        guard readyRuntimes.contains(runtime) else { return }
        setRuntime(runtime, for: id)
    }

    var canAttemptSend: Bool { current?.runtime.isSupported == true && (client is RuntimeRouter || connection) }

    func isProjectTrusted(_ session: CompanionSession) -> Bool {
        !session.runtime.requiresProjectTrust || session.trustedProjectPath == URL(fileURLWithPath: session.workspacePath ?? workspacePath)
            .standardizedFileURL.resolvingSymlinksInPath().path
    }

    func trustProjectAndSend() async {
        guard let id = projectTrustSessionID, id == currentID, let session = current else { return }
        update(id) { $0.trustedProjectPath = URL(fileURLWithPath: session.workspacePath ?? workspacePath).standardizedFileURL.resolvingSymlinksInPath().path }
        projectTrustSessionID = nil
        guard save() else { return }
        await send()
    }

    func connectRuntime(_ runtime: RuntimeKind) async {
        guard runtime.isSupported else { return }
        let generation = connectGeneration
        let revision = runtimeSettingsRevision
        do {
            if let router = client as? RuntimeRouter {
                try await router.connect(RuntimeRoute(runtime: runtime, profileID: RuntimeRoute.defaultProfile(runtime, defaults: preferences)))
            } else { await connect() }
            guard generation == connectGeneration, revision == runtimeSettingsRevision else { return }
            setRuntimeReady(runtime, ready: connectionStatus(for: runtime).connected)
            if let current, canChangeRuntime(current.id), !readyRuntimes.contains(current.runtime) {
                chooseReadyRuntime(runtime, for: current.id)
            }
            errorMessage = nil
        } catch {
            guard generation == connectGeneration, revision == runtimeSettingsRevision else { return }
            setRuntimeReady(runtime, ready: false)
            errorMessage = error.localizedDescription
        }
        refreshConnection()
    }

    func modelCatalogKey(for session: CompanionSession) -> ModelCatalogKey {
        ModelCatalogKey(route: session.route, cwd: session.workspacePath ?? workspacePath)
    }

    /// `refresh` makes the harness ask its providers again; `reread` only reads the list it has by now.
    func loadModels(for key: ModelCatalogKey, refresh: Bool = false, reread: Bool = false) async {
        // Runs for a catalog already read too: a draft may have just moved to this folder.
        defer { for session in sessions where session.messages.isEmpty && modelCatalogKey(for: session) == key { followStartingModel(session.id) } }
        guard !key.route.legacy, !loadingModelCatalogs.contains(key), refresh || reread || modelCatalogs[key] == nil else { return }
        guard key.route.runtime.capabilities.modelSelection else {
            modelCatalogErrors[key] = "\(key.route.title) does not expose a native model chooser here. Its configured default is used."
            return
        }
        let trusted = sessions.contains { $0.route == key.route && modelCatalogKey(for: $0) == key && isProjectTrusted($0) }
        // Claude reads its catalog without loading an untrusted project's resources.
        guard !key.route.runtime.requiresProjectTrust || trusted || key.route.runtime == .claude else {
            modelCatalogErrors[key] = "Send a message and review project trust before loading this project's native hooks and models."
            return
        }
        loadingModelCatalogs.insert(key)
        modelCatalogErrors[key] = nil
        let generation = connectGeneration
        defer { if connectGeneration == generation { loadingModelCatalogs.remove(key) } }
        do {
            let result = try await client.request("runtime.models", params: ["runtime": key.route.runtime.rawValue,
                "profile_id": key.route.profileID, "cwd": key.cwd, "project_trusted": trusted, "refresh": refresh])
            guard connectGeneration == generation else { return }
            guard let catalog = result["catalog"] as? RuntimeModelCatalog else { throw AppError("This runtime did not report its models.") }
            modelCatalogs[key] = catalog
            if let hosts = result["hosts_delegation"] as? Bool { delegationHosting[key.route] = hosts }
        } catch {
            // A quiet reread that fails leaves the list that is already there.
            if connectGeneration == generation, refresh || modelCatalogs[key] == nil { modelCatalogErrors[key] = "Models unavailable. \(error.localizedDescription)" }
        }
    }

    func canChangeModel(_ id: String) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }) else { return false }
        return session.capabilities.modelSelection && isSettled(session)
    }

    /// Per-session choices wait for the parent, its children and any unresolved send.
    func isSettled(_ session: CompanionSession) -> Bool {
        !session.isLegacyPrivate && !session.isBusy && session.pendingSubmission == nil && !isSubmitting(session.id)
            && !unfinishedParents.contains(session.id) && (unfinishedChildren[session.id]?.isEmpty ?? true)
    }

    func canChangePermissionMode(_ id: String) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }) else { return false }
        return !session.capabilities.supportedPermissionModes.isEmpty && isSettled(session)
    }

    /// The modes usable with this model. Only Auto depends on one: Claude Code reports which, so an unread catalog offers none.
    func permissionModes(_ capabilities: RuntimeCapabilities, model: RuntimeModelChoice?, in catalog: RuntimeModelCatalog?) -> [PermissionMode] {
        let option = (model ?? catalog?.defaultModel).flatMap { catalog?.option(for: $0) }
        return capabilities.supportedPermissionModes.filter { $0 != .auto || option?.offersAuto == true }
    }
    func permissionModes(for session: CompanionSession) -> [PermissionMode] {
        let running = session.runtimeInfo?.model.map { RuntimeModelChoice(model: $0, provider: session.runtimeInfo?.provider) }
        return permissionModes(session.capabilities, model: session.modelOverride ?? running, in: modelCatalogs[modelCatalogKey(for: session)])
    }

    /// Nil returns to Inherit. Full access asks once per session.
    func setPermissionMode(_ mode: PermissionMode?, for id: String) {
        guard canChangePermissionMode(id), let session = sessions.first(where: { $0.id == id }),
              mode.map(permissionModes(for: session).contains) ?? true else { return }
        if mode == .fullAccess, !session.fullAccessConfirmed {
            let message = "\(session.runtime.title) will edit files and run commands in this session without asking you first. It applies to the next message you send here."
            let confirmed: Bool
            if let fullAccessDecision { confirmed = fullAccessDecision(message) }
            else {
                let alert = NSAlert()
                alert.messageText = "Give this session full access?"
                alert.informativeText = message
                alert.addButton(withTitle: "Allow Full Access")
                alert.addButton(withTitle: "Cancel")
                alert.buttons.last?.keyEquivalent = "\u{1b}"
                confirmed = alert.runAboveNotch() == .alertFirstButtonReturn
            }
            guard confirmed else { return }
        }
        update(id) { target in
            if mode == .plan, target.permissionMode != .plan {
                target.prePlanPermissionMode = target.permissionMode
                // The turn before Plan was chosen made no plan to implement, unless it ran in Plan itself.
                let latest = target.messages.last { $0.role == "user" && SessionHistory.isVisibleConversation($0) }
                if latest.map({ ($0.turnID ?? $0.id) != target.planTurnID }) ?? true { target.planReadyDismissedTurnID = latest?.id }
            }
            target.permissionMode = mode
            if mode == .fullAccess { target.fullAccessConfirmed = true }
        }
        save()
    }

    private static let startingModelsKey = "runtime.startingModels"

    func startingModel(_ route: RuntimeRoute) -> RuntimeModelChoice? { startingModels[route.eventKey] }

    /// Drafts nothing was sent in follow it, unless a model was chosen in them.
    func setStartingModel(_ choice: RuntimeModelChoice?, for route: RuntimeRoute) {
        guard startingModel(route) != choice else { return }
        startingModels[route.eventKey] = choice
        for session in sessions where session.route == route { followStartingModel(session.id) }
        save()
    }

    /// What a session of this route starts with in this folder: the choice above, less a model or effort that this
    /// project's own catalog does not offer; whole while that is unread. Projects can configure different
    /// providers, so no other catalog counts.
    func initialModel(_ key: ModelCatalogKey) -> RuntimeModelChoice? {
        guard var choice = startingModel(key.route) else { return nil }
        guard let catalog = modelCatalogs[key], !catalog.models.isEmpty, !catalog.contains(choice) else { return choice }
        choice.reasoningEffort = nil
        return catalog.contains(choice) ? choice : nil
    }

    func applyStartingModel(to session: inout CompanionSession) {
        session.followsStartingModel = true
        session.modelOverride = initialModel(modelCatalogKey(for: session))
    }

    /// Brings an untouched draft up to date with the starting model and its project's catalog.
    private func followStartingModel(_ id: String) {
        guard let session = sessions.first(where: { $0.id == id }), session.takesStartingModel, canChangeRuntime(id) else { return }
        var updated = session
        applyStartingModel(to: &updated)
        if updated.modelOverride != session.modelOverride { update(id) { applyStartingModel(to: &$0) } }
    }

    /// The model a first message goes out with. One that follows the starting model takes it as its final folder
    /// offers it, also where an earlier folder did not. That catalog is read now if nothing has yet: a scheduled
    /// or delegated session has no picker that would have, nor does a hidden one.
    private func modelForSend(_ session: CompanionSession) async -> RuntimeModelChoice? {
        guard session.takesStartingModel, startingModel(session.route) != nil, session.messages.isEmpty, !session.nativeSubmissionAttempted else { return session.modelOverride }
        // The folder may have become a new worktree since this send began.
        let key = modelCatalogKey(for: sessions.first { $0.id == session.id } ?? session)
        while loadingModelCatalogs.contains(key) { try? await Task.sleep(for: .milliseconds(50)); if Task.isCancelled { break } }
        await loadModels(for: key)
        let choice = initialModel(key)
        if choice != session.modelOverride { update(session.id) { $0.modelOverride = choice } }
        return choice
    }

    func setModel(_ choice: RuntimeModelChoice?, for id: String) {
        guard canChangeModel(id), let session = sessions.first(where: { $0.id == id }) else { return }
        if let choice {
            let catalog = modelCatalogs[modelCatalogKey(for: session)]
            guard catalog?.contains(choice) == true else { return }
        } else if session.storedID != nil { return }
        update(id) { $0.modelOverride = choice; $0.followsStartingModel = false }
        save()
    }

    private func applyModel(_ choice: RuntimeModelChoice, sessionID: String) async throws {
        var params: [String: Any] = ["session_id": sessionID, "model": choice.model]
        if let provider = choice.provider { params["provider"] = provider }
        if let effort = choice.reasoningEffort { params["reasoning_effort"] = effort }
        if let ultracode = choice.ultracode { params["ultracode"] = ultracode }
        let result = try await client.request("session.model.set", params: params)
        if result["confirm_required"] as? Bool == true {
            let message = result["confirm_message"] as? String ?? result["warning"] as? String ?? "Hermes requires confirmation to use this model."
            let confirmed: Bool
            if let modelChangeDecision { confirmed = modelChangeDecision(message) }
            else {
                let alert = NSAlert()
                alert.messageText = "Use \(choice.model)?"
                alert.informativeText = message
                alert.addButton(withTitle: "Use Model and Send")
                alert.addButton(withTitle: "Cancel")
                alert.buttons.last?.keyEquivalent = "\u{1b}"
                confirmed = alert.runAboveNotch() == .alertFirstButtonReturn
            }
            guard confirmed else { throw ModelChangeCancelled() }
            params["confirmed"] = true
            let confirmedResult = try await client.request("session.model.set", params: params)
            guard confirmedResult["confirm_required"] as? Bool != true else { throw AppError("Hermes did not confirm the model change. Your message was not sent.") }
        }
    }

    /// Usage for ready runtimes that report limits. An explicit request: it may
    /// start Codex's app-server, but never a session or prompt.
    func refreshRateLimits(_ only: RuntimeKind? = nil) async {
        guard !refreshingRateLimits else { return }
        refreshingRateLimits = true
        defer { refreshingRateLimits = false }
        for runtime in readyRuntimes where runtime.capabilities.rateLimits == true && (only == nil || runtime == only) {
            do {
                let result = try await client.request("runtime.rateLimits", params: ["runtime": runtime.rawValue,
                    "profile_id": RuntimeRoute.defaultProfile(runtime, defaults: preferences)])
                rateLimitErrors[runtime.rawValue] = nil
                if let limits = result["limits"] as? [RuntimeRateLimit] { storeRateLimits(limits, runtime: runtime.rawValue) }
            } catch { rateLimitErrors[runtime.rawValue] = error.localizedDescription }
        }
    }

    /// Updates can carry one bucket; replace matching windows and keep the rest.
    private func storeRateLimits(_ limits: [RuntimeRateLimit], runtime: String) {
        guard !limits.isEmpty else { return }
        var merged = rateLimits[runtime] ?? []
        for limit in limits {
            if let index = merged.firstIndex(where: { $0.id == limit.id }) { merged[index] = limit } else { merged.append(limit) }
        }
        rateLimits[runtime] = merged
    }

    private func refreshConnection() {
        guard let router = client as? RuntimeRouter else { return }
        let status = router.status(current?.route ?? RuntimeRoute(runtime: defaultRuntime))
        connection = status.connected
        connectionMessage = status.message
    }

    func connect() async {
        guard !connecting else { return }
        connecting = true
        let generation = connectGeneration
        connectionMessage = "Connects when you send a message."
        defer { if connectGeneration == generation { connecting = false; refreshConnection() } }
        do {
            try await client.connect()
            guard connectGeneration == generation else { return }
            if !(client is RuntimeRouter) { connection = true; connectionMessage = "Runtime connected" }
        } catch { if connectGeneration == generation { connectionMessage = error.localizedDescription } }
    }

    func reconnect() async {
        await requestOperation(.reconnect)
    }

    func requestQuit() async { await requestOperation(.quit) }
    /// An idle app quits at once: answering "cancel" first, as active work must, can call off a logout or restart.
    func terminationReply() -> NSApplication.TerminateReply {
        guard hasActiveWork else { return .terminateNow }
        Task { await requestQuit() }
        return .terminateCancel
    }

    func cancelDeferredOperation() {
        deferredOperationTask?.cancel()
        deferredOperationTask = nil
        deferredOperation = nil
    }

    private func requestOperation(_ operation: DeferredOperation) async {
        guard !executingOperation, !showingOperationAlert else { return }
        guard hasActiveWork else { await performOperation(operation); return }
        showingOperationAlert = true
        let choice = activeOperationDecision?(operation) ?? presentActiveWorkAlert(operation)
        showingOperationAlert = false
        switch choice {
        case .whenFinished:
            cancelDeferredOperation()
            deferredOperation = operation
            scheduleDeferredOperationIfIdle()
        case .stopNow: await performOperation(operation)
        case .cancel: break
        }
    }

    private func presentActiveWorkAlert(_ operation: DeferredOperation) -> ActiveOperationChoice {
        let alert = NSAlert()
        alert.messageText = "Your agents are still working"
        alert.informativeText = "\(operation.title) stops this app's active sessions and delegated agents. You can wait for all work to finish or stop it now."
        alert.addButton(withTitle: "When Work Finishes")
        alert.addButton(withTitle: "Stop and \(operation.title)")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        switch alert.runAboveNotch() {
        case .alertFirstButtonReturn: return .whenFinished
        case .alertSecondButtonReturn: return .stopNow
        default: return .cancel
        }
    }

    private func performOperation(_ operation: DeferredOperation) async {
        guard !executingOperation else { return }
        executingOperation = true
        cancelDeferredOperation()
        defer { executingOperation = false }
        switch operation {
        case .reconnect:
            cancelDelegationPreparations()
            connectGeneration = UUID()
            connecting = false
            modelCatalogs.removeAll()
            modelCatalogErrors.removeAll()
            loadingModelCatalogs.removeAll()
            client.disconnect()
            connection = false
            runtimeSettingsPending.removeAll()
            await connect()
            if showModelPicker, let current { await loadModels(for: modelCatalogKey(for: current)) }
        case .quit:
            terminateApplication?()
        }
    }

    func scheduleDeferredOperationIfIdle() {
        deferredOperationTask?.cancel()
        deferredOperationTask = nil
        guard let operation = deferredOperation, !hasActiveWork, !executingOperation else { return }
        // Coalesce the parent's terminal event with immediately following child
        // lifecycle events. Recheck all tracked work before touching the runtime.
        deferredOperationTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, !Task.isCancelled, self.deferredOperation == operation, !self.hasActiveWork else { return }
            self.deferredOperationTask = nil // This task: cancelling it would cancel the operation.
            await self.performOperation(operation)
        }
    }

    func shutdown() {
        cancelDelegationPreparations()
        connectGeneration = UUID(); connecting = false; cancelDeferredOperation()
        changeTasks.values.forEach { $0.cancel() }; changeTasks.removeAll()
        // A hold in progress is dropped, never sent while quitting.
        asking = false
        dictation.cancel()
        releaseKeepAwake()
        persistTask?.cancel(); snoozeTimer?.cancel(); worktreeTimer?.cancel(); resumeTimer?.cancel(); stopAutomations(); save(); client.disconnect(); delegationServer.stop()
    }

    /// `workspace` starts the draft in a project's folder instead of the default.
    func newSession(showPanel: Bool = true, runtime: RuntimeKind? = nil, workspace: String? = nil) async {
        createDraftSession(showPanel: showPanel, runtime: runtime, workspace: workspace)
    }

    private func createDraftSession(showPanel: Bool, runtime: RuntimeKind? = nil, workspace: String? = nil) {
        var session = CompanionSession()
        session.workspacePath = workspace
        session.runtime = runtime ?? newDraftRuntime
        session.profileID = RuntimeRoute.defaultProfile(session.runtime, defaults: preferences)
        applyNativeWorkspace(to: &session)
        applyStartingModel(to: &session)
        sessions.insert(session, at: 0)
        currentID = session.id
        page = .session
        sessionFilter = .all
        sessionSearch = ""
        errorMessage = nil
        projectTrustSessionID = nil
        refreshConnection()
        if showPanel { requestOpenPanel?() }
        save()
    }

    func selectSession(_ id: String) {
        // Opening a session restarts its auto-archive clock; the selection itself never auto-archives.
        update(id) { $0.lastSeenAt = Date() }
        scheduleSave()
        currentID = id; page = .session; errorMessage = nil
        projectTrustSessionID = nil
        refreshConnection()
    }

    /// A glance row or an announced band opens that conversation for input.
    func openSessionFromNotch(_ id: String) {
        guard sessions.contains(where: { $0.id == id }) else { activatePanel?(); return }
        selectSession(id)
        sessionActionsID = nil
        activatePanel?()
    }

    /// The glance's New session opens a ready draft for typing. An untouched
    /// draft is reused, so repeated hovers cannot pile up empty sessions.
    func startSessionFromNotch() {
        if let draft = sessions.first(where: { $0.messages.isEmpty && $0.storedID == nil && $0.runtimeID == nil && !$0.isArchived
            && $0.snoozedUntil == nil && $0.draft.isEmpty && $0.attachments.isEmpty && $0.pendingSubmission == nil && canChangeRuntime($0.id) }) {
            selectSession(draft.id)
            sessionActionsID = nil
        } else {
            createDraftSession(showPanel: false)
        }
        activatePanel?()
    }

    func shortcut(for action: ShortcutAction) -> KeyShortcut? {
        switch action {
        case .openPanel: openShortcut
        case .dictate: dictateShortcut
        case .ask: askShortcut
        }
    }

    func setShortcut(_ shortcut: KeyShortcut?, for action: ShortcutAction) {
        switch action {
        case .openPanel: openShortcut = shortcut
        case .dictate: dictateShortcut = shortcut
        case .ask: askShortcut = shortcut
        }
    }

    /// From Settings or the welcome. Choosing Parakeet is the consent its hint
    /// asks for: fetch it now.
    func chooseDictationEngine(_ engine: DictationEngine) {
        dictationEngine = engine
        if engine == .parakeet { ParakeetModel.shared.download() }
    }

    /// The microphone button: dictates into the current session's draft, or
    /// stops whatever dictation runs.
    func toggleDictation(fromNotch: Bool) {
        if dictation.isActive { dictation.stop(); return }
        guard let currentID else { return }
        startDictation(into: currentID, fromNotch: fromNotch)
    }

    /// The dictation shortcut opens a ready draft and starts listening; pressed
    /// again it stops, leaving the words in the draft to review and send.
    func dictateNewSession() {
        if dictation.isActive { dictation.stop(); return }
        guard Dictation.isAvailable else { return }
        startSessionFromNotch()
        if let currentID { startDictation(into: currentID, fromNotch: true) }
    }

    /// The hold shortcut went down: the notch's island listens for a new
    /// session's prompt. The panel stays closed.
    func beginQuickAsk() {
        guard !asking, !dictation.isActive, Dictation.isAvailable else { return }
        quickAsk = ""
        dictation.deliver = { [weak self] _, text in
            guard let self, self.asking else { return }
            self.quickAsk = Dictation.append(text, to: self.quickAsk ?? "")
        }
        dictation.start(sessionID: Self.quickAskID, engine: dictationEngine, language: dictationLanguage, fromNotch: true)
        asking = true
        Task {
            // Released, failed or stopped from a composer: every ending goes the same way.
            await dictation.finished()
            await finishQuickAsk()
        }
    }

    /// The hold shortcut came back up: the last words are finalized, then sent.
    func endQuickAsk() {
        if asking { dictation.stop() }
    }

    private func finishQuickAsk() async {
        guard asking else { return }
        asking = false
        await sendQuickAsk(quickAsk ?? "", failed: dictation.failure != nil)
    }

    /// Sends what was heard as a new session with the default harness and
    /// folder. Words that cannot be sent open in its draft instead of being lost.
    func sendQuickAsk(_ heard: String, failed: Bool) async {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            // Nothing heard is a tap on the shortcut; a failure opens a draft that says why.
            if failed { startSessionFromNotch() }
            return
        }
        await newSession(showPanel: false)
        guard let id = currentID else { return }
        draft = text
        // A failed run may have lost words, and a harness that is not set up cannot take them.
        if !failed, !currentDraftNeedsSetup { await submit(reply: nil) }
        // Words still in the draft, or a send the runtime never confirmed, open for review. A send
        // accepted without its acknowledgement is running like any other and stays in the background.
        guard let session = sessions.first(where: { $0.id == id }), !session.draft.isEmpty || session.pendingSubmission != nil else { return }
        // Selecting clears the banner; the reason it could not go belongs with the draft.
        let reason = errorMessage
        if currentID != id { selectSession(id); errorMessage = reason }
        activatePanel?()
    }

    private func startDictation(into sessionID: String, fromNotch: Bool) {
        dictation.deliver = { [weak self] id, text in self?.receiveDictation(text, into: id) }
        dictation.start(sessionID: sessionID, engine: dictationEngine, language: dictationLanguage, fromNotch: fromNotch)
    }

    /// Final words join the draft, or wait while an input method composes in
    /// that session's editor so the commit cannot overwrite them.
    func receiveDictation(_ text: String, into id: String) {
        if composingSessionIDs.contains(id) {
            heldDictation[id] = Dictation.append(text, to: heldDictation[id] ?? "")
            return
        }
        update(id) { $0.draft = Dictation.append(text, to: $0.draft) }
        scheduleSave()
    }

    /// Returns once no dictated words wait on an input method in this session.
    func dictationDelivered(to id: String) async {
        for await held in $heldDictation.values where held[id] == nil { return }
    }

    func setComposing(_ composing: Bool, in id: String) {
        if composing { composingSessionIDs.insert(id); return }
        composingSessionIDs.remove(id)
        if let held = heldDictation.removeValue(forKey: id) { receiveDictation(held, into: id) }
    }

    /// The open panel is showing this session's conversation.
    func isReading(_ id: String) -> Bool { expanded && page == .session && currentID == id }

    func openPanelToast() {
        guard let toast = panelToast else { return }
        panelToast = nil
        openSessionFromNotch(toast.sessionID)
    }

    /// Clicking the band while it names a session opens that session.
    func openAnnouncedSession() {
        if let announcement, notchPresentation.announce > 0.5 || notchPresentation.stage > 0.5 {
            clearAnnouncement(announcement.id)
            openSessionFromNotch(announcement.sessionID)
        } else {
            activatePanel?()
        }
    }

    func clearAnnouncement(_ id: UUID) {
        guard announcement?.id == id else { return }
        let welcomePreview = announcement?.sessionID == Self.previewAnnouncementID && page.isWelcome
        announcement = nil
        // The welcome's update preview hands back to the step it came from.
        if welcomePreview { activatePanel?() }
    }

    /// Settings demonstrates the effect on the resting notch: the panel closes
    /// first so the band and its edge light are visible. No session changes.
    func previewStatusEffect(_ kind: NotchAnnouncement.Kind = .finished, title: String = "Status effects preview") {
        guard statusEffects else { return }
        dismissPanel?()
        announcement = NotchAnnouncement(kind: kind, sessionID: Self.previewAnnouncementID, title: title,
                                         detail: "Finished sessions, questions and failures appear here.")
    }
    static let previewAnnouncementID = "notch.preview"
    static let helloAnnouncementID = "notch.hello"
    /// Set once the first launch has welcomed someone (formerly its hello).
    static let welcomeKey = "notch.welcomed"

    /// A new user's first launch opens the welcome in the notch. Anyone with
    /// conversations already knows the way; Settings can replay it.
    func welcomeIfFirstLaunch() {
        guard !preferences.bool(forKey: Self.welcomeKey), announcement == nil, !expanded, !glancing else { return }
        preferences.set(true, forKey: Self.welcomeKey)
        guard sessions.allSatisfy({ $0.messages.isEmpty && $0.storedID == nil }) else { return }
        page = .welcome(step: 0)
        activatePanel?()
    }

    /// The welcome's agent becomes the default and the untouched draft's harness.
    func chooseWelcomeRuntime(_ runtime: RuntimeKind) {
        defaultRuntime = runtime
        if let currentID { setRuntime(runtime, for: currentID) }
    }

    /// Leaving the welcome closes the panel and waves from the band, in the
    /// chosen updates and look, to show where to hover.
    func finishWelcome() {
        page = .session
        dismissPanel?()
        guard statusEffects else { return }
        announcement = Self.helloAnnouncement
    }
    static var helloAnnouncement: NotchAnnouncement {
        NotchAnnouncement(kind: .hello, sessionID: helloAnnouncementID, title: "Hi!", detail: "Hover here to begin")
    }

    /// Offscreen fixtures show a specific announcement without runtime events.
    func setAnnouncementForPreview(_ value: NotchAnnouncement?) { announcement = value }
    /// Fixtures present the listening island without a microphone; nil ends it
    /// the way a release does, leaving its words for the closing island.
    func setAskingForPreview(_ words: String?) { quickAsk = words ?? quickAsk; asking = words != nil }

    /// Snapshots the message with the moment, so the band and stage keep
    /// saying what happened even if the session moves on during the hold.
    func announce(_ kind: NotchAnnouncement.Kind, sessionID: String, failure: String = "") {
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return }
        let detail = SessionDigest.announcementDetail(kind, session: session, requests: requests, failure: failure)
        // macOS notifications follow their own setting, not Status effects.
        if let notice = systemNotice(kind, sessionID: sessionID, detail: detail) { postSystemNotice(notice) }
        guard statusEffects else { return }
        // The same request the detail snapshots: an approval's detail is its command.
        let request = requests.first { $0.sessionID == session.runtimeID }
        announcement = NotchAnnouncement(kind: kind, sessionID: sessionID, title: session.title,
                                         detail: detail,
                                         worked: SessionDigest.turnStart(session).map { Date().timeIntervalSince($0) },
                                         isApproval: kind == .needsInput && session.nativeActivityUnverified == nil
                                            && request?.kind == .approval && !SessionDigest.oneLine(request?.detail ?? "").isEmpty)
    }

    func canChangeRuntime(_ id: String) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }) else { return false }
        return session.storedID == nil && session.runtimeID == nil && session.messages.isEmpty && session.pendingSubmission == nil
            && !session.nativeSubmissionAttempted && !session.isBusy && !session.isLegacyPrivate && !isSubmitting(id)
    }

    func setRuntime(_ runtime: RuntimeKind, for id: String) {
        guard runtime.isSupported, canChangeRuntime(id), sessions.first(where: { $0.id == id })?.runtime != runtime else { return }
        update(id) { $0.runtime = runtime; $0.profileID = RuntimeRoute.defaultProfile(runtime, defaults: preferences); $0.modelOverride = nil; $0.permissionMode = nil; $0.fullAccessConfirmed = false; $0.runtimeInfo = nil; $0.trustedProjectPath = nil; if runtime == .openclaw { $0.worktreeBase = nil }; applyNativeWorkspace(to: &$0); applyStartingModel(to: &$0) }
        projectTrustSessionID = nil
        refreshConnection()
        save()
    }

    /// Explicit copy-forward, never an ID rewrite or database import. The old
    /// conversation remains resumable; context is visibly staged, not sent.
    func continueLegacySession(_ id: String) async {
        guard let original = sessions.first(where: { $0.id == id }), original.isLegacyPrivate,
              !original.isBusy, original.pendingSubmission == nil, !isSubmitting(id),
              !unfinishedParents.contains(id), unfinishedChildren[id]?.isEmpty ?? true else { return }
        do {
            let contextDirectory = storageURL.deletingLastPathComponent().appendingPathComponent("Migration Context", isDirectory: true)
            try FileManager.default.createDirectory(at: contextDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let contextURL = contextDirectory.appendingPathComponent("Hermes conversation \(UUID().uuidString).txt")
            var sections = ["Prior private Hermes conversation: \(original.title)", "Reference context from a separate conversation. Continue only when instructed by the user's new message."]
            sections += original.messages.filter(SessionHistory.isVisibleConversation).map { "\($0.role.uppercased())\n\($0.text)" }
            sections += original.tools.map { "TOOL \($0.name) [\($0.state.rawValue)]\n\($0.detail)\n\($0.output)" }
            sections += original.agents.map { "DELEGATED: \($0.title) [\($0.state.rawValue)]\n\($0.text)" }
            try Data(sections.joined(separator: "\n\n").utf8).write(to: contextURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: contextURL.path)
            var next = CompanionSession()
            next.title = original.title + " · Continued"
            next.runtime = .hermes
            next.profileID = RuntimeRoute.defaultProfile(.hermes)
            next.workspacePath = original.workspacePath
            applyStartingModel(to: &next)
            next.draft = original.draft
            next.attachments = original.attachments + [Attachment(url: contextURL)]
            next.migratedFromSessionID = original.id
            sessions.insert(next, at: 0)
            selectSession(next.id)
            composerFocusRequest += 1
            save()
        } catch { errorMessage = "Could not prepare the conversation context: \(error.localizedDescription)" }
    }

    func renameSession(_ id: String, title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        update(id) { $0.title = String(title.prefix(160)); $0.titleIsAutomatic = false }
        save()
    }

    func canArchiveSession(_ id: String) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }) else { return false }
        return !session.isBusy && session.pendingSubmission == nil && !session.isArchived && !isSubmitting(id)
            && !unfinishedParents.contains(id) && (unfinishedChildren[id]?.isEmpty ?? true)
    }

    func archiveSession(_ id: String) {
        guard canArchiveSession(id) else { return }
        update(id) { $0.isArchived = true; $0.snoozedUntil = nil; $0.isPinned = false }
        if currentID == id {
            page = .sessions
        }
        save()
    }

    /// Also brings back an auto-archived session by restarting its clock.
    func restoreSession(_ id: String) {
        update(id) { $0.isArchived = false; $0.lastSeenAt = Date() }
        save()
        Task { await recreateWorktrees(restoring: id) }
    }

    func openFailedAgent() {
        guard let child = currentFailedAgent else { return }
        page = .agent(child.id)
    }

    func markAllAsRead() {
        var acknowledged = sessions
        var changed = false
        for index in acknowledged.indices where acknowledged[index].acknowledgeResult() {
            changed = true
            removeSystemNotices([acknowledged[index].id])
        }
        guard changed else { return }
        sessions = acknowledged
        persistTask?.cancel()
        persistTask = nil
        save()
    }

    // NativeHost reports a settled preview or an active full-session window.
    // A stored selection alone does not mean its response or failure was viewed.
    func setSessionVisibility(notchVisible: Bool? = nil, fullSessionVisible: Bool? = nil, fullConversationVisible: Bool? = nil) {
        if let notchVisible { notchSessionVisible = notchVisible }
        if let fullSessionVisible { self.fullSessionVisible = fullSessionVisible }
        if let fullConversationVisible { self.fullConversationVisible = fullConversationVisible }
        acknowledgeVisibleSession()
    }

    func acknowledgeVisibleSession() {
        guard let currentID, isConversationOnScreen(currentID) else { return }
        removeSystemNotices([currentID])
        // Asked before the mutating call: writing `sessions` publishes even when nothing is
        // acknowledged, and the host asks twice a second while a conversation is on screen.
        guard let index = sessions.firstIndex(where: { $0.id == currentID }), sessions[index].hasUnreadResult, !sessions[index].isBusy,
              sessions[index].acknowledgeResult() else { return }
        scheduleSave()
    }

    /// Views also read what changes without a publication: state the model does not publish (a
    /// send in flight, a delegated tree settling), the clock, the disk. The host asks twice a
    /// second, and what the open panel or the full window in front shows is evaluated again.
    func refreshVisibleViews() {
        if notchSessionVisible || fullSessionVisible { objectWillChange.send() }
    }

    /// The panel's settled session page or the full window's Conversation tab shows it.
    func isConversationOnScreen(_ id: String) -> Bool {
        currentID == id && ((notchSessionVisible && page == .session && fileDropChoice == nil)
            || (fullSessionVisible && fullConversationVisible && !page.isRuntimeSetup))
    }

    func deleteSession(_ id: String) {
        // App-owned children go with their parent; their native histories stay.
        let removed = Set([id] + delegatedDescendants(of: id))
        guard sessions.contains(where: { $0.id == id }),
              sessions.filter({ removed.contains($0.id) }).allSatisfy({ session in
                  !session.isBusy && session.pendingSubmission == nil && !isSubmitting(session.id)
                      && !unfinishedParents.contains(session.id) && (unfinishedChildren[session.id]?.isEmpty ?? true)
              }) else { return }
        sessions.removeAll { removed.contains($0.id) }
        removed.forEach(delegationServer.revoke)
        removeSystemNotices(Array(removed))
        if currentID.map(removed.contains) == true { currentID = topLevelSessions.first?.id ?? sessions.first?.id }
        if topLevelSessions.isEmpty { var fresh = CompanionSession(); fresh.runtime = defaultRuntime; fresh.profileID = RuntimeRoute.defaultProfile(fresh.runtime, defaults: preferences); applyNativeWorkspace(to: &fresh); applyStartingModel(to: &fresh); sessions.append(fresh); currentID = fresh.id }
        save()
    }

    /// Store only a location. Applying it never interrupts work; Reconnect
    /// retains the existing wait/stop/cancel policy.
    func setRuntimeLocation(_ setting: RuntimeLocation, path: String?, defaults: UserDefaults = .standard) throws {
        let selected = try path.map { try setting.validate($0) }
        guard selected != setting.saved(in: defaults) else { return }
        if let selected { defaults.set(selected, forKey: setting.rawValue) }
        else { defaults.removeObject(forKey: setting.rawValue) }
        // Limits belong to the account behind the old profile.
        if setting.isProfile { rateLimits.removeValue(forKey: setting.runtime.rawValue) }
        if setting.isProfile, let session = current, session.runtime == setting.runtime, canChangeRuntime(session.id) {
            let profile = RuntimeRoute.defaultProfile(setting.runtime, defaults: defaults)
            update(session.id) {
                let moves = $0.profileID != profile
                if moves { $0.runtimeInfo = nil; $0.trustedProjectPath = nil }
                $0.profileID = profile
                applyNativeWorkspace(to: &$0)
                if moves { applyStartingModel(to: &$0) }
            }
            save()
        }
        runtimeSettingsPending.insert(setting.runtime)
        setRuntimeReady(setting.runtime, ready: false)
        runtimeSettingsRevision += 1
        refreshConnection()
    }

    func applyNativeWorkspace(to session: inout CompanionSession) {
        guard session.runtime == .openclaw else { return }
        let identity = RuntimeProfileIdentity.decodeOpenClaw(session.route.profileID)
        if let workspace = try? OpenClawConfiguration.workspace(profileID: identity.directory, agent: identity.agent) {
            session.workspacePath = workspace
        }
    }

    func setOpenClawAgent(_ agent: String) {
        let identity = RuntimeProfileIdentity.decodeOpenClaw(RuntimeRoute.defaultProfile(.openclaw, defaults: preferences))
        guard (try? OpenClawConfiguration.configuredAgents(profileID: identity.directory))?.contains(agent) == true else { return }
        preferences.set(agent, forKey: "runtime.openclaw.agent")
        if let session = current, session.runtime == .openclaw, canChangeRuntime(session.id) {
            update(session.id) {
                $0.profileID = RuntimeProfileIdentity.openClaw(directory: identity.directory, agent: agent)
                $0.runtimeInfo = nil
                applyNativeWorkspace(to: &$0)
                applyStartingModel(to: &$0)
            }
            save()
        }
        runtimeSettingsRevision += 1
        refreshConnection()
    }

    /// The notch sits at status-bar level, above ordinary panels. Run pickers
    /// above it; while one is modal the notch ignores outside clicks.
    private func runPicker(_ picker: NSOpenPanel) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let raising = picker.keepAboveNotch()
        defer { raising.invalidate() }
        return picker.runModal()
    }

    func chooseRuntimeLocation(_ setting: RuntimeLocation) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = setting.isDirectory
        picker.canChooseFiles = !setting.isDirectory
        picker.treatsFilePackagesAsDirectories = !setting.isDirectory
        picker.canCreateDirectories = false
        picker.showsHiddenFiles = true
        picker.allowsMultipleSelection = false
        picker.prompt = "Use location"
        picker.message = setting.explanation
        if let path = setting.saved() {
            let url = URL(fileURLWithPath: path)
            picker.directoryURL = setting.isDirectory ? url : url.deletingLastPathComponent()
        }
        guard runPicker(picker) == .OK, let url = picker.url else { return }
        do { try setRuntimeLocation(setting, path: url.path); errorMessage = nil }
        catch { errorMessage = error.localizedDescription }
    }

    func resetRuntimeLocation(_ setting: RuntimeLocation) {
        do { try setRuntimeLocation(setting, path: nil); errorMessage = nil }
        catch { errorMessage = error.localizedDescription }
    }

    private func folderPicker(_ message: String, from path: String) -> NSOpenPanel {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true; picker.canChooseFiles = false
        picker.canCreateDirectories = true; picker.allowsMultipleSelection = false
        picker.prompt = "Use folder"; picker.message = message
        picker.directoryURL = URL(fileURLWithPath: path)
        return picker
    }

    /// A folder for a scheduled task; nil when cancelled.
    func pickFolder(_ message: String, from path: String) -> String? {
        let picker = folderPicker(message, from: path)
        return runPicker(picker) == .OK ? picker.url?.standardizedFileURL.path : nil
    }

    func chooseWorkspace() {
        let picker = folderPicker("Working folder for new sessions", from: workspacePath)
        if runPicker(picker) == .OK, let url = picker.url {
            workspacePath = url.path
            UserDefaults.standard.set(workspacePath, forKey: "workspacePath")
        }
    }

    /// A project is a folder: it appears with its first session, which starts there.
    func addProject(showPanel: Bool = true) {
        let picker = folderPicker("Project folder. Its new sessions start here.", from: workspacePath)
        guard runPicker(picker) == .OK, let url = picker.url else { return }
        createDraftSession(showPanel: showPanel, workspace: url.standardizedFileURL.path)
    }

    /// A draft's folder can change until its native session exists. OpenClaw
    /// uses the workspace configured for its native agent.
    var canChooseCurrentWorkspace: Bool {
        current.map { canChangeRuntime($0.id) && $0.runtime != .openclaw && $0.worktree == nil } ?? false
    }

    func chooseSessionWorkspace() {
        guard let session = current, canChooseCurrentWorkspace else { return }
        let picker = folderPicker("Working folder for this session", from: session.workspacePath ?? workspacePath)
        guard runPicker(picker) == .OK, let url = picker.url, canChangeRuntime(session.id) else { return }
        // Project trust and model catalogs are per folder, so both follow it.
        update(session.id) { $0.workspacePath = url.standardizedFileURL.path; $0.worktreeBase = nil }
        if projectTrustSessionID == session.id { projectTrustSessionID = nil }
        save()
    }

    /// Open a file, folder or link in its own app. The notch collapses so the
    /// opened window is not hidden beneath it.
    func openExternally(_ url: URL, reveal: Bool = false) {
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        else { NSWorkspace.shared.open(url) }
        if expanded { dismissPanel?() }
    }

    private(set) lazy var codeEditor: URL? = {
        if let path = preferences.string(forKey: "changes.editor"), FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.apple.dt.Xcode"]
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }()

    var codeEditorName: String {
        guard let codeEditor else { return "Editor…" }
        return codeEditor.deletingPathExtension().lastPathComponent == "Visual Studio Code" ? "VS Code" : codeEditor.deletingPathExtension().lastPathComponent
    }

    func openInCodeEditor(_ url: URL, choose: Bool = false) {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "This file or folder no longer exists. Open the project to review its current state."
            return
        }
        var application = codeEditor
        if choose || application == nil {
            let picker = NSOpenPanel()
            picker.title = "Choose your code editor"
            picker.prompt = "Open"
            picker.allowedContentTypes = [.application]
            picker.directoryURL = URL(fileURLWithPath: "/Applications")
            guard runPicker(picker) == .OK, let selected = picker.url else { return }
            application = selected
            codeEditor = selected
            preferences.set(selected.path, forKey: "changes.editor")
            objectWillChange.send()
        }
        guard let application else { return }
        NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            Task { @MainActor in
                if let error { self?.errorMessage = "Could not open the editor: \(error.localizedDescription)" }
                else if self?.expanded == true { self?.dismissPanel?() }
            }
        }
    }

    func pickFiles(showPanel: Bool = true) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false; picker.canChooseFiles = true
        picker.allowsMultipleSelection = true; picker.prompt = "Attach"
        if runPicker(picker) == .OK { addAttachments(picker.urls, showPanel: showPanel) }
    }

    func updateFileDrop(at point: CGPoint, fileCount: Int) {
        var choice = fileDropChoice ?? newFileDropChoice(fileCount: fileCount)
        choice.fileCount = fileCount
        if fileDropChoice == nil { fileDropChoice = choice }
        choice.destination = fileDropDestination(at: point)
        if choice != fileDropChoice { fileDropChoice = choice }
    }

    func endFileDrop() { fileDropChoice = nil }

    /// The session on screen (a child included), the most recently active
    /// others from Your sessions, then New session.
    private func newFileDropChoice(fileCount: Int) -> FileDropChoice {
        let shown = current.flatMap { $0.isArchived ? nil : $0.id }
        let now = Date()
        let recent = topLevelSessions
            .filter { $0.id != shown && !$0.isArchived && $0.snoozedUntil == nil && !isAutoArchived($0, now: now) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(FileDropChoice.sessionLimit - (shown == nil ? 0 : 1))
        let ids = (shown.map { [$0] } ?? []) + recent.map(\.id)
        return FileDropChoice(targets: ids.map(FileDropDestination.session) + [.newSession],
                              currentSessionID: shown, fileCount: fileCount)
    }

    func fileDropDestination(at point: CGPoint) -> FileDropDestination? {
        // Only once the panel has settled: mid-spring its outline still overshoots
        // while the rows are drawn at the expanded size, so they would not line up.
        guard let targets = fileDropChoice?.targets, let layout = fileDropLayout(rows: targets.count), expanded,
              notchPresentation.progress == 1, notchPresentation.size == geometry?.expandedFrame.size,
              notchPresentation.contains(point) else { return nil }
        return layout.row(at: point).map { targets[$0] }
    }

    /// One layout for drawing the rows and hit-testing them: the settled expanded panel's.
    func fileDropLayout(rows: Int) -> FileDropLayout? {
        geometry.map { FileDropLayout(size: $0.expandedFrame.size, headerHeight: $0.expandedBandHeight, rows: rows) }
    }

    /// Where a just-dropped file's drag image lands: the attach button, if the
    /// destination shows a composer and the button was measured on this screen.
    // shortcut: a send-check or SnapShot notice on the destination shifts the button a little; measure per session if it shows.
    var attachLandingFrame: CGRect? {
        guard let measured = attachButtonFrame, measured.geometry == geometry, page == .session,
              currentRequest == nil, projectTrustSessionID != currentID else { return nil }
        return measured.frame
    }

    /// Resolve and attach synchronously so another window cannot redirect the
    /// drop between the user's choice and session creation. No runtime request.
    func acceptFileDrop(_ urls: [URL]) -> Bool {
        guard let choice = fileDropChoice, let destination = choice.destination,
              !FileAttachmentValidation.readableFiles(urls).isEmpty else { return false }
        switch destination {
        case .session(let id):
            // A session deleted or archived mid-drag never redirects into another one.
            guard fileDropSession(id) != nil else { return false }
            selectSession(id)
        case .newSession:
            createDraftSession(showPanel: false)
        }
        let accepted = addAttachments(urls, showPanel: false)
        if accepted { endFileDrop() }
        return accepted
    }

    @discardableResult
    func addAttachments(_ urls: [URL], showPanel: Bool = true) -> Bool {
        let readable = FileAttachmentValidation.readableFiles(urls)
        guard !readable.isEmpty, current != nil else {
            errorMessage = "Choose a readable file. Folders cannot be attached."
            return false
        }
        let accepted = readable.filter { url in
            !(current?.attachments.contains { $0.url.standardizedFileURL == url.standardizedFileURL } ?? false)
        }
        mutateCurrent { session in session.attachments.append(contentsOf: accepted.map { Attachment(url: $0) }) }
        attachmentEvent += 1
        receivingFile = true
        play(.attach)
        if showPanel { requestOpenPanel?() }
        page = .session
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            self?.receivingFile = false
        }
        save()
        return true
    }

    func removeAttachment(_ id: UUID) {
        let removed = current?.attachments.first { $0.id == id }
        mutateCurrent { $0.attachments.removeAll { $0.id == id } }; save()
        // A SnapShot exists only for its unsent draft.
        if let url = removed?.url, url.deletingLastPathComponent().standardizedFileURL == snapShotDirectory.standardizedFileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Kept beside the registry so pictures survive until they are sent.
    var snapShotDirectory: URL { storageURL.deletingLastPathComponent().appendingPathComponent("SnapShots", isDirectory: true) }

    /// Text this long or longer is staged as a file rather than typed.
    static let largePasteBytes = 32 * 1024

    /// ⌘V in a composer: Finder files attach like a drop, a picture or a long text is
    /// staged beside the SnapShots. Returns false for an ordinary text paste; text
    /// wins over a picture, so rich text that also carries an image still types.
    func attachPasted(from pasteboard: NSPasteboard) -> Bool {
        guard let session = current else { return false }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            addAttachments(urls, showPanel: false)
            return true
        }
        do {
            if let text = pasteboard.string(forType: .string) {
                guard text.utf8.count >= Self.largePasteBytes else { return false }
                addAttachments([try SnapShot.write(Data(text.utf8), name: "Pasted text", pathExtension: "txt", into: snapShotDirectory)], showPanel: false)
                return true
            }
            guard NSImage.canInit(with: pasteboard) else { return false }
            guard session.capabilities.images else {
                errorMessage = "\(session.runtime.title) doesn't accept images, so the pasted picture wasn't attached."
                return true
            }
            guard let image = NSImage(pasteboard: pasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw AppError("The picture couldn't be read.")
            }
            addAttachments([try SnapShot.write(image, name: "Pasted image", into: snapShotDirectory)], showPanel: false)
        } catch { errorMessage = "Could not attach the paste. \(error.localizedDescription)" }
        return true
    }

    /// An answer's Quote in reply: a Markdown block quote at the caret of this
    /// session's composer in the surface it came from, which takes focus.
    func quoteInReply(_ text: String, inNotch: Bool) {
        guard let id = currentID else { return }
        composerInsertion = ComposerInsertion(sessionID: id, text: ComposerTextView.blockQuote(text), inNotch: inNotch)
        if inNotch { composerFocusRequest += 1 }
    }

    /// Called as the panel opens, before it can take focus.
    func recordSnapShotSource() { snapShotSource = showSnapShot ? SnapShot.frontmost() : nil }

    /// Stages a picture of the recorded window in the current draft. Never sends.
    func attachSnapShot() async {
        guard showSnapShot, let target = currentID, current?.capabilities.images == true else { return }
        guard let source = snapShotSource else { errorMessage = "Open the notch from the window you want to attach."; return }
        if snapShotCapture == nil, !CGPreflightScreenCaptureAccess() {
            // macOS asks only the first time; afterwards the hint links to System Settings.
            snapShotNeedsPermission = !CGRequestScreenCaptureAccess()
            guard !snapShotNeedsPermission else { return }
        }
        do {
            let url = try await (snapShotCapture ?? SnapShot.capture)(source, snapShotDirectory)
            snapShotNeedsPermission = false
            guard currentID == target else { try? FileManager.default.removeItem(at: url); return }
            addAttachments([url], showPanel: false)
        } catch { errorMessage = "Could not capture \(source.name). \(error.localizedDescription)" }
    }

    /// An ad-hoc grant names one exact build, so after a rebuild or update the toggle stays on
    /// but no longer applies. Only the user can tell that from a refusal, so this runs on request.
    func resetSnapShotPermission() async {
        guard await SnapShot.resetPermission() else {
            errorMessage = "Could not reset Screen Recording for Notch Companion. Remove it in System Settings, then allow it again."
            return
        }
        _ = CGRequestScreenCaptureAccess()
    }

    func send(queue: Bool = false) async {
        guard let session = current else { return }
        if session.pendingSubmission != nil {
            if !session.isBusy { await submit(reply: nil); processDelegationWakes() }
            else { errorMessage = "Wait for this turn to finish, then check the last send before sending more input." }
        } else if session.isBusy || session.queuedSends.contains(where: isDeliverable) {
            if queue { enqueueDraft() }
            else { await steerDraft() }
        } else { await submit(reply: nil) }
    }

    private func enqueueDraft() {
        guard let session = current, !isSubmitting(session.id), !submitting,
              !persistenceBlocked, session.runtime.isSupported, session.pendingSubmission == nil,
              session.nativeActivityUnverified == nil else { return }
        let text = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let queued = QueuedSend(id: UUID().uuidString, text: text, attachments: session.attachments)
        // Sending from its composer ends a snooze, so the reply is not hidden.
        update(session.id) { $0.queuedSends.append(queued); $0.draft = ""; $0.attachments = []; $0.snoozedUntil = nil }
        guard save() else {
            update(session.id) {
                $0.queuedSends.removeAll { $0.id == queued.id }; $0.draft = session.draft; $0.attachments = session.attachments
                $0.snoozedUntil = session.snoozedUntil
            }
            return
        }
        play(.send)
        processDelegationWakes()
    }

    func cancelQueuedSend(_ id: String) {
        guard let session = current, !isSubmitting(session.id) else { return }
        update(session.id) { $0.queuedSends.removeAll { $0.id == id && $0.isUserMessage } }
        guard save() else { update(session.id) { $0.queuedSends = session.queuedSends }; return }
        processDelegationWakes()
        scheduleDeferredOperationIfIdle()
    }

    /// Moves a queued message back into an empty composer, saved before the queue drops it.
    @discardableResult
    func editQueuedSend(_ id: String) -> Bool {
        guard let session = current, !isSubmitting(session.id), session.attachments.isEmpty,
              session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !session.wasDelivered(id),
              let send = session.queuedSends.first(where: { $0.id == id && $0.isUserMessage }) else { return false }
        update(session.id) { $0.queuedSends.removeAll { $0.id == id }; $0.draft = send.text; $0.attachments = send.attachments ?? [] }
        guard save() else { update(session.id) { $0.queuedSends = session.queuedSends; $0.draft = session.draft; $0.attachments = [] }; return false }
        composerFocusRequest += 1
        processDelegationWakes()
        scheduleDeferredOperationIfIdle()
        return true
    }

    /// Steer now: a queued message goes into the running turn through the steering path.
    func steerQueuedSend(_ id: String) async { await steerDraft(queuedID: id) }

    func resumeQueuedSends() {
        guard let session = current, !isSubmitting(session.id) else { return }
        for send in session.queuedSends where send.isUserMessage { failedDeliveries.remove(send.id) }
        update(session.id) { target in
            for i in target.queuedSends.indices where target.queuedSends[i].isUserMessage { target.queuedSends[i].paused = false }
        }
        guard save() else { pauseQueuedSends(session.id); return }
        processDelegationWakes()
    }

    func pauseQueuedSends(_ id: String) {
        update(id) { target in
            // A Resume at reset keeps its time; it checks the turn it continues when due.
            for i in target.queuedSends.indices where target.queuedSends[i].isUserMessage && target.queuedSends[i].resumesTurnID == nil {
                target.queuedSends[i].paused = true
            }
            target.pauseGoal(.interrupted)
        }
    }

    /// Steers the draft, or with `queuedID` that queued message, which a
    /// refusal returns to its place in the queue instead of the composer.
    private func steerDraft(queuedID: String? = nil) async {
        guard let session = current, !isSubmitting(session.id), !submitting else { return }
        let queuedIndex = queuedID.flatMap { id in session.queuedSends.firstIndex { $0.id == id && $0.isUserMessage } }
        let queued = queuedIndex.map { session.queuedSends[$0] }
        guard queuedID.map({ queued != nil && !session.wasDelivered($0) }) ?? true else { return }
        let (draft, files) = queued.map { ($0.text, $0.attachments ?? []) } ?? (session.draft, session.attachments)
        guard session.canSteer(files), let sid = session.runtimeID else {
            errorMessage = "This session cannot accept steering now. Use Command–Return to queue your message."
            return
        }
        guard !persistenceBlocked else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let id = queued?.id ?? UUID().uuidString
        let message = ChatMessage(id: id, role: "user", text: text + (files.isEmpty ? "" : "\n\nAttached: " + files.map(\.name).joined(separator: ", ")),
                                  turnID: session.latestUserTurnID ?? id)
        let giveBack: (inout CompanionSession) -> Void = { target in
            guard let queued, let queuedIndex else { target.restoreStagedSubmission(); return }
            target.stagedSubmission = nil
            target.queuedSends.insert(queued, at: min(queuedIndex, target.queuedSends.count))
        }
        submitting = true
        submittingSessionID = session.id
        defer { submitting = false; submittingSessionID = nil; processDelegationWakes(); scheduleDeferredOperationIfIdle() }
        update(session.id) {
            $0.stagedSubmission = StagedSubmission(message: message, draft: draft, attachments: files)
            if queued != nil { $0.queuedSends.removeAll { $0.id == id } } else { $0.draft = ""; $0.attachments = [] }
            $0.snoozedUntil = nil
        }
        guard save() else { update(session.id, giveBack); return }
        var requested = false
        do {
            var references: [String] = []
            for file in files where !file.isImage {
                let result = try await client.request("file.attach", params: ["session_id": sid, "path": file.url.path])
                guard let reference = result["ref_text"] as? String else { throw BusyInputRejection(message: "The attachment could not be prepared.") }
                references.append(reference)
            }
            guard sessions.first(where: { $0.id == session.id })?.canSteer(files) == true else {
                throw BusyInputRejection(message: "The turn finished before steering. Your message is back in the \(queued == nil ? "composer" : "queue").")
            }
            update(session.id) {
                $0.messages.append(message)
                $0.pendingSubmission = PendingSubmission(id: id, draft: draft,
                    userTurnCount: $0.segmentUserTurnCount,
                    attachmentIDs: files.map(\.id), isSteering: true)
            }
            guard save() else { throw BusyInputRejection(message: "The send could not be saved. No steering was sent.") }
            requested = true
            _ = try await client.request("prompt.steer", params: ["session_id": sid, "turn_id": id,
                "text": ([text] + references).joined(separator: "\n\n"), "images": files.filter(\.isImage).map { $0.url.path }])
            confirmSubmission(session.id, includingSteering: true)
            errorMessage = nil
            play(.send)
        } catch {
            if !requested || Self.definitiveRejection(error) {
                update(session.id) {
                    $0.messages.removeAll { $0.id == id }; $0.pendingSubmission = nil; giveBack(&$0)
                }
                errorMessage = error.localizedDescription
            } else {
                errorMessage = "Steering delivery is unconfirmed. Wait for this turn to finish, then use Check last send before retrying."
            }
        }
        save()
    }

    /// Answer a non-blocking question with an ordinary next message. The
    /// composer's draft and staged files stay for a later message.
    @discardableResult
    func replyToQuestions(_ questions: [AsyncQuestion], answers: [String]) async -> Bool {
        let text = AsyncQuestion.reply(questions, answers: answers)
        guard !text.isEmpty else { return false }
        return await submit(reply: text)
    }

    /// True once the runtime accepted the message. With `target`, a background
    /// send for delegation: it leaves the composer, page and banner alone,
    /// reports failures in `backgroundSendErrors`, and live app-owned
    /// children do not block it.
    @discardableResult
    func submit(reply: String?, target: String? = nil, kind: String? = nil, from: String? = nil, turnID fixedTurnID: String? = nil, queuedAttachments: [Attachment]? = nil) async -> Bool {
        let background = target != nil
        guard let localID = target ?? currentID, let session = sessions.first(where: { $0.id == localID }) else { return false }
        guard !(background ? session.isBusyIgnoringDelegates : session.isBusy), !(background ? isSubmitting(localID) : submitting || isSubmitting(localID)),
              !unfinishedParents.contains(localID), unfinishedChildren[localID]?.isEmpty ?? true else {
            if background { backgroundSendErrors[localID] = "The session is still working." }
            else if compactingSessionIDs.contains(localID) { errorMessage = "Wait for compaction to finish, then send." }
            return false
        }
        var errorMessage: String? {
            get { background ? backgroundSendErrors[localID] : self.errorMessage }
            set { if background { backgroundSendErrors[localID] = newValue } else { self.errorMessage = newValue } }
        }
        backgroundSendErrors.removeValue(forKey: localID)
        // A commit or push in progress must not race a new turn's edits.
        guard !gitActionRunning(near: localID) else { errorMessage = "Wait for the Git action to finish, then send."; return false }
        guard !restoringFiles(near: localID) else { errorMessage = "Wait for the rewind to restore files, then send."; return false }
        guard !persistenceBlocked else { errorMessage = "Restore the saved session registry before sending."; return false }
        guard session.runtime.isSupported else { errorMessage = session.runtime.capabilityNote; return false }
        guard isProjectTrusted(session) else {
            if background { errorMessage = "Trust this project for \(session.runtime.title) in Notch Companion first."; return false }
            projectTrustSessionID = localID; page = .session; return false
        }
        if session.pendingSubmission != nil {
            guard !background else { errorMessage = "The session's last send is unconfirmed. Check it in Notch Companion first."; return false }
            submitting = true
            submittingSessionID = localID
            defer { submitting = false; submittingSessionID = nil; scheduleDeferredOperationIfIdle() }
            update(localID) { $0.runtimeID = nil }
            do {
                _ = try await ensureRuntime(localID)
                errorMessage = "The last send was checked against native history. Review the conversation before sending another message."
            } catch { errorMessage = error.localizedDescription }
            return false
        }
        let text = (reply ?? session.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = queuedAttachments ?? (reply == nil ? session.attachments : [])
        guard !text.isEmpty else { errorMessage = "Add a message before sending."; return false }
        guard connection || client is RuntimeRouter else { errorMessage = "The runtime is not connected. Reconnect in Settings."; return false }
        if background { backgroundSubmissions.insert(localID) } else {
            submitting = true
            submittingSessionID = localID
        }
        errorMessage = nil
        var accepted = false
        defer {
            if background { backgroundSubmissions.remove(localID) } else {
                submitting = false
                submittingSessionID = nil
            }
            if accepted {
                // The harness takes messages again, so what failed here is tried again after this turn,
                // which may already have ended: its last event found this send still under way.
                failedDeliveries.subtract(session.queuedSends.map(\.id) + delegatedChildren(of: localID))
                processDelegationWakes()
            }
            scheduleDeferredOperationIfIdle()
        }
        var imagePaths: [String] = []
        let turnID = fixedTurnID ?? UUID().uuidString
        var message = ChatMessage(id: turnID, role: "user",
            text: text + (attachments.isEmpty ? "" : "\n\nAttached: " + attachments.map(\.name).joined(separator: ", ")),
            turnID: turnID)
        message.kind = kind
        message.from = from
        if !attachments.isEmpty { message.attachments = attachments }
        update(localID) { target in
            target.stagedSubmission = StagedSubmission(message: message, draft: queuedAttachments != nil ? reply : reply == nil ? session.draft : nil,
                                                        attachments: attachments)
            if reply == nil { target.draft = ""; target.attachments = [] }
            // Your message, or one queued since the Stop, continues a stopped child.
            if !background || target.queuedSends.contains(where: { $0.id == turnID }) { target.delegation?.cancelled = false }
            if target.title == "New session" { target.title = String(text.prefix(64)); target.titleIsAutomatic = true }
        }
        guard save() else {
            update(localID) {
                if queuedAttachments != nil { $0.stagedSubmission = nil }
                else { $0.restoreStagedSubmission() }
            }
            return false
        }
        var runtimeID: String?
        var appendedTurnID: String?
        var requestedSubmission = false
        do {
            // Its folder must exist before the native session opens in it.
            try await prepareWorktree(localID)
            let sid = try await ensureRuntime(localID)
            runtimeID = sid
            // Native history restored just now may hold a newer message than the turn a resume continues.
            if let turn = sessions.first(where: { $0.id == localID })?.queuedSends.first(where: { $0.id == turnID })?.resumesTurnID {
                if sessions.first(where: { $0.id == localID })?.canContinue(turn) != true || stoppedTurns.contains(turn) { throw ResumeSuperseded() }
                if unverifiedHistory.contains(localID) { throw ResumeSuperseded.unverified }
            }
            let capabilities = sessions.first(where: { $0.id == localID })?.capabilities ?? session.capabilities
            guard attachments.isEmpty || capabilities.attachments else { throw AppError("\(session.runtime.title) cannot receive attachments through this interface. Remove the staged files before sending.") }
            guard !attachments.contains(where: \.isImage) || capabilities.images else { throw AppError("\(session.runtime.title) cannot receive images through this interface. Remove the staged images before sending.") }
            let modes = capabilities.supportedPermissionModes
            if let mode = session.permissionMode, !modes.contains(mode) {
                throw AppError("\(session.runtime.title) no longer offers \(mode.title) for this session. Choose another permission mode or Default permissions.")
            }
            func applyPermissionMode() async throws {
                guard !modes.isEmpty, session.permissionMode != nil || permissionOverrides.contains(localID) else { return }
                var params: [String: Any] = ["session_id": sid]
                if let mode = session.permissionMode { params["mode"] = mode.rawValue }
                _ = try await client.request("session.permission.set", params: params)
                if session.permissionMode == nil { permissionOverrides.remove(localID) } else { permissionOverrides.insert(localID) }
            }
            // Before the model: Claude may reopen its idle process to allow Full access. Auto goes after it: Claude checks Auto
            // against the model, and switching to one without it silently returns the session to its default mode.
            if session.permissionMode != .auto { try await applyPermissionMode() }
            if let choice = await modelForSend(session) {
                let reported = sessions.first { $0.id == localID }?.runtimeInfo
                if session.runtime == .codex || session.runtime == .claude || choice.reasoningEffort != nil || reported?.model != choice.model ||
                    (choice.provider != nil && reported?.provider != choice.provider) {
                    try await applyModel(choice, sessionID: sid)
                }
            }
            if session.permissionMode == .auto { try await applyPermissionMode() }
            guard save() else { throw AppError("The session registry could not be saved. No message was sent.") }
            var references: [String] = []
            for attachment in attachments {
                let method = attachment.isImage ? "image.attach" : "file.attach"
                let result = try await client.request(method, params: ["session_id": sid, "path": attachment.url.path])
                if attachment.isImage {
                    imagePaths.append(result["path"] as? String ?? attachment.url.path)
                } else if let reference = result["ref_text"] as? String { references.append(reference) }
                else { throw AppError("The runtime did not return a reference for \(attachment.name).") }
            }
            let prompt = ([text] + references).joined(separator: "\n\n")
            // Finish the previous snapshot before a new turn can change its files.
            for (key, task) in changeTasks where key.hasPrefix(localID + ":") { await task.value }
            let workspace = sessions.first(where: { $0.id == localID })?.workspacePath ?? workspacePath
            // A delegated child's parent shows only the child's own edits.
            let delegated = sessions.first(where: { $0.id == localID })?.parentSessionID != nil
            let changes = await Task.detached(priority: .utility) {
                WorkspaceChanges.baseline(workspace: workspace, turnID: turnID, recordingDirtyFiles: delegated)
            }.value
            // A delegate stopped while it was starting never sends its task.
            if background, sessions.first(where: { $0.id == localID })?.delegation?.cancelled == true { throw DelegationCancelled() }
            // Pause, Clear or Stop took a goal message out of the queue while it was being set up.
            if kind == ChatMessage.goal, sessions.first(where: { $0.id == localID })?.queuedSends.contains(where: { $0.id == turnID }) != true { throw GoalCancelled() }
            // Mark working before the RPC response: streaming events may arrive first.
            update(localID) { target in
                target.isArchived = false
                if !background { target.snoozedUntil = nil }
                target.state = .working
                target.parentTurnComplete = false
                target.completionID = nil
                appendedTurnID = turnID
                target.messages.append(message)
                if target.permissionMode == .plan { target.planTurnID = turnID }
                target.changes.append(changes)
                if target.title == "New session" { target.title = String(text.prefix(64)); target.titleIsAutomatic = true }
                target.updatedAt = Date()
                target.nativeSubmissionAttempted = true
                // The send extends the native chain from the rewind point, so later resumes need no truncation.
                target.resumeAt = nil
                // A later message supersedes Resume at reset.
                target.queuedSends.removeAll { $0.resumesTurnID != nil && $0.id != turnID }
                target.pendingSubmission = PendingSubmission(id: turnID, draft: reply ?? session.draft,
                    userTurnCount: target.segmentUserTurnCount,
                    attachmentIDs: attachments.map(\.id))
            }
            guard save() else {
                update(localID) { $0.pendingSubmission = nil; $0.nativeSubmissionAttempted = session.nativeSubmissionAttempted; $0.resumeAt = session.resumeAt }
                throw AppError("The send could not be saved safely. No message was sent.")
            }
            requestedSubmission = true
            _ = try await client.request("prompt.submit", params: ["session_id": sid, "text": prompt, "surface": "hud", "turn_id": turnID])
            confirmSubmission(localID)
            accepted = true
            if !background { page = .session; play(.send) }
            save()
            return true
        } catch {
            if error is ModelChangeCancelled {
                update(localID) {
                    if queuedAttachments != nil { $0.stagedSubmission = nil }
                    else { $0.restoreStagedSubmission() }
                }
                errorMessage = reply == nil ? "Model change cancelled. Your message is still in the composer." : "Model change cancelled. Your answer was not sent."
                save()
                return false
            }
            if let sid = runtimeID {
                for path in imagePaths { _ = try? await client.request("image.detach", params: ["session_id": sid, "path": path]) }
            }
            if !(error is NativeSessionBusy || error is DelegationCancelled || error is ResumeSuperseded || error is GoalCancelled) {
                let uncertain = appendedTurnID != nil && sessions.first(where: { $0.id == localID })?.pendingSubmission != nil
                let rejected = Self.definitiveRejection(error)
                // An observed start/completion is authoritative even if the RPC
                // acknowledgement was lost. Never restore its draft for retry.
                accepted = requestedSubmission && appendedTurnID != nil && !uncertain
                    && sessions.first(where: { $0.id == localID })?.messages.contains(where: { $0.id == appendedTurnID }) == true
                if !accepted {
                    // No turn will end this send, so a Stop pressed meanwhile stops waiting for one.
                    if requestedSubmission { unfinishedParents.remove(localID) }
                    update(localID) { target in
                        target.state = uncertain && !rejected ? .interrupted : .failed
                        if target.state == .failed { target.completionID = UUID().uuidString }
                        if !uncertain || rejected {
                            if let appendedTurnID {
                                target.messages.removeAll { $0.id == appendedTurnID }
                                target.changes.removeAll { $0.id == appendedTurnID }
                            }
                            target.pendingSubmission = nil
                            target.nativeSubmissionAttempted = session.nativeSubmissionAttempted
                            target.resumeAt = session.resumeAt
                            if queuedAttachments != nil { target.stagedSubmission = nil }
                            else { target.restoreStagedSubmission() }
                        }
                    }
                    if !background { play(.failure) }
                }
                errorMessage = uncertain && !rejected
                    ? "The runtime may have received this message. Use Check last send to read its native history before trying again."
                    : error.localizedDescription
            } else {
                update(localID) {
                    if queuedAttachments != nil { $0.stagedSubmission = nil }
                    else { $0.restoreStagedSubmission() }
                }
                errorMessage = error.localizedDescription
            }
            acknowledgeVisibleSession()
            save()
        }
        return false
    }

    /// Stops the current session's turn, or another session's from the glance.
    /// Stop also stops its app-owned children depth-first and drops their
    /// wakes; a plain interrupt (`cascade: false`) leaves them running.
    func interrupt(sessionID: String? = nil, cascade: Bool = true) async {
        guard let localID = sessionID ?? currentID, let session = sessions.first(where: { $0.id == localID }) else { return }
        if let turn = session.latestUserRowID { stoppedTurns.insert(turn) }
        // Stop also ends a resume scheduled for this session, which must not outlive a restart.
        update(localID) { $0.queuedSends.removeAll { $0.resumesTurnID != nil }; $0.pauseGoal(.stopped) }
        pauseQueuedSends(localID)
        save()
        if let sid = session.runtimeID { await interruptOwnWork(localID, session: session, sid: sid) }
        if cascade { await stopDelegatedChildren(of: localID) }
        // Children left running keep their rows, and the parent, working.
        syncDelegatedChildren()
    }

    private func interruptOwnWork(_ localID: String, session: CompanionSession, sid: String) async {
        if session.parentTurnComplete == false { unfinishedParents.insert(localID) }
        for child in session.agents where child.sessionID == nil && [.working, .waiting].contains(child.state) {
            unfinishedChildren[localID, default: []].insert(child.id)
        }
        do {
            _ = try await client.request("session.interrupt", params: ["session_id": sid])
            update(localID) {
                $0.state = .interrupted
                $0.parentTurnComplete = true
                // The runtime may never confirm a Stop; a later message.complete still overrides this.
                if session.isBusy { $0.recordUnreportedOutcome() }
                for child in $0.agents.indices where [.working, .waiting].contains($0.agents[child].state) { $0.agents[child].state = .interrupted }
                for tool in $0.tools.indices where [.working, .waiting].contains($0.tools[tool].state) { $0.tools[tool].state = .interrupted }
            }
            requests.removeAll { $0.sessionID == sid }
            save()
        } catch { errorMessage = error.localizedDescription }
    }

    func answer(_ request: PendingRequest, choice: String, answers: [String]? = nil, reason: String? = nil) async {
        guard !answeringRequestIDs.contains(request.id),
              requests.contains(where: { $0.id == request.id && $0.sessionID == request.sessionID }) else { return }
        answeringRequestIDs.insert(request.id)
        defer { answeringRequestIDs.remove(request.id) }
        do {
            let method = request.kind == .approval ? "approval.respond" : "clarify.respond"
            var params: [String: Any] = ["session_id": request.sessionID, "request_id": request.requestID ?? request.id]
            if let questionID = request.questionID { params["question_id"] = questionID }
            params[request.kind == .approval ? "choice" : "answer"] = choice
            if request.kind == .clarification, request.multiSelect, let answers { params["answers"] = answers }
            // A deny reason travels in the native reply, never as a chat message.
            if request.acceptsDenyReason, choice == ApprovalAction.deny.rawValue,
               let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty { params["reason"] = reason }
            _ = try await client.request(method, params: params)
            play(.send)
            requests.removeAll { $0.id == request.id }
            // An answered native plan approval leaves no Plan ready banner for its turn.
            if request.isPlan, let index = sessions.firstIndex(where: { $0.runtimeID == request.sessionID }) {
                sessions[index].planReadyDismissedTurnID = sessions[index].messages.last { $0.role == "user" && SessionHistory.isVisibleConversation($0) }?.id
                save()
            }
            if !requests.contains(where: { $0.sessionID == request.sessionID }),
               let index = sessions.firstIndex(where: { $0.runtimeID == request.sessionID }), sessions[index].state == .waiting {
                sessions[index].state = .working
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func isAnswering(_ request: PendingRequest) -> Bool { answeringRequestIDs.contains(request.id) }

    /// A glance quick reply answers the same native request as the full card.
    func answerFromGlance(requestID: String, choice: String) {
        guard let request = requests.first(where: { $0.id == requestID }) else { return }
        Task { await answer(request, choice: choice) }
    }

    /// The glance's Stop interrupts that session's turn without opening it.
    func stopFromGlance(_ id: String) {
        Task { await interrupt(sessionID: id) }
    }

    private func confirmSubmission(_ localID: String, includingSteering: Bool = false) {
        update(localID) { target in
            guard let pending = target.pendingSubmission else { return }
            guard pending.isSteering != true || includingSteering else { return }
            if target.stagedSubmission != nil { target.stagedSubmission = nil }
            else {
                // Older saved sends still hold their input in the composer.
                if target.draft == pending.draft { target.draft = "" }
                let attachments = Set(pending.attachmentIDs)
                target.attachments.removeAll { attachments.contains($0.id) }
            }
            target.pendingSubmission = nil
        }
    }

    private static func definitiveRejection(_ error: Error) -> Bool {
        if error is RuntimeDefinitiveRejection { return true }
        if case HermesClientError.rpc = error { return true }
        if case CodexClientError.rpc = error { return true }
        if case ACPClientError.rpc = error { return true }
        return false
    }

    func ensureRuntime(_ localID: String) async throws -> String {
        guard let session = sessions.first(where: { $0.id == localID }) else { throw AppError("Session is no longer available.") }
        if let runtime = session.runtimeID { return runtime }
        let requestedCwd = session.workspacePath ?? workspacePath
        var params: [String: Any] = ["companion_id": localID, "runtime": session.runtime.rawValue,
                                     "profile_id": session.route.profileID, "legacy_private": session.isLegacyPrivate,
                                     "cwd": requestedCwd, "project_trusted": isProjectTrusted(session),
                                     "activity_unverified": session.nativeActivityUnverified != nil,
                                     "native_submission_attempted": session.nativeSubmissionAttempted]
        if let pending = session.pendingSubmission { params["pending_turn_id"] = pending.id }
        if let mode = session.permissionMode { params["permission_mode"] = mode.rawValue }
        if let at = session.resumeAt { params["resume_at"] = at }
        // A fork nothing was sent to yet may not be saved natively: it forks its source again.
        let refork = session.forkedFrom != nil && !session.nativeSubmissionAttempted
        if refork, let fork = session.forkedFrom {
            if let blocker = reforkBlocker(fork, runtime: session.runtime) { throw AppError(blocker) }
            params["fork"] = fork.parameters
        }
        let delegation = await delegationLaunch(for: session)
        if let delegation { params["delegation"] = delegation }
        let result: [String: Any]
        // A launch that failed holds no token, so the next one gets the tools.
        do {
            if let stored = session.storedID, !refork {
                params["session_id"] = stored
                do { result = try await client.request("session.resume", params: params) }
                catch {
                    if case HermesClientError.rpc(4007, _) = error, session.runtime == .hermes,
                       !session.isLegacyPrivate, !session.nativeSubmissionAttempted, session.pendingSubmission == nil,
                       session.messages.isEmpty {
                        update(localID) { $0.storedID = nil; $0.runtimeID = nil }
                        // The replacement session gets the tools again with a fresh token.
                        if delegation != nil { delegationServer.revoke(sessionID: localID) }
                        return try await ensureRuntime(localID)
                    }
                    throw error
                }
            } else {
                guard !session.isLegacyPrivate || session.messages.isEmpty else {
                    throw AppError("This legacy conversation has no native session ID. Use Continue in Hermes to carry its preserved context into a new session.")
                }
                // A runtime that names its own sessions is sent only a chosen title.
                // After Start fresh the conversation keeps its name.
                if session.title != "New session", !(session.titleIsAutomatic && session.runtime.namesOwnSessions) || session.earlierStoredIDs != nil { params["title"] = session.title }
                result = try await client.request("session.create", params: params)
            }
        } catch {
            if delegation != nil { delegationServer.revoke(sessionID: localID) }
            throw error
        }
        guard let sid = result["session_id"] as? String else { throw AppError("The runtime returned an invalid session response.") }
        if let hosts = result["hosts_delegation"] as? Bool {
            delegationHosting[session.route] = hosts
            // An installation that cannot host never uses the token.
            if !hosts, delegation != nil { delegationServer.revoke(sessionID: localID) }
        }
        let nativeCwd = result["cwd"] as? String ?? requestedCwd
        guard URL(fileURLWithPath: nativeCwd).standardizedFileURL.resolvingSymlinksInPath()
            == URL(fileURLWithPath: requestedCwd).standardizedFileURL.resolvingSymlinksInPath() else {
            throw AppError("The native session belongs to a different working folder. Restore its original folder before continuing; no message was sent.")
        }
        if let snapshots = result["subagents"] as? [[String: Any]] {
            update(localID) { Self.mergeNativeSubagents(snapshots, into: &$0) }
        }
        // App-owned children are separate native sessions, not this session's work.
        let childrenActive = sessions.first(where: { $0.id == localID })?.agents.contains { $0.sessionID == nil && [.working, .waiting].contains($0.state) } == true
        let nativeBusy = result["running"] as? Bool == true || result["busy"] as? Bool == true || childrenActive
        if nativeBusy {
            // Preserve live work even if delivery reconciliation fails below.
            update(localID) {
                $0.runtimeID = sid
                $0.state = $0.agents.contains(where: { $0.state == .waiting }) ? .waiting : .working
                $0.parentTurnComplete = result["parent_complete"] as? Bool ?? false
            }
            if result["parent_complete"] as? Bool != true { unfinishedParents.insert(localID) }
            else { unfinishedParents.remove(localID) }
            save()
        }
        if let pending = session.pendingSubmission {
            let rows = result["messages"] as? [[String: Any]]
            let users = (rows ?? []).filter { $0["role"] as? String == "user" && SessionHistory.isVisibleConversation($0) }
            let exactReceipt = (result["accepted_turn_ids"] as? [String] ?? []).contains(pending.id)
                || users.contains { $0["client_id"] as? String == pending.id }
            if exactReceipt {
                // A native receipt proves this exact input was accepted even
                // when history is paginated. It says nothing about completion.
                confirmSubmission(localID, includingSteering: true)
            } else {
                guard rows != nil, result["history_complete"] as? Bool != false else {
                    throw AppError("\(session.runtime.title) has no exact delivery receipt or complete native history for this send check. The saved send remains protected from retry; inspect the exact session in the native runtime.")
                }
                guard pending.userTurnCount > 0 else { throw AppError("The saved send intent is invalid. Native history was left untouched.") }
                if users.count >= pending.userTurnCount {
                    let raw = users[pending.userTurnCount - 1]["text"] as? String ?? ""
                    guard SessionHistory.projectedUserText(raw).hasPrefix(pending.draft.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                        throw AppError("The last send could not be matched safely to native history. It remains protected from automatic retry.")
                    }
                    confirmSubmission(localID, includingSteering: true)
                } else if result["running"] as? Bool != true && result["busy"] as? Bool != true {
                    // Absence is proof only in the complete unchanged prefix.
                    let previous = session.messages[session.segmentStart...].filter { $0.role == "user" && $0.id != pending.id && SessionHistory.isVisibleConversation($0) }
                    guard users.count == pending.userTurnCount - 1, previous.count == users.count,
                          zip(users, previous).allSatisfy({ row, old in
                              SessionHistory.projectedUserText(row["text"] as? String ?? "").hasPrefix(old.text.components(separatedBy: "\n\nAttached:").first ?? old.text)
                          }) else {
                        throw AppError("Native history is incomplete for this send check. The saved send remains protected from retry.")
                    }
                    update(localID) {
                        $0.messages.removeAll { $0.id == pending.id }
                        $0.pendingSubmission = nil
                        $0.state = .interrupted
                        $0.parentTurnComplete = true
                        $0.nativeSubmissionAttempted = !users.isEmpty
                        $0.restoreStagedSubmission()
                    }
                }
            }
        }
        update(localID) { target in
            target.runtimeID = sid
            // A name the runtime gave the session while the app was away.
            target.adoptRuntimeTitle(result["title"])
            if let info = result["info"] as? [String: Any] {
                var snapshot = target.runtimeInfo ?? RuntimeSessionInfo()
                snapshot.merge(info, runtime: target.runtime)
                target.runtimeInfo = snapshot
            }
            target.profileID = result["profile_id"] as? String ?? session.route.profileID
            target.storedID = result["stored_session_id"] as? String ?? result["session_key"] as? String ?? target.storedID
            if target.workspacePath == nil { target.workspacePath = nativeCwd }
            if let complete = result["parent_complete"] as? Bool { target.parentTurnComplete = complete }
            if session.storedID != nil {
                // Without complete history a message sent natively meanwhile cannot be seen.
                if result["history_complete"] as? Bool != false && result["messages"] is [[String: Any]] { unverifiedHistory.remove(localID) }
                else { unverifiedHistory.insert(localID) }
            }
            if session.storedID != nil, !refork, result["history_complete"] as? Bool != false, let rows = result["messages"] as? [[String: Any]] {
                // Older saves treated backend wake-up envelopes as user turns.
                // Retain tools' identity while repairing ownership before those
                // synthetic messages are removed by the display projection.
                let aliases = SessionHistory.syntheticTurnAliases(in: target.messages)
                for index in target.tools.indices {
                    if let turnID = target.tools[index].turnID, let realTurn = aliases[turnID] { target.tools[index].turnID = realTurn }
                }
                for index in target.changes.indices {
                    if let realTurn = aliases[target.changes[index].id] { target.changes[index].id = realTurn }
                }
                for index in target.messages.indices where target.messages[index].role == "assistant" {
                    if let turnID = target.messages[index].turnID, let realTurn = aliases[turnID] { target.messages[index].turnID = realTurn }
                }
                // Native history covers this native session; earlier ones stay as saved.
                if let restored = SessionHistory.restoringSegment(rows, into: target.messages) { target.messages = restored }
            }
        }
        if !nativeBusy, session.pendingSubmission != nil, sessions.first(where: { $0.id == localID })?.pendingSubmission == nil,
           let terminal = result["terminal_status"] as? String {
            update(localID) { target in
                target.parentTurnComplete = true
                target.state = terminal == "complete" ? (target.failedCurrentAgents.isEmpty ? .finished : .failed)
                    : (terminal == "interrupted" ? .interrupted : .failed)
                if [.finished, .failed].contains(target.state) { target.completionID = UUID().uuidString }
                target.recordReportedOutcome()
            }
        }
        if nativeBusy {
            save()
            throw NativeSessionBusy()
        }
        guard save() else { throw AppError("The native session identity could not be saved. No message was sent.") }
        if let current = sessions.first(where: { $0.id == localID }) {
            let key = modelCatalogKey(for: current)
            if let catalog = result["catalog"] as? RuntimeModelCatalog { modelCatalogs[key] = catalog }
            else if showModelPicker && current.capabilities.modelSelection && (modelCatalogs[key]?.models.isEmpty ?? true) {
                Task { [weak self] in await self?.loadModels(for: key, refresh: true) }
            }
        }
        return sid
    }

    /// Native resume snapshots describe current children; they are not newly
    /// streamed text or new completion receipts. Preserve older turn history.
    static func mergeNativeSubagents(_ snapshots: [[String: Any]], into session: inout CompanionSession) {
        var seen = Set<String>()
        for snapshot in snapshots {
            guard let nativeID = snapshot["id"] as? String, !nativeID.isEmpty, seen.insert(nativeID).inserted else { continue }
            let state: WorkState
            switch snapshot["status"] as? String {
            case "working", "running": state = .working
            case "waiting": state = .waiting
            case "complete", "finished": state = .finished
            case "failed", "error": state = .failed
            case "interrupted", "cancelled": state = .interrupted
            default: continue // Unknown native state is not proof of completion.
            }
            if let index = session.agents.lastIndex(where: { ($0.nativeID ?? $0.id) == nativeID }) {
                session.agents[index].state = state
                if let name = snapshot["name"] as? String, !name.isEmpty { session.agents[index].title = String(name.prefix(100)) }
                if let text = snapshot["text"] as? String { session.agents[index].text = text }
                if ![WorkState.working, .waiting].contains(state) {
                    for tool in session.agents[index].tools.indices where [.working, .waiting].contains(session.agents[index].tools[tool].state) {
                        session.agents[index].tools[tool].state = state
                        session.agents[index].tools[tool].finishedAt = Date()
                    }
                }
            } else {
                let active = state == .working || state == .waiting
                session.agents.append(ChildAgent(id: nativeID, nativeID: nativeID,
                    title: String((snapshot["name"] as? String ?? "Delegated agent").prefix(100)), state: state,
                    text: snapshot["text"] as? String ?? "", turnID: active ? session.latestUserTurnID : nil))
            }
        }
    }

    func receive(_ name: String, payload original: [String: Any]) {
        if name == "runtime.rateLimits" {
            if let runtime = original["runtime"] as? String, let limits = original["limits"] as? [RuntimeRateLimit] { storeRateLimits(limits, runtime: runtime) }
            return
        }
        if name == "runtime.connection" {
            if let route = original["route"] as? String, original["connected"] as? Bool == false,
               let runtime = RuntimeKind.allCases.first(where: {
                   RuntimeRoute(runtime: $0, profileID: RuntimeRoute.defaultProfile($0, defaults: preferences)).eventKey == route
               }) {
                setRuntimeReady(runtime, ready: false)
            }
            if original["connected"] as? Bool == false, let route = original["route"] as? String {
                for index in sessions.indices where sessions[index].route.eventKey == route {
                    let id = sessions[index].id
                    pauseQueuedSends(id)
                    let sid = sessions[index].runtimeID
                    sessions[index].runtimeID = nil
                    if sessions[index].isBusy { sessions[index].state = .interrupted; endTurn(index) }
                    for child in sessions[index].agents.indices where [.working, .waiting].contains(sessions[index].agents[child].state) { sessions[index].agents[child].state = .interrupted }
                    for tool in sessions[index].tools.indices where [.working, .waiting].contains(sessions[index].tools[tool].state) { sessions[index].tools[tool].state = .interrupted }
                    unfinishedParents.remove(id)
                    unfinishedChildren.removeValue(forKey: id)
                    delegationServer.revoke(sessionID: id)
                    if let sid { requests.removeAll { $0.sessionID == sid } }
                }
                syncDelegatedChildren()
                scheduleSave()
                scheduleDeferredOperationIfIdle()
            }
            refreshConnection()
            return
        }
        var payload = original
        if let data = original["data"] as? [String: Any] { payload.merge(data) { _, new in new } }
        let sid = payload["session_id"] as? String ?? ""
        guard let index = sessions.firstIndex(where: { $0.runtimeID == sid }) else { return }
        let localID = sessions[index].id
        let turnID = sessions[index].latestUserTurnID
        let wasFailed = sessions[index].state == .failed
        let wasDisplayedFailed = sessions[index].displayState == .failed
        var failure = ""
        sessions[index].updatedAt = Date()
        switch name {
        case "turn.changes":
            if let turnID, let diff = payload["diff"] as? String {
                receiveChanges(diff, sessionID: localID, turnID: turnID)
            }
        case "runtime.activity_unverified":
            let reason = payload["message"] as? String ?? "The native runtime cannot confirm that delegated work has finished. Continue this exact session in its native interface."
            sessions[index].nativeActivityUnverified = reason
            sessions[index].state = .waiting
            sessions[index].completionID = nil
            errorMessage = reason
            if !save() { persistenceBlocked = true }
        case "session.disconnected":
            pauseQueuedSends(localID)
            sessions[index].runtimeID = nil
            if sessions[index].isBusy { sessions[index].state = .interrupted; endTurn(index) }
            for child in sessions[index].agents.indices where [.working, .waiting].contains(sessions[index].agents[child].state) { sessions[index].agents[child].state = .interrupted }
            for tool in sessions[index].tools.indices where [.working, .waiting].contains(sessions[index].tools[tool].state) { sessions[index].tools[tool].state = .interrupted }
            unfinishedParents.remove(localID); unfinishedChildren.removeValue(forKey: localID)
            delegationServer.revoke(sessionID: localID)
            requests.removeAll { $0.sessionID == sid }
            errorMessage = payload["message"] as? String ?? "\(sessions[index].runtime.title) disconnected. Resume its native session before sending again."
        case "session.info", "session.usage":
            var info = sessions[index].runtimeInfo ?? RuntimeSessionInfo()
            info.merge(payload, runtime: sessions[index].runtime)
            sessions[index].runtimeInfo = info
            if payload["context_compacted"] as? Bool == true { sessions[index].compactedTurnID = turnID }
            // The runtime's running total for the current turn replaces any earlier report.
            if let tokens = payload["turn_tokens"] as? Int, tokens >= 0, let turnID { sessions[index].turnTokens[turnID] = tokens }
            if payload["turn_usage"] != nil, let turnID { sessions[index].turnUsage[turnID] = ModelTokens.decode(payload["turn_usage"]) }
        case "session.commands":
            let commands = RuntimeCommand.list(payload["commands"])
            commandCatalogs[Self.commandCatalogKey(sessions[index], own: true)] = commands
            commandCatalogs[Self.commandCatalogKey(sessions[index], own: false)] = commands
        case "session.title":
            sessions[index].adoptRuntimeTitle(payload["title"])
        case "runtime.notice":
            errorMessage = EventValue.string(payload["message"])
            turnNotices[localID] = errorMessage
            if payload["limit_reached"] as? Bool == true { limitNoticeSessionIDs.insert(localID) }
        case "message.start":
            turnNotices[localID] = nil
            // This session works again, however its turn was sent; another one's notice stays.
            if limitNoticeSessionIDs.remove(localID) != nil, currentID == localID || limitNoticeSessionIDs.isEmpty { errorMessage = nil }
            confirmSubmission(localID)
            unfinishedParents.insert(localID)
            sessions[index].parentTurnComplete = false
            sessions[index].state = .working
            sessions[index].completionID = nil
            let role = payload["role"] as? String ?? "assistant"
            if role == "assistant", !(sessions[index].messages.last?.role == "assistant" && sessions[index].messages.last?.text.isEmpty == true) {
                sessions[index].messages.append(ChatMessage(role: "assistant", text: "", turnID: turnID))
            }
            if role == "assistant" { nativeTurnStarts[localID] = sessions[index].messages.last?.id }
        case "message.delta":
            let segment = assistantSegment(index, turnID: turnID)
            var text = EventValue.string(payload["text"] ?? payload["delta"])
            // A new segment drops the blank line that separated it from the previous one.
            if sessions[index].messages[segment].text.isEmpty { text = String(text.drop(while: \.isNewline)) }
            guard !text.isEmpty else { break }
            if sessions[index].messages[segment].text.isEmpty, sessions[index].messages[segment].questions == nil {
                sessions[index].messages[segment].createdAt = Date()
            }
            sessions[index].messages[segment].text += text
        case "message.interim":
            // An assistant message can end before retries, queued input or
            // compaction settle. Preserve its authoritative text, stay busy.
            reconcileAssistantText(EventValue.string(payload["text"]), index: index, turnID: turnID)
        case "message.complete":
            var info = sessions[index].runtimeInfo ?? RuntimeSessionInfo()
            info.merge(["usage": payload["usage"] ?? [:]], runtime: sessions[index].runtime)
            sessions[index].runtimeInfo = info
            confirmSubmission(localID)
            unfinishedParents.remove(localID)
            let wasFinished = sessions[index].state == .finished && sessions[index].parentTurnComplete && !sessions[index].isBusy
            reconcileAssistantText(EventValue.string(payload["text"]), index: index, turnID: turnID)
            sessions[index].messages.removeAll { $0.role == "assistant" && $0.questions == nil && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            // Where the harness forks at a message, the turn's answer keeps that message's native ID.
            if let native = payload["native_message_id"] as? String, let answer = sessions[index].messages.lastIndex(where: { $0.role == "assistant" }),
               sessions[index].messages[answer].turnID == turnID { sessions[index].messages[answer].nativeID = native }
            let status = payload["status"] as? String ?? "complete"
            if status == "error" || status == "interrupted" { pauseQueuedSends(localID) }
            sessions[index].parentTurnComplete = true
            if status == "error" {
                sessions[index].state = .failed
                failure = EventValue.string(payload["error"])
                if failure.isEmpty { failure = turnNotices[localID] ?? "" }
            } else if status == "interrupted" {
                sessions[index].state = .interrupted
                for child in sessions[index].agents.indices where [.working, .waiting].contains(sessions[index].agents[child].state) { sessions[index].agents[child].state = .interrupted }
            } else if sessions[index].nativeActivityUnverified != nil || sessions[index].agents.contains(where: { $0.state == .waiting }) {
                sessions[index].state = .waiting
            } else if sessions[index].agents.contains(where: { $0.state == .working }) {
                sessions[index].state = .working
            } else if !sessions[index].failedCurrentAgents.isEmpty {
                sessions[index].state = .failed
            } else {
                sessions[index].state = .finished
                if !wasFinished { sessions[index].completionID = UUID().uuidString }
            }
            endTurn(index)
            for tool in sessions[index].tools.indices where sessions[index].tools[tool].state == .working {
                sessions[index].tools[tool].state = status == "interrupted" ? .interrupted : (status == "error" ? .failed : .finished)
                sessions[index].tools[tool].finishedAt = Date()
            }
            if sessions[index].nativeActivityUnverified == nil { requests.removeAll { $0.sessionID == sid } }
            // A goal's next turn follows at once, so this one is not announced.
            let goalContinues = goalTurnEnded(localID, status: status, limitReached: payload["limit_reached"] as? Bool == true)
            // After the goal counted a resumed turn, so Resume at reset keeps to its cap.
            if status == "error", payload["limit_reached"] as? Bool == true, let turn = sessions[index].latestUserRowID { recordLimitStop(localID, turn: turn) }
            // A child's result reaches its parent as a wake, not as its own announcement.
            if status == "complete", !goalContinues, sessions[index].state == .finished, sessions[index].parentSessionID == nil,
               Date().timeIntervalSince(lastCompletion[localID] ?? .distantPast) > 1 {
                lastCompletion[localID] = Date(); announceCompletion(localID)
            }
        case "message.questions":
            // Non-blocking questions belong to this turn's answer; the turn goes on.
            guard let questions = AsyncQuestion.decode(payload["questions"]) else { break }
            let segment = assistantSegment(index, turnID: turnID)
            if sessions[index].messages[segment].text.isEmpty, sessions[index].messages[segment].questions == nil {
                sessions[index].messages[segment].createdAt = Date()
            }
            sessions[index].messages[segment].questions = (sessions[index].messages[segment].questions ?? []) + questions
        case "tool.start", "tool.complete":
            let id = EventValue.string(payload["tool_id"] ?? payload["tool_call_id"] ?? payload["id"])
            let key = id.isEmpty ? UUID().uuidString : id
            let toolName = payload["name"] as? String ?? payload["tool_name"] as? String ?? "Tool"
            if name == "tool.start" {
                let context = payload["context"] as? String ?? EventValue.summary(payload)
                sessions[index].tools.append(ToolActivity(id: key, name: toolName, detail: context, turnID: turnID))
            } else if let tool = sessions[index].tools.lastIndex(where: { $0.id == key }) {
                sessions[index].tools[tool].state = payload["is_error"] as? Bool == true || payload["status"] as? String == "error" ? .failed : .finished
                sessions[index].tools[tool].output = EventValue.string(payload["result"] ?? payload["summary"])
                sessions[index].tools[tool].finishedAt = Date()
            }
        case "approval.request", "clarify.request":
            let id = payload["request_id"] as? String ?? UUID().uuidString
            let isApproval = name == "approval.request"
            requests.removeAll { ($0.requestID ?? $0.id) == id }
            if !isApproval, let questions = payload["questions"] as? [[String: Any]], !questions.isEmpty {
                for (offset, question) in questions.enumerated() {
                    let qid = EventValue.string(question["qid"])
                    let header = EventValue.string(question["header"])
                    requests.append(PendingRequest(id: "\(id):\(qid.isEmpty ? String(offset) : qid)", kind: .clarification,
                        title: header.isEmpty ? "\(sessions[index].runtime.title) has a question" : "\(sessions[index].runtime.title) · \(header)",
                        detail: EventValue.string(question["question"]), choices: question["choices"] as? [String] ?? [], sessionID: sid,
                        questionID: qid.isEmpty ? nil : qid, requestID: id, multiSelect: question["multi_select"] as? Bool ?? false,
                        allowsFreeText: question["allows_free_text"] as? Bool ?? true, choiceDetails: question["choice_details"] as? [String: String] ?? [:]))
                }
            } else {
                let detail = EventValue.string(payload[isApproval ? "command" : "question"])
                let choices = payload["choices"] as? [String] ?? (isApproval ? ["once", "deny"] : [])
                requests.append(PendingRequest(id: id, kind: isApproval ? .approval : .clarification, title: isApproval ? "\(sessions[index].runtime.title) needs permission" : "\(sessions[index].runtime.title) has a question", detail: detail, choices: choices, sessionID: sid, multiSelect: payload["multi_select"] as? Bool ?? false, allowsFreeText: payload["allows_free_text"] as? Bool ?? true, isPlan: payload["plan"] as? Bool == true,
                    acceptsDenyReason: isApproval && payload["deny_reason"] as? Bool == true))
            }
            sessions[index].state = .waiting
            play(.attention)
            announce(.needsInput, sessionID: localID)
            if !isApproval, sessions[index].parentSessionID != nil { queueQuestionNotice(childID: localID, requestID: id) }
        case "clarify.expire":
            let id = EventValue.string(payload["request_id"])
            requests.removeAll { ($0.requestID ?? $0.id) == id }
            if !requests.contains(where: { $0.sessionID == sid }), sessions[index].state == .waiting { sessions[index].state = .working }
        case "subagent.start", "subagent.thinking", "subagent.tool", "subagent.text", "subagent.complete":
            receiveSubagent(name, payload: payload, index: index)
        case "error", "session.error":
            pauseQueuedSends(localID)
            sessions[index].state = .failed
            endTurn(index)
            errorMessage = EventValue.string(payload["message"] ?? payload["error"])
            if payload["limit_reached"] as? Bool == true { limitNoticeSessionIDs.insert(localID) }
            failure = errorMessage ?? ""
        default: break
        }
        // One cue per transition, whichever event (error, failed turn, failed child) caused it.
        if !wasFailed, sessions[index].state == .failed, sessions[index].parentSessionID == nil {
            play(.failure)
            announce(.failed, sessionID: sessions[index].id, failure: failure)
        }
        if !wasDisplayedFailed, sessions[index].displayState == .failed {
            sessions[index].completionID = UUID().uuidString
        }
        acknowledgeVisibleSession()
        scheduleSave()
        if ["message.complete", "subagent.complete"].contains(name), !sessions[index].isBusy,
           let turnID { captureWorkspaceChanges(sessionID: localID, turnID: turnID) }
        syncDelegatedChildren()
        scheduleDeferredOperationIfIdle()
    }

    /// The assistant message new content belongs in. A tool that started after the
    /// current one had text or questions closes it, so text keeps its place between tool calls.
    private func assistantSegment(_ index: Int, turnID: String?) -> Int {
        if let last = sessions[index].messages.last, last.role == "assistant",
           last.text.allSatisfy(\.isWhitespace) && last.questions == nil
            || !(sessions[index].tools.last.map { $0.startedAt >= last.createdAt } ?? false) {
            return sessions[index].messages.count - 1
        }
        sessions[index].messages.append(ChatMessage(role: "assistant", text: "", turnID: turnID))
        return sessions[index].messages.count - 1
    }

    /// A runtime's authoritative text for its native turn. Text that turn's segments
    /// already hold (all of them joined, or the last ones, as Claude reports only its
    /// final message) keeps them; other text replaces the current segment's.
    private func reconcileAssistantText(_ text: String, index: Int, turnID: String?) {
        let squash = { (text: String) in text.filter { !$0.isWhitespace } }
        let wanted = squash(text)
        guard !wanted.isEmpty else { return }
        // A steer stays in its native turn; a wake starts another, so an earlier answer never stands in for its own.
        let messages = sessions[index].messages
        let start = nativeTurnStarts[sessions[index].id].flatMap { id in messages.firstIndex { $0.id == id } }
        let streamed = (start.map { Array(messages[$0...]) } ?? messages.filter { $0.turnID == turnID })
            .filter { $0.role == "assistant" }.map(\.text).joined()
        guard !squash(streamed).hasSuffix(wanted) else { return }
        let segment = assistantSegment(index, turnID: turnID)
        if sessions[index].messages[segment].text.isEmpty, sessions[index].messages[segment].questions == nil {
            sessions[index].messages[segment].createdAt = Date()
        }
        sessions[index].messages[segment].text = text
    }

    /// Ends the latest block's work clock and keeps the turn's own outcome from the
    /// state just set; its visible user row keys both.
    private func endTurn(_ index: Int) {
        guard let boundary = sessions[index].messages.last(where: { $0.role == "user" && SessionHistory.isVisibleConversation($0) }) else { return }
        sessions[index].turnEndedAt[boundary.id] = Date()
        sessions[index].recordReportedOutcome()
    }

    private func receiveChanges(_ diff: String, sessionID: String, turnID: String) {
        let key = sessionID + ":" + turnID
        let revision = UUID()
        changeRevisions[key] = revision
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return }
        update(sessionID) { target in
            if !target.changes.contains(where: { $0.id == turnID }) {
                target.changes.append(TurnChanges(id: turnID, workspace: session.workspacePath ?? workspacePath))
            }
            if let index = target.changes.firstIndex(where: { $0.id == turnID }) {
                target.changes[index].source = .agent
                // Codex paths are relative to its cwd, Git paths to the repo root.
                target.changes[index].workspace = session.workspacePath ?? workspacePath
            }
        }
        changeTasks[key]?.cancel()
        changeTasks[key] = Task { [weak self] in
            let files = await Task.detached(priority: .utility) {
                diff.utf8.count <= UnifiedDiff.maximumBytes ? UnifiedDiff.files(diff) : nil
            }.value
            guard !Task.isCancelled, let self, changeRevisions[key] == revision else { return }
            update(sessionID) { target in
                guard let index = target.changes.firstIndex(where: { $0.id == turnID }) else { return }
                let supported = files.map { $0.count <= UnifiedDiff.maximumFiles } == true
                target.changes[index].files = supported ? files! : []
                target.changes[index].notice = supported ? nil : "The diff is too large to preview. Open the project in your editor."
                target.changes[index].capturedAt = Date()
            }
            changeTasks.removeValue(forKey: key)
            changeRevisions.removeValue(forKey: key)
            foldDelegatedChanges(sessionID)
            scheduleSave()
        }
    }

    private func captureWorkspaceChanges(sessionID: String, turnID: String) {
        guard let session = sessions.first(where: { $0.id == sessionID }),
              let baseline = session.changes.first(where: { $0.id == turnID }), baseline.source != .agent else { return }
        let key = sessionID + ":" + turnID
        let revision = UUID()
        changeRevisions[key] = revision
        changeTasks[key]?.cancel()
        changeTasks[key] = Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { WorkspaceChanges.capture(baseline) }.value
            guard !Task.isCancelled, let self, changeRevisions[key] == revision else { return }
            defer {
                changeTasks.removeValue(forKey: key)
                changeRevisions.removeValue(forKey: key)
            }
            guard let target = sessions.first(where: { $0.id == sessionID }), !target.isBusy,
                  target.latestUserTurnID == turnID else { return }
            update(sessionID) { session in
                guard let index = session.changes.firstIndex(where: { $0.id == turnID }), session.changes[index].source != .agent else { return }
                let delegated = session.changes[index].delegated // children fold in on their own schedule
                session.changes[index] = snapshot
                session.changes[index].delegated = delegated
            }
            foldDelegatedChanges(sessionID)
            scheduleSave()
        }
    }

    private func receiveSubagent(_ name: String, payload: [String: Any], index: Int) {
        // Late child progress after an interruption must not resurrect a dot.
        if sessions[index].state == .interrupted, sessions[index].parentTurnComplete, name != "subagent.complete" { return }
        let fallback = EventValue.string(payload["delegation_id"]) + ":" + EventValue.string(payload["task_index"])
        let nativeID = EventValue.string(payload["subagent_id"] ?? payload["child_session_id"] ?? payload["agent_id"] ?? (fallback == ":" ? nil : fallback))
        guard !nativeID.isEmpty else { return }
        var id = nativeID
        if let previous = sessions[index].agents.last(where: { ($0.nativeID ?? $0.id) == nativeID }) {
            if previous.turnID == sessions[index].latestUserTurnID || name == "subagent.complete" {
                id = previous.id
            } else {
                id = nativeID + ":" + UUID().uuidString
            }
        }
        let localID = sessions[index].id
        if name == "subagent.complete" { unfinishedChildren[localID]?.remove(id) }
        else { unfinishedChildren[localID, default: []].insert(id) }
        if !sessions[index].agents.contains(where: { $0.id == id }) {
            let title = EventValue.string(payload["role"] ?? payload["name"] ?? payload["goal"] ?? payload["task"])
            sessions[index].agents.append(ChildAgent(id: id, nativeID: nativeID, title: title.isEmpty ? "Agent \(sessions[index].agents.count + 1)" : String(title.prefix(100)), turnID: sessions[index].latestUserTurnID))
        }
        guard let child = sessions[index].agents.firstIndex(where: { $0.id == id }) else { return }
        if name == "subagent.complete" {
            let status = payload["status"] as? String ?? "complete"
            sessions[index].agents[child].state = status == "error" || status == "failed" ? .failed : (status == "interrupted" ? .interrupted : .finished)
            for tool in sessions[index].agents[child].tools.indices where sessions[index].agents[child].tools[tool].state == .working {
                sessions[index].agents[child].tools[tool].state = sessions[index].agents[child].state
                sessions[index].agents[child].tools[tool].finishedAt = Date()
            }
            let result = EventValue.string(payload["summary"] ?? payload["result"] ?? payload["text"])
            if !result.isEmpty { sessions[index].agents[child].text = result }
            if sessions[index].parentTurnComplete, [.working, .waiting].contains(sessions[index].state) {
                if sessions[index].agents.contains(where: { $0.state == .waiting }) {
                    sessions[index].state = .waiting
                } else if sessions[index].agents.contains(where: { $0.state == .working }) {
                    sessions[index].state = .working
                } else {
                    sessions[index].state = sessions[index].failedCurrentAgents.isEmpty ? .finished : .failed
                    // The parent turn settles with its last native child, so a goal continues from here.
                    let goalContinues = goalTurnEnded(sessions[index].id, status: "complete", limitReached: false)
                    if sessions[index].state == .finished {
                        sessions[index].completionID = UUID().uuidString
                        lastCompletion[sessions[index].id] = Date()
                        if !goalContinues { announceCompletion(sessions[index].id) }
                    }
                }
            }
        } else if name == "subagent.text" {
            sessions[index].agents[child].state = .working
            sessions[index].agents[child].text += EventValue.string(payload["text"] ?? payload["delta"])
        } else if name == "subagent.tool" {
            sessions[index].agents[child].state = .working
            let toolName = EventValue.string(payload["name"] ?? payload["tool_name"] ?? payload["tool"])
            // Hermes's own child mirror closes the prior call on the next tool
            // event, and closes the final one on subagent.complete.
            for tool in sessions[index].agents[child].tools.indices where sessions[index].agents[child].tools[tool].state == .working {
                sessions[index].agents[child].tools[tool].state = .finished
                sessions[index].agents[child].tools[tool].finishedAt = Date()
            }
            sessions[index].agents[child].tools.append(ToolActivity(id: UUID().uuidString, name: toolName, detail: EventValue.string(payload["tool_preview"]), state: .working))
        } else {
            sessions[index].agents[child].state = payload["status"] as? String == "waiting" ? .waiting : .working
        }
        if name != "subagent.complete", [.finished, .failed].contains(sessions[index].state) {
            // Async child startup can be delivered after the parent's result.
            // Its eventual finish is a new completion even if that result was read.
            // Keep a parent's failure: a successful late child cannot undo it.
            if sessions[index].state == .finished {
                sessions[index].state = sessions[index].agents.contains(where: { $0.state == .waiting }) ? .waiting : .working
            }
            sessions[index].completionID = nil
        }
    }

    private func mutateCurrent(_ mutate: (inout CompanionSession) -> Void) { if let currentID { update(currentID, mutate) } }
    func update(_ id: String, _ mutate: (inout CompanionSession) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        mutate(&sessions[index])
    }
    /// Saves once things are quiet, but a session that keeps streaming cannot hold a draft back for long.
    func scheduleSave() {
        let deadline = saveDeadline ?? .now + .seconds(5)
        saveDeadline = deadline
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            do { try await Task.sleep(until: min(.now + .milliseconds(800), deadline), clock: .continuous) } catch { return }
            self?.saveDeadline = nil
            self?.saveLater()
        }
    }
    /// The debounced save. Nothing waits for it, so it encodes and writes off the main thread.
    private func saveLater() {
        guard !persistenceBlocked else { return }
        registry.writeLater(sessions) { [weak self] error in self?.saveFailed(error) }
    }
    /// On disk when it returns, after any debounced save still being written.
    // shortcut: a session that changed is encoded and written whole while the caller waits (some 100 ms
    // in a session of 8 MB); store its tool output apart if these saves show in a profile.
    @discardableResult
    func save() -> Bool {
        guard !persistenceBlocked else { return false }
        do { try registry.write(sessions); return true } catch { saveFailed(error); return false }
    }
    private func saveFailed(_ error: Error) {
        errorMessage = "Could not save local session history: \(error.localizedDescription)"
    }

    func play(_ cue: SoundPlayer.Cue) { if playsSounds { SoundPlayer.shared.play(cue) } }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct DelegationCancelled: LocalizedError {
    var errorDescription: String? { "The delegated task was cancelled before it started." }
}

struct NativeSessionBusy: LocalizedError {
    var errorDescription: String? { "This conversation is already working in its runtime. Wait for it to finish before sending another message." }
}

private struct ModelChangeCancelled: Error {}
