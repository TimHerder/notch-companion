import SwiftUI
import AppKit
import ImageIO

@MainActor private final class PreviewTransport: HermesTransport {
    var onEvent: ((String, [String: Any]) -> Void)?
    var onConnectionChange: ((Bool, String?) -> Void)?
    func connect() async throws {}
    func request(_ method: String, params: [String: Any]) async throws -> [String: Any] { [:] }
    func disconnect() {}
}

@main enum InterfacePreview {
    /// Check the production window's backing and live body changes without a runtime.
    @MainActor static func fullBodySmoke() throws {
        NSApp.setActivationPolicy(.accessory)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("notch-body-\(UUID().uuidString)")
        let suite = NSTemporaryDirectory() + "notch-body-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: temporary)
            preferences.removePersistentDomain(forName: suite)
        }
        preferences.set(true, forKey: AppModel.welcomeKey)
        let model = AppModel(storageURL: temporary.appendingPathComponent("sessions.json"), playsSounds: false,
                             client: PreviewTransport(), preferences: preferences)
        let host = NativeHost(model: model)
        defer { host.shutdown(); model.shutdown() }
        host.showFullSession()
        guard let window = NSApp.windows.first(where: { $0.title == "Notch Companion" && !($0 is NSPanel) }),
              let content = window.contentView else { throw AppError("Full-session window missing") }
        guard !window.isOpaque, window.backgroundColor?.alphaComponent == 0, window.titlebarAppearsTransparent else {
            throw AppError("Full-session window backing hides its body material")
        }
        func backdrops(in view: NSView) -> [NSVisualEffectView] {
            let own = (view as? NSVisualEffectView).map { [$0] } ?? []
            return own + view.subviews.flatMap { backdrops(in: $0) }
        }
        // Return to Black to check that changing an already-open window removes blur.
        for style in [NotchBodyStyle.black, .glass, .smoked, .black] {
            UserDefaults.standard.register(defaults: [NotchBodyStyle.key: style.rawValue])
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            content.layoutSubtreeIfNeeded()
            let materials = backdrops(in: content).filter { $0.material == .hudWindow && $0.blendingMode == .behindWindow }
            guard materials.count == (style == .black ? 0 : 1), materials.allSatisfy({ $0.state == .active }) else {
                throw AppError("Full-session \(style.rawValue): unexpected backdrop \(materials.count)")
            }
            print("PASS full-session \(style.rawValue): live material, clear backing, transparent title bar")
        }
    }

    /// Exercise the actual panel and its menu/outside-click tracking without
    /// connecting an agent or reading/writing the user's conversation registry.
    @MainActor static func previewRuntimeDropdown() throws {
        NSApp.setActivationPolicy(.accessory)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("notch-dropdown-preview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suite = NSTemporaryDirectory() + "notch-ui-fixture-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        preferences.set(Dictionary(uniqueKeysWithValues: [RuntimeKind.hermes, .codex, .pi].map {
            ($0.rawValue, RuntimeRoute.defaultProfile($0, defaults: preferences))
        }), forKey: "runtime.configuredProfiles")
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = AppModel(storageURL: temporary.appendingPathComponent("sessions.json"), playsSounds: false, client: PreviewTransport(),
                             preferences: preferences)
        model.sessions[0].runtime = .hermes
        model.sessions[0].title = "Runtime dropdown preview"
        model.draft = "A draft retained while switching agents."
        model.connection = true
        model.connectionMessage = "Preview only — no runtime connection"
        let host = NativeHost(model: model)
        defer { host.shutdown(); model.shutdown() }
        // This fixture owns no agent work. Bound its lifetime even if a manual
        // review disconnects before closing it.
        let timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in
            NSApp.stop(nil)
        }
        defer { timer.invalidate() }
        host.show()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.run()
    }

    /// Drive the real host and windows (mock transport, temporary storage,
    /// sounds off) through an announcement, a glance, and promotion, checking
    /// actual window-server frames and stacking. Prints one line per check.
    @MainActor static func islandSmoke() throws {
        setvbuf(stdout, nil, _IONBF, 0)
        NSApp.setActivationPolicy(.accessory)
        SoundPlayer.shared.enabled = false
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("notch-island-smoke-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suite = NSTemporaryDirectory() + "notch-island-smoke-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = AppModel(storageURL: temporary.appendingPathComponent("sessions.json"), playsSounds: false,
                             client: PreviewTransport(), preferences: preferences)
        model.sessions[0].title = "Island smoke"
        model.statusEffects = true
        model.hoverPreview = .glance
        // Compact eyes below; the other layout/appearance pairs run at the end.
        model.updateStyle = .compact
        model.companionAppearance = .eyes
        // The first-run welcome has its own unit test; keep this sequence deterministic.
        preferences.set(true, forKey: AppModel.welcomeKey)
        let host = NativeHost(model: model)
        defer { host.shutdown(); model.shutdown() }
        let launchFrame = NSApp.windows.first(where: { $0 is CompanionPanel })?.frame ?? .zero
        let launchDrowsy = model.drowsy
        var failures = 0
        var panelFrame: () -> CGRect = { .zero }
        func check(_ ok: Bool, _ label: String) {
            print("\(ok ? "PASS" : "FAIL")  \(label)\(ok ? "" : " — panel \(panelFrame()), presentation \(model.notchPresentation.frame)")")
            if !ok { failures += 1 }
        }
        func pump(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        // The window server snaps a half-point origin to whole points.
        func close(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
        }
        /// Front-to-back order of this process's on-screen windows.
        func stacking() -> [Int] {
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            return info.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
                .compactMap { $0[kCGWindowNumber as String] as? Int }
        }
        pump(0.9)
        guard let panel = NSApp.windows.first(where: { $0 is CompanionPanel }),
              let aura = NSApp.windows.first(where: { $0 is NotchAuraPanel }), let geometry = model.geometry else {
            throw AppError("Island smoke could not find its windows.")
        }
        panelFrame = { panel.frame }
        print("display: \(geometry.hasHardware ? "physical notch" : "no notch") \(geometry.screen.size), band \(geometry.bandHeight)")
        let resting = geometry.collapsedFrame
        if !model.reducedMotion {
            let seed = geometry.hasHardware ? geometry.hardware : CGRect(x: resting.midX - 50, y: resting.minY, width: 100, height: resting.height)
            check(close(launchFrame, seed) && launchDrowsy, "launch starts from the camera with closed eyes \(launchFrame.size)")
        }
        check(close(panel.frame, resting), "resting panel matches the resting band \(resting)")
        check(!model.drowsy, "the eyes are awake after the launch unfurl")
        check(!aura.isVisible, "aura window is ordered out at rest")

        model.setAnnouncementForPreview(NotchAnnouncement(kind: .finished, sessionID: model.sessions[0].id, title: "Island smoke"))
        pump(0.3)
        let order = stacking()
        check(aura.isVisible && aura.ignoresMouseEvents, "aura is on screen and click-through while playing")
        if let front = order.firstIndex(of: panel.windowNumber), let back = order.firstIndex(of: aura.windowNumber) {
            check(front < back, "aura is stacked directly behind the notch panel (\(front) < \(back))")
        } else { check(false, "window server lists both windows") }
        check(close(aura.frame, NotchAuraPanel.frame(around: panel.frame)), "aura frame wraps the live panel frame")
        pump(0.4)
        let announced = panel.frame
        check(abs(announced.height - resting.height) < 0.5 && abs(announced.maxY - resting.maxY) < 0.5,
              "announcement keeps the band's exact height and top edge")
        check(announced.width > resting.width + 60, "announcement widens the band (\(Int(resting.width)) → \(Int(announced.width)))")
        if geometry.hasHardware { check(abs(announced.minX - panel.frame.minX) <= 1 && abs(announced.minX - resting.minX) <= 1, "camera-side edge stays fixed") }
        pump(2.0)
        check(!aura.isVisible, "aura orders out after its effect")
        pump(2.6)
        check(close(panel.frame, resting), "band retracts to the resting frame")
        check(model.announcement == nil, "announcement clears after retracting")

        if !model.reducedMotion {
            // A failure shakes the windows (not the geometry), then lands exactly.
            model.setAnnouncementForPreview(NotchAnnouncement(kind: .failed, sessionID: model.sessions[0].id, title: "Island smoke"))
            var swing: CGFloat = 0
            var auraFollows = true
            for _ in 0..<25 {
                pump(0.02)
                swing = max(swing, abs(panel.frame.minX - model.notchPresentation.frame.minX))
                if aura.isVisible { auraFollows = auraFollows && close(aura.frame, NotchAuraPanel.frame(around: panel.frame)) }
            }
            check(swing >= 2, "a failure shakes the island (\(Int(swing)) pt)")
            check(auraFollows, "the aura shakes with the island")
            pump(0.4)
            check(close(panel.frame, model.notchPresentation.frame), "the shake settles on the announced band")
            pump(5.6)
            check(close(panel.frame, resting) && model.announcement == nil, "the failure band retracts to rest")
        }

        model.sessions[0].state = .finished
        model.sessions[0].messages = [ChatMessage(role: "assistant", text: "Smoke result")]
        pump(0.2)
        host.presentGlance()
        pump(0.7)
        check(model.glancing && !model.expanded, "glance is the presented tier")
        check(close(panel.frame, model.geometry!.glanceFrame), "panel matches the glance frame \(model.geometry!.glanceFrame.size)")
        check(!panel.isKeyWindow, "glance takes no keyboard focus")
        check(model.glanceEntries.first?.unread == true && model.unreadResultCount == 1, "glance shows the result without reading it")
        host.show()
        pump(0.7)
        check(model.expanded && !model.glancing, "click/shortcut promotes the glance to the full panel")
        check(close(panel.frame, model.geometry!.expandedFrame), "panel matches the expanded frame")
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        if locked {
            check(model.unreadResultCount == 1, "a locked desktop keeps the result unread (screen is locked)")
        } else {
            check(model.unreadResultCount == 0, "the full panel's conversation acknowledges the result")
        }
        model.sessions.append(CompanionSession(id: "other", title: "Background task", state: .finished))
        model.setAnnouncementForPreview(NotchAnnouncement(kind: .finished, sessionID: "other", title: "Background task"))
        pump(0.2)
        check(model.panelToast?.sessionID == "other" && !aura.isVisible && close(panel.frame, model.geometry!.expandedFrame),
              "another session's result shows an in-panel toast, without aura or band")
        model.setAnnouncementForPreview(NotchAnnouncement(kind: .finished, sessionID: model.sessions[0].id, title: "Island smoke"))
        pump(0.2)
        check(model.announcement == nil && model.panelToast?.sessionID == "other",
              "the conversation being read is not announced; the earlier toast stays")
        pump(4.3)
        check(model.panelToast == nil, "the toast leaves after its time")

        // A draft's folder picker opens above the open panel and leaves it open.
        model.sessions.insert(CompanionSession(id: "draft", title: "New session"), at: 0)
        model.selectSession("draft")
        pump(0.2)
        var pickerModal = false
        var pickerLayer: Int?
        var notchLayer: Int?
        let probe = Timer(timeInterval: 0.8, repeats: false) { _ in
            MainActor.assumeIsolated {
                let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                func layer(_ number: Int) -> Int? {
                    info.first { ($0[kCGWindowNumber as String] as? Int) == number }?[kCGWindowLayer as String] as? Int
                }
                if let picker = NSApp.modalWindow { pickerModal = picker is NSOpenPanel; pickerLayer = layer(picker.windowNumber) }
                notchLayer = layer(panel.windowNumber)
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(probe, forMode: .common)
        check(model.canChooseCurrentWorkspace, "a draft offers its own folder choice")
        model.chooseSessionWorkspace()
        check(pickerModal, "the folder picker runs modally from the panel")
        check((pickerLayer ?? 0) > (notchLayer ?? .max), "the folder picker is above the notch (layer \(pickerLayer ?? -1) > \(notchLayer ?? -1))")
        check(model.expanded && close(panel.frame, model.geometry!.expandedFrame), "the panel stays open while choosing a folder")
        check(model.current?.workspacePath == nil, "cancelling the picker keeps the draft's folder")
        host.hide()
        pump(0.6)
        check(!model.expanded && !model.glancing && close(panel.frame, model.geometry!.collapsedFrame), "hide returns to rest")

        // A held click squeezes the band about its centre; the click then
        // springs the panel open from the squeezed shape.
        if !model.reducedMotion {
            let before = panel.frame
            func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: before.width / 2, y: before.height / 2),
                                   modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            if let down = mouse(.leftMouseDown) { NSApp.sendEvent(down) }
            pump(0.16)
            let squeezed = panel.frame
            check(squeezed.width < before.width - 4 && abs(squeezed.midX - before.midX) <= 1 && abs(squeezed.maxY - before.maxY) < 0.5
                  && abs(squeezed.height - before.height) < 0.5,
                  "a held click squeezes the band about its centre (\(Int(before.width)) → \(Int(squeezed.width)))")
            if let up = mouse(.leftMouseUp) { NSApp.sendEvent(up) }
            pump(0.7)
            check(model.expanded && close(panel.frame, model.geometry!.expandedFrame),
                  "releasing the click opens the panel from the squeezed band")
            host.hide()
            pump(0.6)
            check(close(panel.frame, model.geometry!.collapsedFrame), "the band is back at rest")
        }

        // A working session opens the live shoulder on the camera side; its
        // dot folds into it, and finishing retracts it.
        let plainRest = panel.frame
        var worker = CompanionSession(id: "worker", runtimeID: "live-worker", title: "Live work", state: .working,
                                      messages: [ChatMessage(role: "user", text: "Run the tests",
                                                             createdAt: Date().addingTimeInterval(-75))],
                                      tools: [ToolActivity(id: "t", name: "terminal", detail: "swift test")])
        worker.updatedAt = Date()
        model.sessions.append(worker)
        pump(0.7)
        check(model.geometry?.showsLiveActivity == true && model.geometry?.liveSessionIDs == ["worker"],
              "a working session becomes the live activity")
        check(close(panel.frame, model.geometry!.collapsedFrame) && panel.frame.width > plainRest.width + 30,
              "the live shoulder widens the band (\(Int(plainRest.width)) → \(Int(panel.frame.width)))")
        check(abs(panel.frame.height - plainRest.height) < 0.5 && abs(panel.frame.maxY - plainRest.maxY) < 0.5,
              "the live band keeps the notch's exact height and top edge")
        if geometry.hasHardware { check(abs(panel.frame.minX - plainRest.minX) <= 1, "the eyes' side stays fixed") }
        check(!model.restingIndicators.contains { $0.id == "worker" }, "the live session's dot folds into the live activity")
        model.sessions[model.sessions.firstIndex { $0.id == "worker" }!].state = .interrupted
        pump(0.7)
        check(model.geometry?.showsLiveActivity == false && close(panel.frame, model.geometry!.collapsedFrame),
              "the live shoulder retracts when the work stops")

        // Hold to ask: the listening island opens without focus, grows with the
        // words, and closes back to rest with them once the key is released.
        // The window adds the flares' side margins and the pointer pull's room below the body.
        func body() -> CGRect {
            var frame = panel.frame.insetBy(dx: NotchPresentation.flareMargin, dy: 0)
            frame.origin.y += NotchPull.reach + 1
            frame.size.height -= NotchPull.reach + 1
            return frame
        }
        model.setAskingForPreview("")
        pump(0.7)
        let listening = body()
        check(model.asking && !model.expanded && close(listening, model.geometry!.askFrame) && listening.height > resting.height + 20,
              "holding the shortcut opens the listening island \(model.geometry!.askFrame.size)")
        check(!panel.isKeyWindow, "the listening island takes no keyboard focus")
        model.quickAsk = String(repeating: "Compare both options and tell me which one ships sooner. ", count: 3)
        pump(0.7)
        check(close(body(), model.geometry!.askFrame) && body().height > listening.height + 10 && abs(body().maxY - listening.maxY) < 0.5,
              "the island grows downward with the words (\(Int(listening.height)) → \(Int(body().height)))")
        model.setAskingForPreview(nil)
        pump(0.1)
        check(model.quickAsk != nil, "the closing island keeps its words")
        pump(0.6)
        check(!model.asking && model.quickAsk == nil && close(body(), model.geometry!.collapsedFrame),
              "releasing closes the island back to rest and clears its words")
        host.show()
        pump(0.7)
        model.setAskingForPreview("")
        pump(0.2)
        check(model.expanded && close(body(), model.geometry!.expandedFrame), "a panel opened while it listens stays the presented tier")
        model.setAskingForPreview(nil)
        host.hide()
        pump(0.6)
        check(model.quickAsk == nil && close(body(), model.geometry!.collapsedFrame), "the panel closes back to rest")

        model.companionAppearance = .mascot
        // The first rendered mascot; with none rendered yet, Mascot shows the eyes.
        if let rendered = MascotCharacter.allCases.first(where: { MascotLibrary.library($0).isAvailable }) {
            model.mascotCharacter = rendered
            check(model.mascotEnabled, "\(rendered.label)'s assets are bundled")
        } else {
            print("SKIP  no mascot is rendered yet; Mascot falls back to the eyes")
        }
        model.setAnnouncementForPreview(NotchAnnouncement(kind: .finished, sessionID: model.sessions[0].id, title: "Island smoke"))
        pump(0.7)
        check(!model.staging && model.notchPresentation.announce > 0.99 && close(panel.frame, model.geometry!.collapsedFrame),
              "compact updates still widen only the shoulder with Mascot selected")
        model.setAnnouncementForPreview(nil)
        pump(0.6)

        model.updateStyle = .popup
        for appearance in CompanionAppearance.allCases {
            model.companionAppearance = appearance
            let rest = panel.frame
            model.setAnnouncementForPreview(NotchAnnouncement(kind: .finished, sessionID: model.sessions[0].id, title: "Island smoke"))
            pump(0.7)
            // A mascot's window reaches below the body for its overhang.
            var stageWindow = model.geometry!.stageFrame
            if model.mascotEnabled {
                stageWindow.origin.y -= MascotLayout.overhang
                stageWindow.size.height += MascotLayout.overhang
            }
            check(model.staging && close(panel.frame, stageWindow),
                  "a result opens the popup with \(appearance.label) \(stageWindow.size)")
            check(abs(panel.frame.maxY - rest.maxY) < 0.5, "the stage hangs from the screen's top edge")
            check(aura.isVisible && !panel.isKeyWindow, "the stage lights its edge and takes no focus")
            if let shot = ProcessInfo.processInfo.environment["NOTCH_STAGE_SHOT"] {
                // The real window, mid-act, for visual review (needs screen recording access).
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l\(panel.windowNumber)", shot]
                try? process.run()
                process.waitUntilExit()
            }
            pump(UnifiedNotchMotion.announcementCollapseDuration + NotchAnnouncement.Kind.finished.stageDuration)
            check(!model.staging && close(panel.frame, model.geometry!.collapsedFrame) && model.announcement == nil,
                  "the stage retracts to rest after its hold")
            // A question answered elsewhere lands, then the stage retracts early.
            model.sessions[0].state = .waiting
            model.setAnnouncementForPreview(NotchAnnouncement(kind: .needsInput, sessionID: model.sessions[0].id, title: "Island smoke"))
            pump(0.7)
            check(model.staging, "a question opens the stage")
            model.sessions[0].state = .working
            pump(2.2)
            check(!model.staging, "an answered question retracts the stage early")
            model.sessions[0].state = .finished
            pump(0.6)
            // Clicking the stage opens its session in the panel.
            model.setAnnouncementForPreview(NotchAnnouncement(kind: .finished, sessionID: model.sessions[0].id, title: "Island smoke"))
            pump(0.7)
            model.openAnnouncedSession()
            pump(0.8)
            check(model.expanded && !model.staging && close(panel.frame, model.geometry!.expandedFrame),
                  "clicking the stage opens the session in the panel")
            host.hide()
            pump(0.6)
            check(close(panel.frame, model.geometry!.collapsedFrame), "the panel closes back to rest")
        }
        print(failures == 0 ? "island smoke: all checks passed" : "island smoke: \(failures) failed")
        if failures > 0 { throw AppError("Island smoke failed \(failures) checks.") }
    }

    /// A small generated chart, so media fixtures need no checked-in images.
    @MainActor static func sampleChart() throws -> Data {
        let image = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { rect in
            NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.2, blue: 0.18, alpha: 1),
                       ending: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.09, alpha: 1))?.draw(in: rect, angle: 90)
            for (index, value) in [0.35, 0.55, 0.42, 0.7, 0.62, 0.85, 0.78].enumerated() {
                NSColor(calibratedRed: 0.62, green: 0.78, blue: 0.66, alpha: 1).setFill()
                NSBezierPath(roundedRect: NSRect(x: 50 + CGFloat(index) * 80, y: 40, width: 46, height: 280 * value), xRadius: 6, yRadius: 6).fill()
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw AppError("The sample chart could not be drawn.")
        }
        return png
    }

    static func samplePDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        if let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) {
            context.beginPDFPage(nil); context.endPDFPage(); context.closePDF()
        }
        return data as Data
    }

    @MainActor static func renderChanges(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let patch = """
        diff --git a/Sources/Companion.swift b/Sources/Companion.swift
        --- a/Sources/Companion.swift
        +++ b/Sources/Companion.swift
        @@ -1,3 +1,4 @@
         func greet() {
        -    print("Hello")
        +    print("Welcome back")
        +    showChanges()
         }
        """
        var summary = TurnChanges(id: "turn", workspace: "/tmp/Project", baseRevision: "a1b2c3d4", source: .agent,
            files: UnifiedDiff.files(patch) + [ChangedFile(path: "Tests/CompanionTests.swift", kind: "Added", additions: 12),
                ChangedFile(path: "Resources/companion.png", additions: nil, deletions: nil, patch: "Binary files differ")])
        for expanded in [false, true] {
            try render(ChangeSummaryView(summary: summary, editorName: "VS Code", open: { _ in }, chooseEditor: { _ in },
                onInspect: {}, showsFiles: expanded, toggle: {}, selectedPath: expanded ? summary.files[0].path : nil)
                .padding(16).frame(width: 540, height: expanded ? 520 : 80, alignment: .top)
                .background(CompanionStyle.background).environment(\.colorScheme, .dark),
                size: NSSize(width: 540, height: expanded ? 520 : 80), name: expanded ? "changes-diff" : "changes-collapsed", output: output)
        }
        summary.source = .workspace
        try render(ChangeSummaryView(summary: summary, editorName: "VS Code", open: { _ in }, chooseEditor: { _ in }, onInspect: {}, showsFiles: true, toggle: {})
            .padding(16).frame(width: 380, height: 350, alignment: .top).background(CompanionStyle.background).environment(\.colorScheme, .dark),
            size: NSSize(width: 380, height: 350), name: "changes-workspace-small", output: output)
        // A parent turn with a shared child (its file in the parent's capture too) and a worktree child.
        let tests = ChangedFile(path: "Tests/CompanionTests.swift", kind: "Added", additions: 12)
        var delegated = TurnChanges(id: "turn", workspace: "/tmp/Project", baseRevision: "a1b2c3d4", files: UnifiedDiff.files(patch) + [tests], capturedAt: Date())
        delegated.delegated = [
            TurnChanges(id: "child", workspace: "/tmp/Project", files: [tests], capturedAt: Date(), label: "Write the welcome tests · Claude Code"),
            TurnChanges(id: "child-2", workspace: "/tmp/Worktrees/Project-1a2b/streaming", files: UnifiedDiff.files(patch.replacingOccurrences(of: "Welcome back", with: "Hi again"))
                + [ChangedFile(path: "Sources/Stream.swift", kind: "Added", additions: 48)], capturedAt: Date(), label: "Try a streaming greeting · Codex · worktree")]
        try render(ChangeSummaryView(summary: delegated, editorName: "VS Code", open: { _ in }, chooseEditor: { _ in }, onInspect: {},
            showsFiles: true, toggle: {}, selectedPath: "child-2\u{0}Sources/Companion.swift")
            .padding(16).frame(width: 540, height: 640, alignment: .top).background(CompanionStyle.background).environment(\.colorScheme, .dark),
            size: NSSize(width: 540, height: 640), name: "changes-delegated", output: output)
        // Eight files: the first six run into the first child; the second child waits behind "2 more files".
        var crowded = delegated
        crowded.files += ["Sources/Panel.swift", "Sources/Onboarding.swift", "Docs/welcome.md", "README.md"].map { ChangedFile(path: $0, additions: 4, deletions: 1) }
        try render(ChangeSummaryView(summary: crowded, editorName: "VS Code", open: { _ in }, chooseEditor: { _ in }, onInspect: {}, showsFiles: true, toggle: {})
            .padding(16).frame(width: 540, height: 560, alignment: .top).background(CompanionStyle.background).environment(\.colorScheme, .dark),
            size: NSSize(width: 540, height: 560), name: "changes-delegated-long", output: output)
        summary.source = .agent
        let model = AppModel(storageURL: temporary.appendingPathComponent("changes.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        model.sessions[0].runtime = .codex
        model.sessions[0].title = "Add a welcome message"
        model.sessions[0].workspacePath = summary.workspace
        let asked = Date().addingTimeInterval(-120)
        model.sessions[0].messages = [ChatMessage(id: "turn", role: "user", text: "Add a welcome message.", createdAt: asked, turnID: "turn"),
            ChatMessage(role: "assistant", text: "Added the welcome message and its tests.", createdAt: asked.addingTimeInterval(47), turnID: "turn")]
        model.sessions[0].tools = [ToolActivity(id: "edit", name: "edit_file", detail: "Sources/Companion.swift", state: .finished,
                                                startedAt: asked.addingTimeInterval(9), finishedAt: asked.addingTimeInterval(10), turnID: "turn")]
        model.sessions[0].turnEndedAt = ["turn": asked.addingTimeInterval(48)]
        model.sessions[0].state = .finished
        model.sessions[0].changes = [summary]
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0, leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        model.reducedMotion = true
        try render(UnifiedNotchView(model: model), size: model.geometry!.expandedFrame.size, name: "changes-compact", output: output)
        try render(FullSessionView(model: model), size: NSSize(width: 900, height: 660), name: "changes-full", output: output)
        // An older turn's card starts collapsed; the latest lists six files, then "2 more files".
        let earlier = asked.addingTimeInterval(-600)
        model.sessions[0].messages.insert(contentsOf: [
            ChatMessage(id: "first", role: "user", text: "Rename the greeting helper.", createdAt: earlier, turnID: "first"),
            ChatMessage(role: "assistant", text: "Renamed it to `welcome()`.", createdAt: earlier.addingTimeInterval(20), turnID: "first")], at: 0)
        model.sessions[0].turnEndedAt["first"] = earlier.addingTimeInterval(21)
        var longer = summary
        longer.files += ["Sources/Panel.swift", "Sources/Onboarding.swift", "Tests/OnboardingTests.swift", "Docs/welcome.md", "README.md"]
            .map { ChangedFile(path: $0, additions: 4, deletions: 1) }
        model.sessions[0].changes = [TurnChanges(id: "first", workspace: summary.workspace, source: .agent,
                                                 files: [ChangedFile(path: "Sources/Greeting.swift", additions: 3, deletions: 3)]), longer]
        try render(UnifiedNotchView(model: model), size: model.geometry!.expandedFrame.size, name: "changes-history-compact", output: output)
        // Tall enough to show both turns.
        try render(FullSessionView(model: model), size: NSSize(width: 900, height: 1100), name: "changes-history-full", output: output)
    }

    /// A finished turn whose commentary and tool calls fold above its answer and
    /// changes, collapsed and unfolded, and the same turn live, text and calls interleaved.
    @MainActor static func renderWork(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("work.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        func turn(startedAgo: TimeInterval) {
            let start = Date().addingTimeInterval(-startedAgo)
            func at(_ second: Double) -> Date { start.addingTimeInterval(second) }
            func reply(_ id: String, _ second: Double, _ text: String) -> ChatMessage {
                ChatMessage(id: id, role: "assistant", text: text, createdAt: at(second), turnID: "fix")
            }
            func call(_ id: String, _ name: String, _ detail: String, _ from: Double, _ to: Double) -> ToolActivity {
                ToolActivity(id: id, name: name, detail: detail, state: .finished, startedAt: at(from), finishedAt: at(to), turnID: "fix")
            }
            model.sessions[0].messages = [
                ChatMessage(id: "fix", role: "user", text: "NotchControlsTests fails on CI about one run in five. Find out why and fix it.",
                            createdAt: at(0), turnID: "fix"),
                reply("look", 2, "I'll read the test and the hover code first."),
                reply("found", 31, "The test sleeps for a real 150 ms while the hover delay runs on the animation clock, so a slow runner still sees the panel closed. I'll inject the clock."),
                reply("answer", 128, """
                Fixed. The hover test no longer depends on wall-clock timing.

                - `NotchControls` takes its hover delay from an injected clock.
                - The test advances that clock instead of sleeping.

                The suite passed 50 runs in a row locally.
                """)]
            model.sessions[0].tools = [
                call("read", "read_file", "Tests/NotchCompanionTests/NotchControlsTests.swift", 4, 4.3),
                call("grep", "grep", "hoverDelay Sources/NotchCompanion", 6, 6.4),
                call("log", "terminal", "gh run view 4182 --log-failed", 9, 27),
                call("edit", "edit_file", "Sources/NotchCompanion/NotchControls.swift", 40, 40.6),
                call("edit-test", "edit_file", "Tests/NotchCompanionTests/NotchControlsTests.swift", 44, 44.5),
                call("test", "terminal", "for i in $(seq 50); do swift test --filter NotchControlsTests || break; done", 50, 126)]
            model.sessions[0].turnEndedAt = ["fix": at(134)]
        }
        turn(startedAgo: 900)
        model.sessions[0].runtime = .codex
        model.sessions[0].title = "Fix the flaky hover test"
        model.sessions[0].workspacePath = "/tmp/Notch"
        model.sessions[0].changes = [TurnChanges(id: "fix", workspace: "/tmp/Notch", source: .agent, files: [
            ChangedFile(path: "Sources/NotchCompanion/NotchControls.swift", additions: 18, deletions: 7),
            ChangedFile(path: "Tests/NotchCompanionTests/NotchControlsTests.swift", additions: 6, deletions: 2)])]
        model.sessions[0].state = .finished
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0, leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size, full = NSSize(width: 900, height: 660)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-worked-collapsed", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-worked-collapsed", output: output)
        model.expandedWork = ["work:\(model.sessions[0].id):fix"]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-worked-expanded", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-worked-expanded", output: output)
        // Live, 42 seconds in: the earlier run folds into a row, the newest shows its calls.
        model.expandedWork = []
        turn(startedAgo: 42)
        model.sessions[0].messages.removeLast()
        model.sessions[0].tools.removeLast()
        model.sessions[0].tools[4].state = .working
        model.sessions[0].tools[4].finishedAt = nil
        model.sessions[0].turnEndedAt = [:]
        model.sessions[0].changes = []
        model.sessions[0].runtimeID = "preview"
        model.sessions[0].state = .working
        model.sessions[0].parentTurnComplete = false
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-worked-live", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-worked-live", output: output)
    }

    /// An agent's page: ready with a chosen model and effort, unfolded, one provider, not
    /// connected yet, failed and waiting to reconnect; and the agents in Settings.
    @MainActor static func renderSetup(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("setup.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0, leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size
        func key(_ runtime: RuntimeKind) -> ModelCatalogKey { ModelCatalogKey(route: RuntimeRoute(runtime: runtime), cwd: model.workspacePath) }
        model.modelCatalogs[key(.hermes)] = .hermes(["provider": "claude", "model": "claude-opus-5-6[1m]", "reasoning_efforts": ["low", "medium", "high"], "providers": [
            ["slug": "claude", "name": "Claude Code (subscription)", "models": ["claude-opus-5-6[1m]", "claude-sonnet-5-6[1m]"]],
            ["slug": "openai-codex", "name": "ChatGPT or Codex Subscription", "models": ["gpt-6.3-astra"]]]])
        model.modelCatalogs[key(.codex)] = .codex(config: ["model": "gpt-6.3-astra"], rows: [["model": "gpt-6.3-astra", "displayName": "GPT-6.3 Astra",
            "supportedReasoningEfforts": [["reasoningEffort": "medium"], ["reasoningEffort": "high"]], "defaultReasoningEffort": "medium"]])
        model.setStartingModel(RuntimeModelChoice(model: "claude-sonnet-5-6[1m]", provider: "claude", reasoningEffort: "high"), for: key(.hermes).route)
        func page(_ runtime: RuntimeKind, _ name: String, connected: Bool = false, message: String = RuntimeRouter.connectsOnDemand) throws {
            (model.connection, model.connectionMessage) = (connected, message)
            model.page = .runtimeSetup(runtime)
            try render(UnifiedNotchView(model: model), size: compact, name: name, output: output)
        }
        try page(.hermes, "setup-ready")
        try page(.codex, "setup-connected", connected: true, message: "Codex connected")
        try page(.claude, "setup-found")
        try page(.openclaw, "setup-missing")
        try page(.claude, "setup-failed", message: "Claude Code is signed out. Run claude auth login in Terminal, then check again.")
        try render(RuntimeSetupView(model: model, runtime: .hermes, showsDetails: true).padding(20)
            .frame(width: 560, height: 640, alignment: .top)
            .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 640), name: "setup-details", output: output)
        (model.connection, model.connectionMessage) = (false, RuntimeRouter.connectsOnDemand)
        for width: CGFloat in [560, 252] {
            try render(SettingsContent(model: model, inNotch: true).padding(20)
                .frame(width: width, height: 3200, alignment: .top)
                .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: width, height: 3200), name: "settings-agents-\(Int(width))", output: output)
        }
        model.setStartingModel(RuntimeModelChoice(model: "claude-retired", provider: "claude"), for: key(.hermes).route)
        try page(.hermes, "setup-model-gone")
    }

    /// The permission chooser and a settings row's explanation, under the row and above one near the page's end.
    @MainActor static func renderControls(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("controls.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        model.showPermissionModes = true
        model.sessions[0].runtime = .codex
        model.sessions[0].profileID = RuntimeRoute.defaultProfile(.codex)
        func permissions(_ name: String) throws {
            try render(ModelControlsView(model: model, choosingPermissions: true).padding(20)
                .frame(width: 560, height: 330, alignment: .bottom).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 330), name: name, output: output)
        }
        try permissions("permissions-default")
        model.sessions[0].permissionMode = .autoEdit
        try permissions("permissions-auto-edit")
        model.sessions[0].permissionMode = .fullAccess
        try permissions("permissions-full-access")
        for (name, last) in [("settings-info", false), ("settings-info-above", true)] {
            let explained = SettingsRow("Let other apps use your sessions", divider: true) {
                Toggle("Let other apps use your sessions", isOn: .constant(true)).toggleStyle(NotchSwitchStyle())
            }.anchorPreference(key: SettingsInfoKey.self, value: .bounds) { SettingsInfo(text: "Apps on this Mac, such as Claude Desktop or Cursor, can read your sessions and send messages to them. Each one needs a token you create. They can't approve anything for you.", row: $0) }
            let plain = ForEach(["Let agents work together", "Continue after a usage limit", "Keep the Mac awake while agents work"], id: \.self) { title in
                SettingsRow(title, divider: true) { Toggle(title, isOn: .constant(true)).toggleStyle(NotchSwitchStyle()) }
            }
            try render(VStack(spacing: 0) {
                SettingsGroup("Work") { if last { plain; explained } else { explained; plain } }
                Spacer(minLength: 0)
            }.frame(height: last ? 192 : 230).settingsInfo().padding(20)
                .frame(width: 560, height: 270, alignment: .top).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 270), name: name, output: output)
        }
    }

    /// Markdown tables in an answer, a deny reason on a Claude approval, and Find
    /// in the full-session window selecting a call inside a folded turn.
    /// Settings → Let other apps use your sessions: a new token with its snippets, the
    /// client list with one client's setup and a moved port, naming a new
    /// client, and a message an outside client sent.
    @MainActor static func renderOutsideClients(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("outside.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        model.outsideClientsEnabled = true
        // Let the real loopback start settle, then show a fixed URL.
        while model.outsideURL == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        model.outsideURL = URL(string: "http://127.0.0.1:52817/mcp")
        func settings(_ view: OutsideClientsSettingsView, name: String, height: CGFloat = 1100) throws {
            for width: CGFloat in [560, 252] {
                try render(SettingsGroup("Composer") {
                    SettingsRow("Let other apps use your sessions", symbol: "point.3.connected.trianglepath.dotted", tint: .purple) {
                        Toggle("Let other apps use your sessions", isOn: .constant(true)).toggleStyle(NotchSwitchStyle())
                    }
                    view
                }.padding(20)
                    .frame(width: width, height: height, alignment: .top)
                    .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text)
                    .environment(\.colorScheme, .dark),
                    size: NSSize(width: width, height: height), name: "\(name)-\(Int(width))", output: output)
            }
        }
        model.createOutsideClient(name: "Claude Desktop")
        try settings(OutsideClientsSettingsView(model: model), name: "outside-clients-token", height: 1500)
        model.revealedOutsideToken = nil
        model.createOutsideClient(name: "Codex")
        model.revealedOutsideToken = nil
        model.outsideClients[0].lastUsedAt = Date().addingTimeInterval(-7200)
        preferences.set(41_000, forKey: OutsideClients.seenPortKey)
        model.outsideURL = URL(string: "http://127.0.0.1:52817/mcp")
        try settings(OutsideClientsSettingsView(model: model, selected: model.outsideClients[1].id), name: "outside-clients-setup", height: 1300)
        try settings(OutsideClientsSettingsView(model: model, naming: "Cursor"), name: "outside-clients-naming", height: 600)
        model.sessions[0].title = "Release checklist"
        model.sessions[0].messages = [
            ChatMessage(id: "ask", role: "user", text: "Draft the release checklist.", turnID: "ask"),
            ChatMessage(id: "draft", role: "assistant", text: "Here is a first checklist: build, notarize, tag.", turnID: "ask"),
            ChatMessage(id: "outside", role: "user", text: "Add a step for the changelog.", turnID: "outside", kind: ChatMessage.agentMessage, from: "Claude Desktop"),
            ChatMessage(id: "reply", role: "assistant", text: "Added: update the changelog before tagging.", turnID: "outside")]
        model.sessions[0].state = .finished
        model.currentID = model.sessions[0].id
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: model.sessionIndicators.count)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        model.page = .session
        try render(UnifiedNotchView(model: model), size: model.geometry!.expandedFrame.size, name: "outside-clients-message", output: output)
        try render(FullSessionView(model: model), size: NSSize(width: 900, height: 660), name: "outside-clients-message-full", output: output)
    }

    @MainActor static func renderTranscript(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("transcript.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let start = Date().addingTimeInterval(-900)
        func at(_ second: Double) -> Date { start.addingTimeInterval(second) }
        let table = """
        The flaky runs line up with the slow runners:

        | Runner | Runs | Failures | Median hover delay |
        |:-------|-----:|---------:|:------------------:|
        | `macos-14` | 40 | 0 | 150 ms |
        | `macos-14-large` | 40 | 8 | **212 ms** |
        | Self-hosted \\| M1 | 20 | 1 | 160 ms |

        | Change | File | Why |
        |---|---|---|
        | Injected clock | `Sources/NotchCompanion/NotchControls.swift` | The hover delay reads an injected clock, so tests advance it instead of sleeping for real time on a runner that may be slow |
        | Advanced in test | `Tests/NotchCompanionTests/NotchControlsTests.swift` | No wall-clock sleep |

        The suite passed 50 runs in a row locally.
        """
        model.sessions[0].messages = [
            ChatMessage(id: "fix", role: "user", text: "NotchControlsTests is flaky on CI. Find out why and fix it.", createdAt: at(0), turnID: "fix"),
            ChatMessage(id: "look", role: "assistant", text: "I'll read the flaky test and the hover code first.", createdAt: at(2), turnID: "fix"),
            ChatMessage(id: "answer", role: "assistant", text: table, createdAt: at(128), turnID: "fix")]
        model.sessions[0].tools = [
            ToolActivity(id: "read", name: "read_file", detail: "Tests/NotchCompanionTests/NotchControlsTests.swift", state: .finished, startedAt: at(4), finishedAt: at(4.3), turnID: "fix"),
            ToolActivity(id: "log", name: "terminal", detail: "gh run view 4182 --log-failed", state: .finished, startedAt: at(9), finishedAt: at(27), turnID: "fix"),
            ToolActivity(id: "test", name: "terminal", detail: "swift test --filter NotchControlsTests", state: .finished, startedAt: at(50), finishedAt: at(126), turnID: "fix")]
        model.sessions[0].turnEndedAt = ["fix": at(134)]
        model.sessions[0].runtime = .claude
        model.sessions[0].title = "Fix the flaky hover test"
        model.sessions[0].workspacePath = "/tmp/Notch"
        model.sessions[0].state = .finished
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0, leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size, full = NSSize(width: 900, height: 660)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-table", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-table", output: output)
        try render(MarkdownContentView(text: table).padding(20).frame(width: 420).background(Color.black)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 420, height: 400), name: "markdown-table-narrow", output: output)
        // Find: the newest of two matching calls sits inside the folded turn, which unfolds.
        try render(FullSessionView(model: model, findQuery: "terminal"), size: full, name: "full-find-folded", output: output, settle: 0.6)
        model.expandedWork = []
        try render(FullSessionView(model: model, findQuery: "no such text"), size: full, name: "full-find-none", output: output)
        model.expandedWork = []
        model.sessions[0].runtimeID = "preview"
        model.sessions[0].state = .waiting
        model.requests = [PendingRequest(id: "claude-deny", kind: .approval, title: "Claude Code needs permission",
            detail: "Bash: rm -rf .build\nRemove the build folder to force a clean build", choices: ["once", "deny"],
            sessionID: "preview", acceptsDenyReason: true)]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-approval-reason", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-approval-reason", output: output)
    }

    /// Compact and Start fresh in the context bubble, their transcript rows, a
    /// limit-stopped turn with Resume at reset, and the scheduled resume above the composer.
    @MainActor static func renderSessionOps(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("session-ops.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let start = Date().addingTimeInterval(-3_600)
        func at(_ second: Double) -> Date { start.addingTimeInterval(second) }
        model.sessions[0].runtime = .codex
        model.sessions[0].profileID = RuntimeRoute.defaultProfile(.codex)
        model.sessions[0].title = "Speed up the test suite"
        model.sessions[0].workspacePath = "/tmp/Notch"
        model.sessions[0].storedID = "thread"
        model.sessions[0].state = .finished
        model.sessions[0].runtimeInfo = RuntimeSessionInfo(model: "gpt-5", context: RuntimeContextUsage(used: 172_000, limit: 200_000))
        model.sessions[0].messages = [
            ChatMessage(id: "u1", role: "user", text: "Find the slowest tests and make them faster.", createdAt: at(0), turnID: "u1"),
            ChatMessage(id: "a1", role: "assistant", text: "The three slowest tests waited on real timers. They now advance an injected clock; the suite runs in 41 s instead of 2:10.", createdAt: at(300), turnID: "u1"),
            ChatMessage(id: "c1", role: "system", text: "The user wants a faster test suite. Timer-based tests in NotchControlsTests and IslandTierTests now use an injected clock. Next: parallelize the integration tests.", createdAt: at(320), kind: ChatMessage.contextCompacted),
            ChatMessage(id: "u2", role: "user", text: "Now parallelize the integration tests.", createdAt: at(400), turnID: "u2"),
            ChatMessage(id: "a2", role: "assistant", text: "Integration tests run in four parallel workers; each gets its own temporary storage.", createdAt: at(700), turnID: "u2"),
            ChatMessage(id: "fresh", role: "system", text: "", createdAt: at(800), kind: ChatMessage.newSession),
            ChatMessage(id: "u3", role: "user", text: "Write release notes for these changes.", createdAt: at(900), turnID: "u3")]
        model.sessions[0].tools = [
            ToolActivity(id: "t1", name: "terminal", detail: "swift test --parallel", state: .finished, startedAt: at(420), finishedAt: at(690), turnID: "u2")]
        model.sessions[0].turnEndedAt = ["u1": at(310), "u2": at(710), "u3": at(905)]
        model.sessions[0].turnOutcome = ["u1": .finished, "u2": .finished, "u3": .failed]
        model.sessions[0].earlierStoredIDs = ["earlier-thread"]
        // Reset at 3:40 PM on the fixture's day, so captures stay stable.
        let reset = Calendar.app.date(bySettingHour: 15, minute: 40, second: 0, of: Date()) ?? Date()
        model.sessions[0].limitResets = ["u3": reset]
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0, leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size, full = NSSize(width: 900, height: 660)
        func bubble(_ name: String) throws {
            try render(ModelControlsView(model: model, showingContext: true).padding(20)
                .frame(width: 340, height: 230, alignment: .bottom).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 340, height: 230), name: name, output: output)
        }
        try bubble("session-ops-bubble")
        model.compactingSessionIDs = [model.sessions[0].id]
        try bubble("session-ops-bubble-compacting")
        model.compactingSessionIDs = []
        model.sessions[0].runtime = .opencode
        try bubble("session-ops-bubble-start-fresh-only")
        model.sessions[0].runtime = .codex
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-limit-reached", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-limit-reached", output: output)
        model.expandedWork = ["marker:c1"]
        model.sessions[0].messages.removeLast()
        model.sessions[0].messages.removeLast()
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-context-compacted", output: output)
        model.expandedWork = []
        model.sessions[0].messages.append(contentsOf: [
            ChatMessage(id: "fresh", role: "system", text: "", createdAt: at(800), kind: ChatMessage.newSession),
            ChatMessage(id: "u3", role: "user", text: "Write release notes for these changes.", createdAt: at(900), turnID: "u3")])
        model.sessions[0].queuedSends = [QueuedSend(id: "resume", text: QueuedSend.resumeText, notBefore: reset, resumesTurnID: "u3")]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-resume-scheduled", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-resume-scheduled", output: output)
        model.sessions[0].queuedSends = []
        model.sessions[0].limitResets = [:]
        model.sessions[0].turnOutcome["u3"] = .interrupted
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-turn-stopped", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-turn-stopped", output: output)
    }

    /// Goals: the Goal overlay new, active and paused at its cap; a goal turn working with
    /// its footer line; and the Goal reached row.
    @MainActor static func renderGoals(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("goals.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let start = Date().addingTimeInterval(-3_600)
        func at(_ second: Double) -> Date { start.addingTimeInterval(second) }
        let objective = "Every test in the suite passes on a clean checkout, with no skipped tests."
        var goal = SessionGoal(objective: objective, cap: 10, limit: 10, turns: 3)
        model.sessions[0].runtime = .codex
        model.sessions[0].profileID = RuntimeRoute.defaultProfile(.codex)
        model.sessions[0].title = "Make the suite green"
        model.sessions[0].workspacePath = "/tmp/Notch"
        model.sessions[0].storedID = "thread"
        model.sessions[0].state = .finished
        model.sessions[0].runtimeInfo = RuntimeSessionInfo(model: "gpt-5", context: RuntimeContextUsage(used: 64_000, limit: 200_000))
        let first = goal.startText, next = goal.continueText
        model.sessions[0].messages = [
            ChatMessage(id: "g1", role: "user", text: first, createdAt: at(0), turnID: "g1", kind: ChatMessage.goal),
            ChatMessage(id: "a1", role: "assistant", text: "Fixed the two snapshot tests; the timer test still fails.", createdAt: at(300), turnID: "g1"),
            ChatMessage(id: "g2", role: "user", text: next, createdAt: at(320), turnID: "g2", kind: ChatMessage.goal),
            ChatMessage(id: "a2", role: "assistant", text: "The timer test now uses an injected clock. Two integration tests are still skipped.", createdAt: at(700), turnID: "g2"),
            ChatMessage(id: "g3", role: "user", text: next, createdAt: at(720), turnID: "g3", kind: ChatMessage.goal)]
        model.sessions[0].tools = [
            ToolActivity(id: "t1", name: "terminal", detail: "swift test", state: .finished, startedAt: at(20), finishedAt: at(290), turnID: "g1"),
            ToolActivity(id: "t2", name: "terminal", detail: "swift test --filter Timer", state: .finished, startedAt: at(340), finishedAt: at(690), turnID: "g2")]
        model.sessions[0].turnEndedAt = ["g1": at(310), "g2": at(710)]
        model.sessions[0].turnOutcome = ["g1": .finished, "g2": .finished]
        goal.turnID = "g3"
        model.sessions[0].goal = goal
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0, leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size, full = NSSize(width: 900, height: 660)
        func overlay(_ name: String) throws {
            try render(ModelControlsView(model: model, choosingGoal: true).padding(20)
                .frame(width: 400, height: 300, alignment: .bottom).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 400, height: 300), name: name, output: output)
        }
        try overlay("goal-overlay-active")
        model.sessions[0].goal?.pause = .cap
        model.sessions[0].goal?.turns = 10
        try overlay("goal-overlay-cap")
        model.sessions[0].goal = nil
        try overlay("goal-overlay-new")

        // The third goal turn is running.
        model.sessions[0].goal = goal
        model.sessions[0].state = .working
        model.sessions[0].parentTurnComplete = false
        model.sessions[0].runtimeID = "live"
        model.sessions[0].messages.append(ChatMessage(id: "a3", role: "assistant", text: "Un-skipping the integration tests.", createdAt: at(760), turnID: "g3"))
        model.sessions[0].tools.append(ToolActivity(id: "t3", name: "terminal", detail: "swift test --filter Integration", state: .working, startedAt: at(780), turnID: "g3"))
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-goal-working", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-goal-working", output: output)

        model.sessions[0].state = .finished
        model.sessions[0].parentTurnComplete = true
        model.sessions[0].runtimeID = nil
        model.sessions[0].tools[2].state = .finished
        model.sessions[0].tools[2].finishedAt = at(1_100)
        model.sessions[0].turnEndedAt["g3"] = at(1_120)
        model.sessions[0].turnOutcome["g3"] = .finished
        model.sessions[0].messages[5].text = "Both integration tests run again and pass.\n\nAll 412 tests pass on a clean checkout; none are skipped.\n\nGOAL COMPLETE"
        model.sessions[0].messages.append(ChatMessage(id: "reached", role: "system", text: "All 412 tests pass on a clean checkout; none are skipped.",
                                                      createdAt: at(1_121), kind: ChatMessage.goalReached))
        model.sessions[0].goal = nil
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-goal-reached", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-goal-reached", output: output)
    }

    /// A Claude parent with a native subagent and an app-owned Codex child, the
    /// child's own conversation, and the parent's Delegation result row.
    @MainActor static func renderDelegation(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("delegation.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let ask = ChatMessage(id: "turn", role: "user", text: "Ship the parser fix, and have Codex review it.", turnID: "turn")
        let result = ChatMessage(id: "wake", role: "user", text: """
        Delegated task "Review the parser fix" (taskId 3f2a9c1e-6b0d-4a51-9e2f-8c7d1b4a0e65, sessionId child, Codex, review) completed.

        Two findings: the empty-input branch skips the error, and `parse(_:)` lacks a test for trailing commas.
        """, turnID: "wake", kind: ChatMessage.delegationResult)
        var parent = CompanionSession(id: "parent", runtimeID: "live-parent", title: "Parser fix", state: .working,
            messages: [ask, ChatMessage(role: "assistant", text: "Fixed the parser and asked Codex for a review.", turnID: "turn"),
                       ChatMessage(id: "notice", role: "user", text: "Delegated task \"Review the parser fix\" (taskId 3f2a9c1e…, sessionId child) asks:\n\n- Should trailing commas be accepted? (Yes / No)\n\nRead it with pending_request_read and answer with pending_request_respond. If you cannot answer it, ask the user.", turnID: "notice", kind: ChatMessage.delegationNotice),
                       ChatMessage(role: "assistant", text: "Answered: yes, trailing commas are accepted.", turnID: "notice"), result,
                       ChatMessage(role: "assistant", text: "Addressing both findings now.", turnID: "wake")],
            workspacePath: "/tmp/Parser")
        parent.runtime = .claude
        parent.parentTurnComplete = false
        parent.tools = [ToolActivity(id: "delegate", name: "mcp__notch__delegate_task", detail: "Review the parser fix", state: .finished, turnID: "turn")]
        // The delegating turn's card, with the child's own edit, stays open while its result is handled.
        parent.changes = [TurnChanges(id: "turn", workspace: "/tmp/Parser", source: .agent,
            files: [ChangedFile(path: "Sources/Parser.swift", additions: 6, deletions: 2)],
            delegated: [TurnChanges(id: "child", workspace: "/tmp/Parser", files: [ChangedFile(path: "Notes/parser-review.md", kind: "Added", additions: 9)],
                                    label: "Review the parser fix · Codex")])]
        var child = CompanionSession(id: "child", title: "Review the parser fix", state: .finished,
            messages: [ChatMessage(id: "task", role: "user", text: "Act as the review sub-agent for this task.\n\nReview the parser fix in Sources/Parser.swift.", turnID: "task"),
                       ChatMessage(role: "assistant", text: "Two findings: the empty-input branch skips the error, and `parse(_:)` lacks a test for trailing commas.", turnID: "task")],
            workspacePath: "/tmp/Parser")
        child.runtime = .codex
        child.parentSessionID = "parent"
        child.delegation = DelegationRecord(taskID: "3f2a9c1e", role: "review", wokenCompletionID: "done", wakeMessageID: "wake")
        child.completionID = "done"
        parent.agents = [ChildAgent(id: "native", title: "Explore test fixtures", state: .finished, turnID: "turn"),
                         ChildAgent(id: "delegation:3f2a9c1e", title: child.title, state: .finished, turnID: "turn", sessionID: "child", runtime: .codex, role: "review"),
                         ChildAgent(id: "delegation:7c1d", title: "Benchmark the tokenizer", state: .working, turnID: "wake", sessionID: "child-2", runtime: .pi, role: "test")]
        var running = CompanionSession(id: "child-2", title: "Benchmark the tokenizer", state: .working, messages: [], workspacePath: "/tmp/Parser")
        running.runtime = .pi
        running.parentSessionID = "parent"
        running.delegation = DelegationRecord(taskID: "7c1d", role: "test")
        model.sessions = [parent, child, running]
        model.currentID = "parent"
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: model.sessionIndicators.count)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        model.page = .team
        try render(UnifiedNotchView(model: model), size: compact, name: "delegation-team", output: output)
        try render(FullSessionView(model: model, tab: "Team"), size: full, name: "delegation-team-full", output: output)
        model.page = .session

        try render(UnifiedNotchView(model: model), size: compact, name: "delegation-result", output: output)
        try render(FullSessionView(model: model), size: full, name: "delegation-result-full", output: output)
        model.openDelegatedSession("child")
        try render(UnifiedNotchView(model: model), size: compact, name: "delegation-child", output: output)
        model.selectSession("parent")
        model.delegationWaits = ["parent": 1]
        try render(UnifiedNotchView(model: model), size: compact, name: "delegation-waiting", output: output)
    }

    /// Fork from here beside Quote in reply, a fork's “Forked from” header, the composer's
    /// side chat control, a side chat with Bring back and Close, and its row in the parent's team.
    @MainActor static func renderFork(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("fork.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let ask = ChatMessage(id: "ask", role: "user", text: "Why does the parser reject trailing commas?", turnID: "ask")
        let answer = ChatMessage(id: "why", role: "assistant", text: "The tokenizer ends a list at the first comma that has no value after it, so `[1, 2,]` reads as an error.", turnID: "ask")
        let fix = ChatMessage(id: "fix", role: "user", text: "Accept them, and add a test.", turnID: "fix")
        let done = ChatMessage(id: "done", role: "assistant", text: "Done: the tokenizer now skips one trailing comma, and `ParserTests` covers lists and objects.", turnID: "fix")
        var parent = CompanionSession(id: "parent", runtimeID: "live", storedID: "thread", title: "Parser fix", state: .finished,
                                      messages: [ask, answer, fix, done], workspacePath: "/tmp/Parser")
        parent.runtime = .codex
        parent.turnEndedAt = ["ask": Date(), "fix": Date()]
        parent.completionID = "seen"
        parent.acknowledgedCompletionID = "seen"
        model.sessions = [parent]
        model.currentID = "parent"
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: model.sessionIndicators.count)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        model.page = .session
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        ConversationHistoryView.revealsHoverControls = true
        try render(UnifiedNotchView(model: model), size: compact, name: "fork-answer", output: output)
        try render(FullSessionView(model: model), size: full, name: "fork-answer-full", output: output)
        ConversationHistoryView.revealsHoverControls = false

        var fork = CompanionSession(id: "fork", runtimeID: "live-fork", storedID: "thread-fork", title: "Parser fix",
                                    messages: [ask, answer], workspacePath: "/tmp/Parser")
        fork.runtime = .codex
        fork.turnEndedAt = ["ask": Date()]
        fork.forkedFrom = ForkRecord(sourceSessionID: "parent", sourceTitle: "Parser fix", sourceStoredID: "thread", userMessageIDs: ["ask"], latest: false)
        model.sessions.insert(fork, at: 0)
        model.currentID = "fork"
        try render(UnifiedNotchView(model: model), size: compact, name: "fork-session", output: output)
        try render(FullSessionView(model: model), size: full, name: "fork-session-full", output: output)

        var chat = CompanionSession(id: "chat", runtimeID: "live-chat", storedID: "thread-chat", title: "Side chat", state: .finished,
                                    messages: [ask, answer, fix, done,
                                               ChatMessage(id: "side-ask", role: "user", text: "Could the skip hide a real typo?", turnID: "side-ask"),
                                               ChatMessage(id: "side-answer", role: "assistant", text: "Only a doubled comma, `[1,,]`, which still fails: the skip takes one comma before a closing bracket.", turnID: "side-ask")],
                                    workspacePath: "/tmp/Parser")
        chat.runtime = .codex
        chat.parentSessionID = "parent"
        chat.turnEndedAt = ["ask": Date(), "fix": Date(), "side-ask": Date()]
        chat.forkedFrom = ForkRecord(sourceSessionID: "parent", sourceTitle: "Parser fix", sourceStoredID: "thread", userMessageIDs: ["fix"], latest: true)
        model.sessions.append(chat)
        model.sessions[model.sessions.firstIndex { $0.id == "parent" }!].agents = [
            ChildAgent(id: "side-chat:chat", title: "Side chat", state: .finished, turnID: "side-chat:chat", sessionID: "chat", runtime: .codex, role: "side chat")]
        model.currentID = "chat"
        try render(UnifiedNotchView(model: model), size: compact, name: "side-chat", output: output)
        try render(FullSessionView(model: model), size: full, name: "side-chat-full", output: output)
        model.sessions[model.sessions.firstIndex { $0.id == "parent" }!].queuedSends = [
            QueuedSend(id: model.bringBackAnswer(chat)!.id, text: "From side chat:\n\n…", kind: ChatMessage.sideChatMessage)]
        try render(UnifiedNotchView(model: model), size: compact, name: "side-chat-brought-back", output: output)
        model.sessions[model.sessions.firstIndex { $0.id == "parent" }!].queuedSends = []
        model.sessions[model.sessions.firstIndex { $0.id == "parent" }!].messages.append(
            ChatMessage(id: "relayed", role: "user", text: "From side chat:\n\n" + chat.messages.last!.text, turnID: "relayed", kind: ChatMessage.sideChatMessage))
        model.selectSession("parent")
        try render(UnifiedNotchView(model: model), size: compact, name: "side-chat-relayed", output: output)
        try render(FullSessionView(model: model), size: full, name: "side-chat-relayed-full", output: output)
        model.page = .team
        try render(UnifiedNotchView(model: model), size: compact, name: "side-chat-team", output: output)
    }

    /// Edit from here on your own messages (not the first, whose kept answer Claude Code lacks), disabled while
    /// a child works, and the composer after a rewind with the message and its file back ahead of a newer draft.
    @MainActor static func renderRewind(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("rewind.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let spec = temporary.appendingPathComponent("grammar.md")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        try Data("grammar".utf8).write(to: spec)
        var fix = ChatMessage(id: "fix", role: "user", text: "Accept them, and add a test.\n\nAttached: grammar.md", turnID: "fix")
        fix.attachments = [Attachment(url: spec)]
        var parent = CompanionSession(id: "parent", runtimeID: "live", storedID: "8a7c9e3d-1f2b-4c5d-8e9f-0a1b2c3d4e5f", title: "Parser fix", state: .finished,
            messages: [ChatMessage(id: "ask", role: "user", text: "Why does the parser reject trailing commas?", turnID: "ask"),
                       ChatMessage(id: "why", role: "assistant", text: "The tokenizer ends a list at the first comma that has no value after it, so `[1, 2,]` reads as an error.",
                                   turnID: "ask", nativeID: "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"),
                       fix,
                       ChatMessage(id: "done", role: "assistant", text: "Done: the tokenizer now skips one trailing comma, and `ParserTests` covers lists and objects.", turnID: "fix")],
            workspacePath: "/tmp/Parser")
        parent.runtime = .claude
        parent.turnEndedAt = ["ask": Date(), "fix": Date()]
        parent.completionID = "seen"
        parent.acknowledgedCompletionID = "seen"
        model.sessions = [parent]
        model.currentID = "parent"
        model.connection = true
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: model.sessionIndicators.count)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        model.page = .session
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        ConversationHistoryView.revealsHoverControls = true
        try render(UnifiedNotchView(model: model), size: compact, name: "edit-from-here", output: output)
        try render(FullSessionView(model: model), size: full, name: "edit-from-here-full", output: output)
        model.sessions[0].queuedSends = [QueuedSend(id: "later", text: "Then update the changelog.")]
        try render(UnifiedNotchView(model: model), size: compact, name: "edit-from-here-blocked", output: output)
        model.sessions[0].queuedSends = []
        ConversationHistoryView.revealsHoverControls = false
        model.sessions[0].draft = "Also cover nested lists."
        model.applyRewind("parent", at: model.rewindPoint("fix", in: model.sessions[0])!, result: ["resume_at": "1b2c3d4e-5f6a-4b7c-8d9e-0f1a2b3c4d5e"])
        try render(UnifiedNotchView(model: model), size: compact, name: "edit-from-here-rewound", output: output)
        try render(FullSessionView(model: model), size: full, name: "edit-from-here-rewound-full", output: output)
    }

    /// A Git draft's Local / New worktree choice, its base-branch picker, a failed
    /// creation, and a started worktree session's branch chip, from a temporary repository.
    @MainActor static func renderWorktree(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("worktree.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let repository = temporary.appendingPathComponent("notch-companion")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        func git(_ arguments: [String]) throws {
            _ = try WorkspaceChanges.run(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false",
                                          "-c", "core.hooksPath=/dev/null"] + arguments, at: repository.path, reportingErrors: true)
        }
        try Data("fixture".utf8).write(to: repository.appendingPathComponent("README.md"))
        try git(["init", "-q", "-b", "main"]); try git(["add", "."]); try git(["commit", "-q", "-m", "Initial"])
        for branch in ["feature/login-form", "fix/parser-trailing-commas", "docs/worktrees"] { try git(["branch", branch]) }
        for remote in ["origin/main", "origin/release-2026.11"] { try git(["update-ref", "refs/remotes/" + remote, "main"]) }
        let folder = repository.path
        model.gitBranches[folder] = GitBranches.read(folder)
        model.sessions[0].runtime = .codex
        model.sessions[0].workspacePath = folder
        model.currentID = model.sessions[0].id
        model.connection = true
        model.connectionMessage = "Codex connected"
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: 0)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        model.page = .session
        try render(UnifiedNotchView(model: model), size: compact, name: "worktree-draft-local", output: output)
        model.setWorktreeBase("main", for: model.sessions[0].id)
        try render(UnifiedNotchView(model: model), size: compact, name: "worktree-draft-new", output: output)
        try render(FullSessionView(model: model), size: full, name: "worktree-draft-new-full", output: output)
        // The open picker over the panel's width, outlined so any overflow shows.
        for (width, name) in [(CGFloat(520), "worktree-picker"), (296, "worktree-picker-narrow")] {
            try render(DraftDestinationView(model: model, session: model.sessions[0], choosingWorkspace: true)
                .frame(width: width, height: 360).border(Color.red.opacity(0.6), width: 0.5).padding(20)
                .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: width + 40, height: 400), name: name, output: output)
        }
        model.draft = "Fix the login form validation."
        model.errorMessage = "Git could not create a worktree from main: fatal: a branch named 'notch/fix-the-login-form-1a2b3c4d' already exists"
        try render(UnifiedNotchView(model: model), size: compact, name: "worktree-draft-error", output: output)
        model.errorMessage = nil
        // Started: its branch in the folder chip, grouped under the folder it branched from.
        let checkout = model.worktreesDirectory.appendingPathComponent("notch-companion-1a2b3c4d/fix-the-login-form-1a2b3c4d").path
        var started = CompanionSession(id: "worktree", runtimeID: "live-worktree", title: "Fix the login form validation", state: .finished,
            messages: [ChatMessage(id: "turn", role: "user", text: "Fix the login form validation.", turnID: "turn"),
                       ChatMessage(role: "assistant", text: "The form now rejects an empty password before submitting.", turnID: "turn")],
            workspacePath: checkout)
        started.runtime = .codex
        started.storedID = "native-worktree"
        started.worktree = SessionWorktree(repository: folder, project: folder, branch: "notch/fix-the-login-form-1a2b3c4d", path: checkout,
                                           kept: "It has uncommitted changes.")
        var local = CompanionSession(id: "local", title: "Update the README", state: .finished, workspacePath: folder)
        local.runtime = .claude
        model.sessions = [started, local]
        model.currentID = "worktree"
        try render(UnifiedNotchView(model: model), size: compact, name: "worktree-session", output: output)
        try render(FullSessionView(model: model), size: full, name: "worktree-session-full", output: output)
        model.page = .sessions
        try render(UnifiedNotchView(model: model), size: compact, name: "worktree-sessions-list", output: output)
    }

    /// The latest finished turn's change card with Commit, Push and Open pull request, from a temporary
    /// repository whose branch has a GitHub remote: idle, each inline form, a hook error, a linked pull request and busy.
    @MainActor static func renderGitActions(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("git.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let repository = temporary.appendingPathComponent("fix-the-login-form-1a2b3c4d")
        try FileManager.default.createDirectory(at: repository.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        func git(_ arguments: [String]) throws {
            _ = try WorkspaceChanges.run(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false",
                                          "-c", "core.hooksPath=/dev/null"] + arguments, at: repository.path, reportingErrors: true)
        }
        try Data("fixture\n".utf8).write(to: repository.appendingPathComponent("Sources/LoginForm.swift"))
        try git(["init", "-q", "-b", "main"]); try git(["add", "."]); try git(["commit", "-q", "-m", "Validate the login form"])
        try git(["remote", "add", "origin", "https://github.com/example/notch-companion.git"])
        try git(["update-ref", "refs/remotes/origin/main", "main"])
        try git(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"])
        try git(["checkout", "-q", "-b", "notch/fix-the-login-form-1a2b3c4d"])
        try git(["update-ref", "refs/remotes/origin/notch/fix-the-login-form-1a2b3c4d", "HEAD"])
        try Data("fixture\nvalidated\n".utf8).write(to: repository.appendingPathComponent("Sources/LoginForm.swift"))
        try Data("test\n".utf8).write(to: repository.appendingPathComponent("Sources/LoginFormTests.swift"))
        let folder = repository.path
        var session = CompanionSession(id: "git", runtimeID: "live-git", title: "Fix the login form validation", state: .finished,
            messages: [ChatMessage(id: "turn", role: "user", text: "Fix the login form validation.", turnID: "turn"),
                       ChatMessage(role: "assistant", text: "The form now rejects an empty password before submitting.", turnID: "turn")],
            workspacePath: folder)
        session.runtime = .codex
        session.storedID = "native-git"
        session.worktree = SessionWorktree(repository: folder, project: folder, branch: "notch/fix-the-login-form-1a2b3c4d", path: folder, base: "main")
        session.changes = [WorkspaceChanges.capture(WorkspaceChanges.baseline(workspace: folder, turnID: "turn"))]
        model.sessions = [session]
        model.currentID = "git"
        model.connection = true
        model.connectionMessage = "Codex connected"
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: 0)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        model.page = .session
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        let controller = model.gitActions(for: "git")
        controller.repository = GitActions.read(folder)
        func both(_ name: String) throws {
            try render(UnifiedNotchView(model: model), size: compact, name: name, output: output)
            try render(FullSessionView(model: model), size: full, name: name + "-full", output: output)
        }
        try both("git-actions")
        controller.form = .commit
        controller.excluded = ["Sources/LoginFormTests.swift"]
        controller.message = "Reject an empty password in the login form\n\n- Modified Sources/LoginForm.swift"
        try both("git-actions-commit")
        controller.error = "lint: Sources/LoginForm.swift:2: trailing whitespace\nhusky - pre-commit script failed (code 1)"
        try render(UnifiedNotchView(model: model), size: compact, name: "git-actions-error", output: output)
        controller.error = nil
        // Pushing the default branch asks first.
        try git(["checkout", "-q", "main"])
        controller.repository = GitActions.read(folder)
        controller.form = .confirmPush
        try render(UnifiedNotchView(model: model), size: compact, name: "git-actions-push", output: output)
        try git(["checkout", "-q", "notch/fix-the-login-form-1a2b3c4d"])
        controller.repository = GitActions.read(folder)
        controller.form = .pullRequest
        controller.title = "Validate the login form"
        controller.base = "main"
        controller.body = "- Validate the login form\n- Reject an empty password in the login form"
        try both("git-actions-pr")
        controller.form = nil
        controller.notice = "Pushed notch/fix-the-login-form-1a2b3c4d to origin."
        model.update("git") { $0.pullRequest = "https://github.com/example/notch-companion/pull/42" }
        try both("git-actions-linked")
        controller.notice = nil
        model.backgroundSubmissions.insert("git")
        try render(UnifiedNotchView(model: model), size: compact, name: "git-actions-busy", output: output)
        model.backgroundSubmissions.remove("git")
        // Watching: the eye before the link stops it.
        model.update("git") { $0.pullRequestWatch = PullRequestWatch(url: "https://github.com/example/notch-companion/pull/42") }
        try both("git-actions-watching")
        model.update("git") { $0.pullRequestWatch = nil }
        controller.error = "Watching needs the GitHub CLI installed and signed in. Run gh auth login in Terminal, then try again."
        try render(UnifiedNotchView(model: model), size: compact, name: "git-actions-watch-unavailable", output: output)
    }

    /// The Scheduled page: tasks with their next run, a late run, a paused one, a refused send, and the inline form.
    @MainActor static func renderAutomations(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("automations.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        model.sessions = [CompanionSession(id: "selected", title: "Release checklist", state: .finished, workspacePath: "/tmp/Website")]
        model.currentID = "selected"
        model.connection = true
        model.connectionMessage = "Codex connected"
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: 0)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        func both(_ name: String) throws {
            model.page = .scheduled
            try render(UnifiedNotchView(model: model), size: compact, name: "compact-" + name, output: output)
            try render(FullSessionView(model: model, utility: .scheduled), size: full, name: "full-" + name, output: output)
        }
        try both("scheduled-empty")
        let calendar = Calendar.app
        let morning = calendar.nextDate(after: Date(), matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime)!
        var review = ScheduledTask(name: "Morning review", prompt: "Review yesterday's commits and list anything that needs a follow-up.",
                                   runtime: .codex, folder: "/tmp/Website", repeats: .weekly, time: DateComponents(hour: 9, minute: 0))
        review.nextRun = morning
        review.lastRunAt = morning.addingTimeInterval(-86_400 + 47 * 60)
        review.lastRunLate = true
        var triage = ScheduledTask(name: "Issue triage", prompt: "Label new issues.", runtime: .hermes, folder: "/tmp/Website",
                                   repeats: .hours, hours: 3, continuesSession: true)
        triage.nextRun = Date().addingTimeInterval(80 * 60)
        // Its last run was refused: the reason shows under the task.
        triage.lastRunID = "triage-run"
        triage.sessionID = "selected"
        model.sessions[0].queuedSends = [QueuedSend(id: "triage-run", text: "Label new issues.", kind: ChatMessage.scheduledKind("Issue triage", late: false))]
        model.failedDeliveries.insert("triage-run")
        model.backgroundSendErrors["selected"] = "Trust this project for Hermes in Notch Companion first."
        var report = ScheduledTask(name: "Monthly report", prompt: "Draft the monthly report.", runtime: .pi, folder: "/tmp/Reports",
                                   repeats: .daily, time: DateComponents(hour: 18, minute: 30), skipMissed: true, paused: true)
        report.nextRun = calendar.nextDate(after: Date(), matching: DateComponents(hour: 18, minute: 30), matchingPolicy: .nextTime)
        model.scheduledTasks = [review, triage, report]
        try both("scheduled")
        model.page = .sessions
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-scheduled", output: output)
        model.scheduledEditing = review
        try both("scheduled-edit")
        var once = ScheduledTask(name: "", prompt: "", runtime: .codex, folder: "/tmp/Website", repeats: .once,
                                 time: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: morning.addingTimeInterval(86_400)))
        once.id = "new"
        model.scheduledEditing = once
        try both("scheduled-new")
        model.scheduledEditing = nil
        model.scheduledDeleting = triage.id
        try both("scheduled-delete")
    }

    @MainActor static func render<V: View>(_ content: V, size: NSSize, name: String, output: URL,
                                           settle: TimeInterval = 0.35) throws {
        // `--only a,b` renders just the fixtures whose names start with one of these prefixes.
        if let index = CommandLine.arguments.firstIndex(of: "--only"), index + 1 < CommandLine.arguments.count,
           !CommandLine.arguments[index + 1].split(separator: ",").contains(where: { name.hasPrefix($0) }) { return }
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: settle))
        hosting.layoutSubtreeIfNeeded()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            throw NSError(domain: "InterfacePreview", code: 1)
        }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "InterfacePreview", code: 2)
        }
        try data.write(to: output.appendingPathComponent("\(name).png"))
        print("\(name): \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
        window.close()
    }

    @MainActor static func main() throws {
        _ = NSApplication.shared
        // `--theme tahoe` renders the expanded panel in that design (default Refined).
        // Registered rather than set, so the fixture never persists a preference.
        if let index = CommandLine.arguments.firstIndex(of: "--theme"), index + 1 < CommandLine.arguments.count {
            guard let theme = PanelTheme(rawValue: CommandLine.arguments[index + 1]) else {
                fatalError("Unknown theme \(CommandLine.arguments[index + 1]); use \(PanelTheme.allCases.map(\.rawValue))")
            }
            UserDefaults.standard.register(defaults: [PanelTheme.key: theme.rawValue])
            PanelTheme.current = theme
        }
        if CommandLine.arguments.contains("--interactive-runtime") {
            try previewRuntimeDropdown()
            return
        }
        if CommandLine.arguments.contains("--island-smoke") {
            try islandSmoke()
            return
        }
        if CommandLine.arguments.contains("--full-body-smoke") {
            try fullBodySmoke()
            return
        }
        NSApp.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("notch-ui-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let suite = NSTemporaryDirectory() + "notch-ui-fixture-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        preferences.set(Dictionary(uniqueKeysWithValues: [RuntimeKind.hermes, .codex, .pi].map {
            ($0.rawValue, RuntimeRoute.defaultProfile($0, defaults: preferences))
        }), forKey: "runtime.configuredProfiles")
        defer { preferences.removePersistentDomain(forName: suite) }
        UserDefaults.standard.register(defaults: [NotchBodyStyle.key: NotchBodyStyle.black.rawValue])
        preferences.register(defaults: [NotchUpdateStyle.key: NotchUpdateStyle.compact.rawValue,
                                        CompanionAppearance.key: CompanionAppearance.eyes.rawValue])
        if CommandLine.arguments.contains("--island-only") {
            try renderIsland(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--changes-only") {
            try renderChanges(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--delegation-only") {
            try renderDelegation(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--fork-only") {
            try renderFork(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--rewind-only") {
            try renderRewind(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--worktree-only") {
            try renderWorktree(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--git-actions-only") {
            try renderGitActions(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--automations-only") {
            try renderAutomations(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--work-only") {
            try renderWork(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--setup-only") {
            try renderSetup(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--controls-only") {
            try renderControls(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--goals-only") {
            try renderGoals(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--session-ops-only") {
            try renderSessionOps(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--outside-clients-only") {
            try renderOutsideClients(output: output, temporary: temporary, preferences: preferences)
            return
        }
        if CommandLine.arguments.contains("--transcript-only") {
            try renderTranscript(output: output, temporary: temporary, preferences: preferences)
            return
        }
        let model = AppModel(storageURL: temporary.appendingPathComponent("sessions.json"), playsSounds: false, client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let user = ChatMessage(id: "turn", role: "user", text: "Review the plan and suggest next steps.", turnID: "turn")
        let response = ChatMessage(role: "assistant", text: """
        ## Ready for review
        The conversation now supports **structured results** and selectable code.

        - Keep the current notch dimensions.
        - Review the implementation with a longer real-world prompt.
          - Check keyboard shortcuts and saved drafts.

        ```swift
        let message = "A deliberately long line to check horizontal scrolling without widening the conversation surface or clipping the copy action."
        print(message)
        ```
        """, turnID: "turn")
        model.sessions = [
            CompanionSession(id: "review", runtimeID: "live-review", title: "Website accessibility review", state: .finished,
                             messages: [user, response], draft: "Summarize the changes.\nInclude keyboard navigation.\nKeep it concise.\nThen list the remaining checks.\nPreserve this fifth line too.", workspacePath: "/tmp/Website"),
            CompanionSession(id: "running", title: "Compare the implementation options", state: .working),
            CompanionSession(id: "question", title: "Plan the next release", state: .waiting),
            CompanionSession(id: "failure", title: "Review delegated work", state: .failed),
            CompanionSession(id: "archive", title: "Last week’s notes", state: .finished, isArchived: true),
            // Read and idle for three days: listed under Archived without a flag.
            CompanionSession(id: "dormant", title: "Welcome email for testers", state: .finished,
                             messages: [ChatMessage(role: "user", text: "Draft a welcome email for new testers."),
                                        ChatMessage(role: "assistant", text: "Here is a short draft for review.")],
                             updatedAt: Date().addingTimeInterval(-3 * 86_400), workspacePath: "/tmp/Website",
                             completionID: "dormant-result", acknowledgedCompletionID: "dormant-result")
        ]
        model.sessions[1].runtime = .codex
        model.sessions[3].isLegacyPrivate = true
        model.currentID = "review"
        model.workspacePath = "/tmp/New Projects"
        let sampleChoice = RuntimeModelChoice(model: "fixture-model", provider: "fixture-provider")
        let sampleCatalog = RuntimeModelCatalog(defaultModel: sampleChoice, models: [
            RuntimeModelOption(choice: sampleChoice, title: "Fixture Model", reasoningEfforts: ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"], defaultReasoningEffort: "medium"),
            RuntimeModelOption(choice: RuntimeModelChoice(model: "fixture-long-context-model", provider: "fixture-provider"), title: "Fixture Long Context Model")])
        for runtime in RuntimeKind.allCases {
            for cwd in [model.workspacePath, "/tmp/Website"] {
                model.modelCatalogs[ModelCatalogKey(route: RuntimeRoute(runtime: runtime), cwd: cwd)] = sampleCatalog
            }
        }
        model.connection = true
        model.connectionMessage = "Hermes connected"
        model.reducedMotion = true
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                       leftArea: nil, rightArea: nil, indicatorCount: model.sessionIndicators.count)
        model.notchPresentation = .expanded(model.geometry!)
        model.expanded = true
        // Whole expanded notch, header included. Glass cannot render offscreen,
        // so fixtures use the black body; the setting itself is not persisted.
        UserDefaults.standard.register(defaults: [NotchBodyStyle.key: NotchBodyStyle.black.rawValue])
        let compact = model.geometry!.expandedFrame.size
        let full = NSSize(width: 900, height: 660)
        model.page = .session
        if CommandLine.arguments.contains("--settings-only") {
            for width: CGFloat in [560, 252] {
                try render(SettingsContent(model: model, inNotch: true).padding(20)
                    .frame(width: width, height: 3200, alignment: .top)
                    .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text)
                    .environment(\.colorScheme, .dark),
                    size: NSSize(width: width, height: 3200), name: "settings-version-\(Int(width))", output: output)
            }
            // Parakeet chosen: its status row replaces the language menu (Not downloaded unless this Mac has it).
            model.dictationEngine = .parakeet
            try render(SettingsContent(model: model, inNotch: true).padding(20)
                .frame(width: 560, height: 3200, alignment: .top)
                .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text)
                .environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 3200), name: "settings-parakeet-560", output: output)
            model.dictationEngine = .system
            // macOS notifications turned on but denied in System Settings; the fixture
            // executable has no app bundle, so nothing reaches UserNotifications.
            SystemNotifications.shared.enabled = true
            SystemNotifications.shared.setDeniedForPreview(true)
            try render(SettingsContent(model: model, inNotch: true).padding(20)
                .frame(width: 560, height: 1200, alignment: .top)
                .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text)
                .environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 1200), name: "settings-notifications-denied-560", output: output)
            SystemNotifications.shared.setDeniedForPreview(false)
            SystemNotifications.shared.enabled = false
            return
        }
        if CommandLine.arguments.contains("--busy-composer-only") {
            model.sessions[0].runtime = .codex
            model.sessions[0].runtimeID = "preview"
            model.sessions[0].parentTurnComplete = false
            model.sessions[0].state = .working
            model.draft = ""
            try render(UnifiedNotchView(model: model), size: compact, name: "busy-steer-empty", output: output)
            model.sessions[0].runtime = .claude
            var claudeCapabilities = RuntimeKind.claude.capabilities
            claudeCapabilities.steering = true
            model.sessions[0].runtimeInfo = RuntimeSessionInfo(capabilities: claudeCapabilities)
            try render(UnifiedNotchView(model: model), size: compact, name: "busy-steer-claude", output: output)
            model.sessions[0].runtime = .codex
            model.sessions[0].runtimeInfo = nil
            model.draft = "Keep the existing design and focus on the keyboard behavior."
            model.sessions[0].queuedSends = [QueuedSend(id: "preview-queue", text: "When finished, summarize the changes.", attachments: [])]
            try render(UnifiedNotchView(model: model), size: compact, name: "busy-steer-queued", output: output)
            try render(FullSessionView(model: model), size: full, name: "busy-steer-full", output: output)
            model.sessions[0].runtime = .deepseek
            model.draft = ""
            try render(UnifiedNotchView(model: model), size: compact, name: "busy-queue-only", output: output)
            return
        }
        if CommandLine.arguments.contains("--composer-only") {
            // A pasted picture and a long paste staged as files, as ⌘V leaves them.
            model.sessions[0].runtime = .codex
            let staged = model.snapShotDirectory
            let context = CGContext(data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 0.35, green: 0.55, blue: 0.85, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 64, height: 40))
            let picture = try SnapShot.write(context.makeImage()!, name: "Pasted image", into: staged)
            let text = try SnapShot.write(Data(String(repeating: "log line\n", count: 4_000).utf8), name: "Pasted text", pathExtension: "txt", into: staged)
            model.sessions[0].attachments = [Attachment(url: picture), Attachment(url: text)]
            model.draft = "Why does this fail?"
            try render(UnifiedNotchView(model: model), size: compact, name: "composer-paste-staged", output: output)
            try render(FullSessionView(model: model), size: full, name: "composer-paste-staged-full", output: output)
            // A picture pasted for a harness that does not take images.
            model.sessions[0].runtime = .antigravity
            model.sessions[0].attachments = []
            model.errorMessage = "Antigravity CLI doesn't accept images, so the pasted picture wasn't attached."
            try render(UnifiedNotchView(model: model), size: compact, name: "composer-paste-refused", output: output)
            model.errorMessage = nil
            // The answer's hover controls with Quote in reply, and a quote placed in the draft.
            model.sessions[0].runtime = .codex
            ConversationHistoryView.revealsHoverControls = true
            model.draft = ComposerTextView.blockQuote("Keep the current notch dimensions.") + "Why keep them?"
            try render(UnifiedNotchView(model: model), size: compact, name: "composer-quote", output: output)
            try render(FullSessionView(model: model), size: full, name: "composer-quote-full", output: output)
            ConversationHistoryView.revealsHoverControls = false
            return
        }
        if CommandLine.arguments.contains("--completion-only") {
            // The `/` list from the harness's reported commands, and the `@` list from the session's folder.
            model.sessions[0].runtime = .claude
            model.sessions[0].runtimeID = "preview"
            model.receive("session.commands", payload: ["session_id": "preview", "commands": [
                ["name": "review", "description": "Review a pull request", "hint": "<pr>"],
                ["name": "release-notes", "description": "Draft release notes from the merged changes since the last tag"],
                ["name": "compact", "description": "Free up context by summarizing the conversation so far", "hint": "<instructions>"],
                ["name": "context", "description": "Visualize current context usage"],
                ["name": "security-review", "description": "Complete a security review of the pending changes"]]])
            model.draft = "/re"
            try render(UnifiedNotchView(model: model), size: compact, name: "completion-commands", output: output)
            try render(FullSessionView(model: model), size: full, name: "completion-commands-full", output: output)
            let folder = temporary.appendingPathComponent("project")
            for path in ["Sources/NotchCompanion/ComposerView.swift", "Sources/NotchCompanion/ComposerCompletion.swift", "Sources/NotchCompanion/AppModel.swift",
                         "Tests/NotchCompanionTests/ComposerCompletionTests.swift", "docs/interaction-design.md", "Design Notes/composer mock.md", "README.md"] {
                let url = folder.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: url)
            }
            FileMentionIndex.shared.store(FileMentionIndex.list(folder.path), for: folder.path)
            model.sessions[0].workspacePath = folder.path
            model.draft = "Compare @comp"
            try render(UnifiedNotchView(model: model), size: compact, name: "completion-files", output: output)
            try render(FullSessionView(model: model), size: full, name: "completion-files-full", output: output)
            return
        }
        if CommandLine.arguments.contains("--full-body-only") {
            for style in NotchBodyStyle.allCases {
                UserDefaults.standard.register(defaults: [NotchBodyStyle.key: style.rawValue])
                try render(FullSessionView(model: model), size: full, name: "full-body-\(style.rawValue)", output: output)
                try render(FullSessionView(model: model, utility: .settings), size: full, name: "full-body-\(style.rawValue)-settings", output: output)
            }
            return
        }
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-conversation", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-conversation", output: output)
        // A wide window keeps the transcript and composer at a reading width.
        try render(FullSessionView(model: model), size: NSSize(width: 1440, height: 900), name: "full-conversation-wide", output: output)
        try render(FullSessionView(model: model, tab: "Activity"), size: full, name: "full-activity", output: output)
        try render(FullSessionView(model: model, tab: "Team"), size: full, name: "full-team-empty", output: output)
        try renderWork(output: output, temporary: temporary, preferences: preferences)
        let sending = AppModel(storageURL: temporary.appendingPathComponent("sending.json"), playsSounds: false,
                               client: PreviewTransport(), preferences: preferences)
        defer { sending.shutdown() }
        sending.sessions = [model.sessions[0]]
        sending.currentID = sending.sessions[0].id
        sending.geometry = model.geometry
        sending.notchPresentation = model.notchPresentation
        sending.expanded = true
        sending.reducedMotion = true
        sending.connection = true
        let stagedMessage = ChatMessage(id: "sending", role: "user", text: sending.draft, turnID: "sending")
        sending.sessions[0].stagedSubmission = StagedSubmission(message: stagedMessage, draft: sending.draft, attachments: [])
        sending.sessions[0].draft = ""
        sending.submitting = true
        try render(UnifiedNotchView(model: sending), size: compact, name: "compact-sending", output: output)
        try render(FullSessionView(model: sending), size: full, name: "full-sending", output: output)
        // Synthetic metadata in actual native views; never claims live provider usage.
        model.showModelPicker = true
        model.showContextUsage = true
        model.sessions[0].runtimeInfo = RuntimeSessionInfo(model: "fixture-model", provider: "fixture-provider",
            context: RuntimeContextUsage(used: 42000, limit: 200000, estimated: true))
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-model-context", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-model-context", output: output)
        // The narrowest window, a 64-character session name in the bar: a short model name and
        // Runtime default keep their whole label.
        let (modelInfo, sessionTitle, catalogKey) = (model.sessions[0].runtimeInfo, model.sessions[0].title, model.modelCatalogKey(for: model.sessions[0]))
        let catalog = model.modelCatalogs[catalogKey]
        model.sessions[0].title = String(String(repeating: "A long session name ", count: 4).prefix(64))
        model.modelCatalogs[catalogKey] = nil
        for (suffix, name) in [("short", "gpt-5.2"), ("default", nil)] {
            model.sessions[0].runtimeInfo = RuntimeSessionInfo(model: name, provider: nil, context: modelInfo?.context)
            try render(FullSessionView(model: model, tab: "Activity"), size: NSSize(width: 780, height: 550),
                       name: "full-model-title-\(suffix)", output: output)
        }
        (model.sessions[0].runtimeInfo, model.sessions[0].title, model.modelCatalogs[catalogKey]) = (modelInfo, sessionTitle, catalog)
        try render(ModelControlsView(model: model, choosingModel: true).padding(20)
            .frame(width: 560, height: 350, alignment: .bottomTrailing).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 350), name: "model-chooser", output: output)
        for (name, query) in [("filtered", "long-context"), ("empty", "missing-model")] {
            try render(ModelControlsView(model: model, choosingModel: true, search: query).padding(20)
                .frame(width: 560, height: 350, alignment: .bottomTrailing).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 350), name: "model-chooser-\(name)", output: output)
        }
        model.sessions[0].modelOverride = sampleCatalog.models[1].choice
        try render(ModelControlsView(model: model, choosingModel: true).padding(20)
            .frame(width: 560, height: 350, alignment: .bottomTrailing).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 350), name: "model-chooser-no-effort", output: output)
        // Claude Code's Ultracode beside an effort: the lavender tag in the row and its switch in the picker.
        model.modelCatalogs[catalogKey]?.models[0].offersUltracode = true
        model.sessions[0].modelOverride = RuntimeModelChoice(model: "fixture-model", provider: "fixture-provider", reasoningEffort: "xhigh", ultracode: true)
        try render(ModelControlsView(model: model, choosingModel: true).padding(20)
            .frame(width: 560, height: 400, alignment: .bottomTrailing).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 400), name: "model-chooser-ultracode", output: output)
        // Hermes with several signed-in providers.
        model.modelCatalogs[catalogKey] = .hermes(["provider": "claude", "model": "claude-opus-5-6[1m]", "reasoning_efforts": ["low", "medium", "high", "max"], "providers": [
            ["slug": "openrouter", "name": "OpenRouter", "models": ["anthropic/claude-opus-5.6", "google/gemini-3.5-pro", "moonshotai/kimi-k3"]],
            ["slug": "openai-codex", "name": "ChatGPT or Codex Subscription", "models": ["gpt-6.3-astra", "gpt-6.2-sol"]],
            ["slug": "claude", "name": "Claude Code (subscription)", "models": ["claude-sonnet-5-6[1m]", "claude-opus-5-6[1m]", "claude-haiku-5-5[1m]"]]]])
        model.sessions[0].modelOverride = RuntimeModelChoice(model: "claude-opus-5-6[1m]", provider: "claude", reasoningEffort: "high")
        for (name, query) in [("providers", ""), ("providers-filtered", "opus")] {
            try render(ModelControlsView(model: model, choosingModel: true, search: query).padding(20)
                .frame(width: 560, height: 430, alignment: .bottomTrailing).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 430), name: "model-chooser-\(name)", output: output)
        }
        model.modelCatalogs[catalogKey] = catalog
        model.sessions[0].modelOverride = nil
        model.sessions[0].state = .working
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-busy-draft", output: output)
        // Queued messages offer Steer now, Edit and Cancel; a typed draft disables Edit and takes the steer key.
        let (busyRuntime, busyDraft) = (model.sessions[0].runtime, model.draft)
        model.sessions[0].runtime = .codex
        model.sessions[0].parentTurnComplete = false
        model.sessions[0].queuedSends = [
            QueuedSend(id: "queue-1", text: "Then run the full test suite and fix anything that fails.", attachments: []),
            QueuedSend(id: "queue-2", text: "Summarize what changed for the release notes.", attachments: [Attachment(url: URL(fileURLWithPath: "/tmp/notes.md"))])]
        model.draft = ""
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-queue-actions", output: output)
        model.draft = "Keep the public API unchanged."
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-queue-actions-draft", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-queue-actions-draft", output: output)
        // A finished turn in Plan: Plan ready as the field's first row, and on the unread row.
        model.sessions[0].queuedSends = []
        model.sessions[0].parentTurnComplete = true
        model.sessions[0].state = .finished
        model.sessions[0].permissionMode = .plan
        model.sessions[0].prePlanPermissionMode = .autoEdit
        model.sessions[0].turnOutcome["turn"] = .finished
        model.showPermissionModes = true
        model.draft = ""
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-plan-ready", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-plan-ready", output: output)
        model.page = .sessions
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-plan-ready-sessions", output: output)
        model.page = .session
        model.showPermissionModes = false
        (model.sessions[0].permissionMode, model.sessions[0].prePlanPermissionMode) = (nil, nil)
        model.sessions[0].turnOutcome = [:]
        model.sessions[0].state = .working
        model.sessions[0].runtime = busyRuntime
        model.draft = busyDraft
        // A working turn's tool calls in order around its commentary: older calls fold
        // away, the newest run's latest three stay live.
        let (toolMessages, savedTools) = (model.sessions[0].messages, model.sessions[0].tools)
        let toolStart = Date().addingTimeInterval(-40)
        model.sessions[0].messages = [ChatMessage(id: "tools-turn", role: "user", text: "Run the tests and fix what fails.", createdAt: toolStart, turnID: "tools-turn"),
            ChatMessage(role: "assistant", text: "The build is clean. One control test fails; fixing the edit and rerunning it.",
                        createdAt: toolStart.addingTimeInterval(26.5), turnID: "tools-turn")]
        model.sessions[0].tools = [
            ToolActivity(id: "read", name: "read_file", detail: "Sources/NotchCompanion/Views.swift", state: .finished,
                         startedAt: toolStart, finishedAt: toolStart.addingTimeInterval(0.4), turnID: "tools-turn"),
            ToolActivity(id: "grep", name: "grep", detail: "CompanionStyle", state: .finished,
                         startedAt: toolStart.addingTimeInterval(1), finishedAt: toolStart.addingTimeInterval(1.2), turnID: "tools-turn"),
            ToolActivity(id: "build", name: "terminal", detail: "swift build --product NotchCompanion", state: .finished,
                         startedAt: toolStart.addingTimeInterval(2), finishedAt: toolStart.addingTimeInterval(26), turnID: "tools-turn"),
            ToolActivity(id: "edit", name: "edit_file", detail: "Sources/NotchCompanion/NotchControls.swift", state: .failed,
                         startedAt: toolStart.addingTimeInterval(27), finishedAt: toolStart.addingTimeInterval(27.3), turnID: "tools-turn"),
            ToolActivity(id: "test", name: "terminal", detail: "swift test --filter NotchControlsTests", state: .working,
                         startedAt: toolStart.addingTimeInterval(30), turnID: "tools-turn")]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-tool-log", output: output)
        (model.sessions[0].messages, model.sessions[0].tools) = (toolMessages, savedTools)
        model.sessions[0].state = .finished
        try render(ModelControlsView(model: model, showingContext: true).padding(20)
            .frame(width: 560, height: 200, alignment: .bottom).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 200), name: "context-details", output: output)
        model.showModelPicker = false
        let contextSamples: [(String, RuntimeContextUsage?)] = [
            ("example", RuntimeContextUsage(used: 20000, limit: 828000)),
            ("empty", RuntimeContextUsage(used: 0, limit: 200000)),
            ("half", RuntimeContextUsage(used: 100000, limit: 200000)),
            ("full", RuntimeContextUsage(used: 200000, limit: 200000)),
            ("over-limit", RuntimeContextUsage(used: 220000, limit: 200000)),
            ("unknown-window", RuntimeContextUsage(used: 42000)),
            ("unavailable", nil)
        ]
        for (name, usage) in contextSamples {
            model.sessions[0].runtimeInfo?.context = usage
            let closed = NSHostingView(rootView: ModelControlsView(model: model).frame(width: 220))
            let opened = NSHostingView(rootView: ModelControlsView(model: model, showingContext: true).frame(width: 220))
            guard closed.fittingSize.height > 0, closed.fittingSize == opened.fittingSize else {
                throw AppError("Context details changed the control row size for \(name).")
            }
            try render(ModelControlsView(model: model).padding(10)
                .frame(width: 220, height: 44).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 220, height: 44), name: "context-gauge-\(name)", output: output)
            // Wide enough for the fixed 264-point bubble anchored at the trailing edge.
            try render(ModelControlsView(model: model, showingContext: true).padding(20)
                .frame(width: 340, height: 200, alignment: .bottom).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 340, height: 200), name: "context-details-\(name)", output: output)
        }
        model.showModelPicker = true
        model.sessions[0].runtimeInfo?.context = RuntimeContextUsage(used: 42000, limit: 200000, estimated: true)
        model.sessions[0].modelOverride = RuntimeModelChoice(model: "fixture-long-context-model", provider: "fixture-provider")
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-model-pending", output: output)
        model.sessions[0].modelOverride = nil
        // Permission modes on a mapped harness, and Full access's header marker.
        let fixtureRuntime = model.sessions[0].runtime
        model.showPermissionModes = true
        model.sessions[0].runtime = .codex
        model.sessions[0].permissionMode = .autoEdit
        try render(ModelControlsView(model: model, choosingPermissions: true).padding(20)
            .frame(width: 560, height: 300, alignment: .bottomTrailing).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 300), name: "permission-modes", output: output)
        model.sessions[0].permissionMode = .fullAccess
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-full-access", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-full-access", output: output)
        // Default permissions naming Claude Code's own mode, here bypassPermissions from its settings.
        let fixtureInfo = model.sessions[0].runtimeInfo
        model.sessions[0].runtime = .claude
        model.sessions[0].permissionMode = nil
        model.sessions[0].runtimeInfo = RuntimeSessionInfo(profilePermission: PermissionMode.fullAccess.rawValue)
        try render(ModelControlsView(model: model, choosingPermissions: true).padding(20)
            .frame(width: 560, height: 300, alignment: .bottomTrailing).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 300), name: "permission-modes-profile", output: output)
        // Claude Code's Auto, listed because the running model reports it.
        let autoKey = model.modelCatalogKey(for: model.sessions[0])
        let fixtureCatalog = model.modelCatalogs[autoKey]
        model.modelCatalogs[autoKey] = RuntimeModelCatalog(defaultModel: RuntimeModelChoice(model: "claude-opus-5-6"),
            models: [RuntimeModelOption(choice: RuntimeModelChoice(model: "claude-opus-5-6"), title: "Opus", offersAuto: true)])
        model.sessions[0].runtimeInfo = RuntimeSessionInfo()
        model.sessions[0].permissionMode = .auto
        try render(ModelControlsView(model: model, choosingPermissions: true).padding(20)
            .frame(width: 560, height: 380, alignment: .bottomTrailing).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 380), name: "permission-modes-auto", output: output)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-permission-auto", output: output)
        model.modelCatalogs[autoKey] = fixtureCatalog
        model.sessions[0].permissionMode = nil
        model.sessions[0].runtimeInfo = RuntimeSessionInfo(profilePermission: PermissionMode.fullAccess.rawValue)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-profile-full-access", output: output)
        model.sessions[0].runtimeInfo = fixtureInfo
        model.sessions[0].runtime = .codex
        // A tight composer bar: the model label truncates first, then the folder; the gauge and Send stay.
        let fixtureFolder = model.sessions[0].workspacePath
        model.sessions[0].permissionMode = .autoEdit
        model.sessions[0].modelOverride = RuntimeModelChoice(model: "fixture-long-context-model-for-tight-bars", provider: "fixture-provider")
        model.sessions[0].workspacePath = "/tmp/A deliberately long project folder name"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-composer-tight", output: output)
        model.sessions[0].workspacePath = fixtureFolder
        model.sessions[0].modelOverride = nil
        model.sessions[0].permissionMode = nil
        model.sessions[0].runtime = fixtureRuntime
        model.showPermissionModes = false
        // Usage: synthetic limits and token reports in the actual page; never live account data.
        model.showUsage = true
        model.receive("runtime.rateLimits", payload: ["runtime": "codex", "limits": [
            RuntimeRateLimit(name: "5-hour", usedPercent: 42, resetsAt: Date().addingTimeInterval(7_200)),
            RuntimeRateLimit(name: "Weekly", usedPercent: 81, resetsAt: Date().addingTimeInterval(4 * 86_400))]])
        // Out of display order on purpose; Weekly · Opus reports no percentage.
        model.receive("runtime.rateLimits", payload: ["runtime": "claude", "limits": [
            RuntimeRateLimit(name: "Extra usage", usedPercent: 12),
            RuntimeRateLimit(name: "5-hour", resetsAt: Date().addingTimeInterval(3_600), reached: true),
            RuntimeRateLimit(name: "Weekly · Opus", resetsAt: Date().addingTimeInterval(3 * 86_400)),
            RuntimeRateLimit(name: "Weekly", usedPercent: 63, resetsAt: Date().addingTimeInterval(3 * 86_400))]])
        let unreported = model.sessions.map(\.turnTokens)
        for index in model.sessions.indices where index % 2 == 0 {
            for message in model.sessions[index].messages where message.role == "user" {
                let tokens = 18_400 * (index + 1)
                model.sessions[index].turnTokens[message.turnID ?? message.id] = tokens
                // Every other reported session has a priced split; the rest count as unpriced.
                if index % 4 == 0 {
                    model.sessions[index].turnUsage[message.turnID ?? message.id] = ["claude-sonnet-4-6":
                        ModelTokens(input: tokens / 4, output: tokens / 4, cacheRead: tokens / 2, cacheWriteHour: 0)]
                }
            }
        }
        // Earlier days: a Codex day with a priced turn and an unpriced model, and a
        // Claude day recorded before the per-model split (its cost is —).
        let usageDays = [(RuntimeKind.codex, 1, ["gpt-5.4": ModelTokens(input: 120_000, output: 30_000, cacheRead: 600_000)], 790_000),
                         (RuntimeKind.claude, 2, [:], 412_000)].map { runtime, daysAgo, usage, tokens in
            var session = CompanionSession(); session.runtime = runtime; session.title = "Usage fixture"
            let message = ChatMessage(id: UUID().uuidString, role: "user", text: "Fixture", createdAt: Date().addingTimeInterval(-Double(daysAgo) * 86_400))
            session.messages = [message]
            session.turnTokens = [message.id: tokens]
            session.turnUsage = usage.isEmpty ? [:] : [message.id: usage]
            return session
        }
        model.sessions += usageDays
        model.page = .usage
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-usage", output: output)
        try render(UsageView(model: model).padding(.horizontal, 20).frame(width: 560, height: 960)
            .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 960), name: "usage-page", output: output)
        model.sessions.removeAll { session in usageDays.contains { $0.id == session.id } }
        model.page = .sessions
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-usage", output: output)
        model.page = .session
        model.showContextUsage = true
        for runtime in [RuntimeKind.codex, .claude] {
            model.sessions[0].runtime = runtime
            try render(ModelControlsView(model: model, showingContext: true).padding(20)
                .frame(width: 560, height: 420, alignment: .bottom).background(CompanionStyle.background)
                .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 560, height: 420), name: "context-details-limits-\(runtime.rawValue)", output: output)
        }
        // Claude reports only during turns: a day-old report, its 5-hour window reset since.
        let dayOld = Date().addingTimeInterval(-26 * 3_600)
        model.receive("runtime.rateLimits", payload: ["runtime": "claude", "limits": [
            RuntimeRateLimit(name: "Extra usage", usedPercent: 12, reportedAt: dayOld),
            RuntimeRateLimit(name: "5-hour", resetsAt: dayOld.addingTimeInterval(3_600), reached: true, reportedAt: dayOld),
            RuntimeRateLimit(name: "Weekly · Opus", resetsAt: Date().addingTimeInterval(2 * 86_400), reportedAt: dayOld),
            RuntimeRateLimit(name: "Weekly", usedPercent: 58, resetsAt: Date().addingTimeInterval(2 * 86_400), reportedAt: dayOld)]])
        try render(ModelControlsView(model: model, showingContext: true).padding(20)
            .frame(width: 560, height: 420, alignment: .bottom).background(CompanionStyle.background)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 420), name: "context-details-limits-claude-old", output: output)
        model.sessions[0].runtime = fixtureRuntime
        model.page = .session
        for index in model.sessions.indices { model.sessions[index].turnTokens = unreported[index]; model.sessions[index].turnUsage = [:] }
        model.showUsage = false
        // SnapShot's composer button and the Screen Recording hint; no real capture.
        model.showSnapShot = true
        model.snapShotSource = SnapShotSource(processID: 1, appName: "Safari", windowID: 1, title: "Release notes")
        model.snapShotNeedsPermission = true
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-snapshot", output: output)
        model.snapShotNeedsPermission = false
        model.snapShotSource = nil
        model.showSnapShot = false
        model.showModelPicker = false
        model.showContextUsage = false
        let external = model.geometry!
        // MacBook-style camera; a dashed outline marks pixels that do not exist.
        let notched = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 32,
                                    leftArea: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                    rightArea: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))
        model.geometry = notched
        model.notchPresentation = .expanded(notched)
        let camera = notched.hardware
        try render(UnifiedNotchView(model: model).overlay(alignment: .topLeading) {
            UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                .strokeBorder(Color.red, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                .frame(width: camera.width, height: camera.height)
                .offset(x: camera.minX - notched.expandedBandFrame.minX)
        }, size: notched.expandedFrame.size, name: "compact-physical-notch", output: output)
        model.geometry = external
        model.notchPresentation = .expanded(external)
        model.receivingFile = true
        // The session on screen, the recently active others, then New session.
        model.updateFileDrop(at: CGPoint(x: -1, y: 32), fileCount: 2)
        try render(UnifiedNotchView(model: model), size: compact, name: "file-drop-choices", output: output)
        let dropTargets = model.fileDropChoice!.targets
        let dropLayout = FileDropLayout(size: compact, headerHeight: model.geometry!.expandedBandHeight, rows: dropTargets.count)
        for (row, name) in [(0, "file-drop-current"), (1, "file-drop-recent"), (dropTargets.count - 1, "file-drop-new")] {
            let frame = dropLayout.frame(row: row)
            model.updateFileDrop(at: CGPoint(x: frame.midX, y: frame.midY), fileCount: 2)
            try render(UnifiedNotchView(model: model), size: compact, name: name, output: output)
        }
        let normalGeometry = model.geometry!
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 360, height: 360), topInset: 0,
                                       leftArea: nil, rightArea: nil)
        model.notchPresentation = .expanded(model.geometry!)
        model.sessions[0].title = "A longer project name that needs to truncate inside the current session target"
        model.endFileDrop()
        model.updateFileDrop(at: CGPoint(x: -1, y: 32), fileCount: 1)
        let smallFrame = FileDropLayout(size: model.notchPresentation.size, headerHeight: model.notchPresentation.bandHeight,
                                        rows: model.fileDropChoice!.targets.count).frame(row: 0)
        model.updateFileDrop(at: CGPoint(x: smallFrame.midX, y: smallFrame.midY), fileCount: 1)
        try render(UnifiedNotchView(model: model), size: model.notchPresentation.size, name: "file-drop-small", output: output)
        model.geometry = normalGeometry
        model.notchPresentation = .expanded(normalGeometry)
        model.sessions[0].title = "Website accessibility review"
        model.endFileDrop()
        model.sessions[0].isArchived = true
        model.updateFileDrop(at: CGPoint(x: 44, y: 32), fileCount: 1)
        try render(UnifiedNotchView(model: model), size: compact, name: "file-drop-no-current", output: output)
        model.sessions[0].isArchived = false
        model.endFileDrop()
        model.receivingFile = false
        model.page = .sessions
        // Snoozed sessions leave the list for a Snoozed row above Archived; one has a result waiting.
        let snoozedIDs = ["snoozed", "snoozed-unread"]
        model.sessions += [
            CompanionSession(id: "snoozed", title: "Draft the launch post", state: .finished,
                             messages: [ChatMessage(role: "user", text: "Draft the launch post."), ChatMessage(role: "assistant", text: "Here is a first draft for review.")],
                             workspacePath: "/tmp/Website", completionID: "snoozed-result", acknowledgedCompletionID: "snoozed-result",
                             snoozedUntil: Date().addingTimeInterval(3 * 3_600 - 30)),
            CompanionSession(id: "snoozed-unread", title: "Quarterly metrics summary", state: .finished,
                             messages: [ChatMessage(role: "user", text: "Summarize the quarter's metrics."), ChatMessage(role: "assistant", text: "Revenue grew 12%.")],
                             completionID: "metrics-result", snoozedUntil: Date().addingTimeInterval(2 * 86_400 - 30))
        ]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions", output: output)
        let unreadSessions = model.sessions
        // Projects: sessions group under their working folders.
        for (index, folder) in ["/Users/me/Developer/notch-companion", "/Users/me/Developer/website"].enumerated()
            where index < model.sessions.count { model.sessions[index].workspacePath = folder }
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-projects", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-projects", output: output)
        model.sessions = unreadSessions
        model.setSessionVisibility(notchVisible: true)
        model.selectSession("failure")
        model.page = .sessions
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-failure-read", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-failure-read", output: output)
        model.setSessionVisibility(notchVisible: false)
        model.sessions = unreadSessions
        model.currentID = "review"
        // Inline row actions; the legacy row has all four, which wrap in the sidebar.
        model.sessionActionsID = "failure"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-session-actions", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-session-actions", output: output)
        model.sessionActionsID = nil
        // A search covers archived and snoozed sessions too and marks them.
        model.sessionSearch = "review"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-filtered", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-sessions-filtered", output: output)
        model.sessionSearch = ""
        model.sessionFilter = .archived
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-archived", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-sessions-archived", output: output)
        model.sessionFilter = .snoozed
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-snoozed", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-sessions-snoozed", output: output)
        // A snoozed row offers Wake now.
        model.sessionActionsID = "snoozed"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-session-wake", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-session-wake", output: output)
        model.sessionFilter = .all
        // Snooze's choices take an open row's actions' place, wrapping in the sidebar.
        model.sessionActionsID = "review"
        model.snoozeChoicesShown = true
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-session-snooze", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-session-snooze", output: output)
        // A fresh reached Claude window adds Until limit resets; Custom… swaps the choices for a picker.
        let reviewRuntime = model.sessions[0].runtime
        model.sessions[0].runtime = .claude
        model.receive("runtime.rateLimits", payload: ["runtime": "claude", "limits": [
            RuntimeRateLimit(name: "5-hour", resetsAt: Date().addingTimeInterval(95 * 60), reached: true)]])
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-session-snooze-limit", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-session-snooze-limit", output: output)
        model.customSnoozeShown = true
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-session-snooze-custom", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-session-snooze-custom", output: output)
        model.sessions[0].runtime = reviewRuntime
        model.sessionActionsID = nil
        // Pinned sessions group above the projects; a pinned read session stays though it is days old.
        model.sessions.append(CompanionSession(id: "pinned-read", title: "Release checklist", state: .finished,
                                               messages: [ChatMessage(role: "user", text: "List the release steps."), ChatMessage(role: "assistant", text: "Tag, build, verify, publish.")],
                                               updatedAt: Date().addingTimeInterval(-2 * 86_400), workspacePath: "/tmp/Website",
                                               completionID: "pinned-result", acknowledgedCompletionID: "pinned-result", isPinned: true))
        model.sessions[1].isPinned = true
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-pinned", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-sessions-pinned", output: output)
        // Its actions offer Unpin and Mark as unread.
        model.sessionActionsID = "pinned-read"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-session-pinned-actions", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-session-pinned-actions", output: output)
        model.sessionActionsID = nil
        // Archive, Snooze and Unpin leave a quiet Undo toast in the list.
        model.undoable(.unpinned, "pinned-read") { model.setPinned("pinned-read", false) }
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-undo", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-sessions-undo", output: output)
        model.sessionUndo = nil
        model.sessions.removeAll { $0.id == "pinned-read" }
        model.sessions[1].isPinned = false
        model.sessions.removeAll { snoozedIDs.contains($0.id) }
        // Nothing active: the default list says so and links to Archived.
        let caughtUp = AppModel(storageURL: temporary.appendingPathComponent("caught-up.json"), playsSounds: false,
                                client: PreviewTransport(), preferences: preferences)
        defer { caughtUp.shutdown() }
        caughtUp.sessions = model.sessions.filter { ["archive", "dormant"].contains($0.id) }
        caughtUp.currentID = "archive"
        (caughtUp.geometry, caughtUp.notchPresentation) = (model.geometry, model.notchPresentation)
        (caughtUp.expanded, caughtUp.reducedMotion, caughtUp.connection, caughtUp.page) = (true, true, true, .sessions)
        try render(UnifiedNotchView(model: caughtUp), size: compact, name: "compact-sessions-caught-up", output: output)
        model.sessionSearch = "A longer session search with no matching results"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-sessions-search", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-sessions-search", output: output)
        model.sessionSearch = ""
        model.page = .runtimeChooser(defaultSelection: true)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-runtime-chooser", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-runtime-chooser", output: output)
        // The agent step lists the harnesses installed on the rendering Mac.
        for step in 0..<WelcomeView.steps {
            model.page = .welcome(step: step)
            // The look step's mascot sheets decode off the main thread; give them time under load.
            try render(UnifiedNotchView(model: model), size: compact, name: "compact-welcome-\(step)", output: output,
                       settle: step == 1 ? 2.5 : 0.35)
        }
        // The look step with a mascot chosen: its tile lit, and it in the header.
        let (appearance, character) = (model.companionAppearance, model.mascotCharacter)
        model.companionAppearance = .mascot
        model.mascotCharacter = .soot
        model.mascotLibrary.prepare(["idle", MascotTimeline.emerge], synchronously: true)
        model.page = .welcome(step: 1)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-welcome-1-mascot", output: output)
        (model.companionAppearance, model.mascotCharacter) = (appearance, character)
        // The dictation step with Parakeet chosen: its download row under the list (set directly, so nothing downloads).
        if WelcomeView.steps == 5 {
            model.dictationEngine = .parakeet
            model.page = .welcome(step: 3)
            try render(UnifiedNotchView(model: model), size: compact, name: "compact-welcome-3-parakeet", output: output)
            model.dictationEngine = .system
        }
        model.page = .settings
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-settings", output: output)
        for width: CGFloat in [560, 252] {
            try render(SettingsContent(model: model, inNotch: true).padding(20)
                .frame(width: width, height: 900, alignment: .top)
                .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: width, height: 900), name: "settings-appearance-\(Int(width))", output: output)
        }
        // Settings and Usage open in the full-session window's main pane.
        try render(FullSessionView(model: model, utility: .settings), size: full, name: "full-settings", output: output)
        model.showUsage = true
        try render(FullSessionView(model: model, utility: .usage), size: full, name: "full-usage", output: output)
        model.showUsage = false
        model.connection = false
        model.connectionMessage = "Connects when you send a message."
        for runtime in RuntimeKind.allCases {
            model.page = .runtimeSetup(runtime)
            try render(UnifiedNotchView(model: model), size: compact, name: "compact-setup-\(runtime.rawValue)", output: output)
        }
        try render(FullSessionView(model: model), size: full, name: "full-runtime-setup", output: output)
        model.connection = false
        model.connectionMessage = "Hermes provider 'claude-subscription-directsdk-experimental' is not supported by the companion yet because of how it signs in. Choose an API-key provider or an externally managed local endpoint with 'hermes model', or use Hermes directly."
        model.page = .runtimeSetup(.hermes)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-setup-unavailable", output: output)
        model.connection = true
        model.connectionMessage = "Hermes connected"
        let originalSessions = model.sessions
        model.sessions.append(CompanionSession(id: "runtime-draft", title: "New session", workspacePath: "/tmp/Website"))
        model.currentID = "runtime-draft"
        model.page = .session
        model.sessions[model.sessions.count - 1].runtime = .claude
        model.projectTrustSessionID = "runtime-draft"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-project-trust", output: output)
        model.projectTrustSessionID = nil
        model.sessions[model.sessions.count - 1].runtime = .hermes
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-runtime-draft", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-runtime-draft", output: output)
        // The longest harness name, selected, is the tightest row in the menu.
        let menuSuite = NSTemporaryDirectory() + "notch-harness-menu-\(UUID().uuidString)"
        let menuPreferences = UserDefaults(suiteName: menuSuite)!
        menuPreferences.set(Dictionary(uniqueKeysWithValues: [RuntimeKind.hermes, .codex, .pi, .deepseek].map {
            ($0.rawValue, RuntimeRoute.defaultProfile($0, defaults: menuPreferences))
        }), forKey: "runtime.configuredProfiles")
        let menuModel = AppModel(storageURL: temporary.appendingPathComponent("harness-menu.json"), playsSounds: false,
                                 client: PreviewTransport(), preferences: menuPreferences)
        defer { menuModel.shutdown(); menuPreferences.removePersistentDomain(forName: menuSuite) }
        menuModel.sessions[0].runtime = .deepseek
        // Centred on its button, as in a draft's empty conversation.
        try render(VStack {
            Spacer()
            SessionRuntimeControl(model: menuModel, session: menuModel.sessions[0], choosingRuntime: true)
            Spacer()
        }.padding(20).frame(width: 560, height: 300)
            .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 300), name: "ready-harness-dropdown", output: output)
        // A new draft chooses its harness and folder in its empty conversation;
        // permissions, model and context sit in the row under the field.
        menuModel.expanded = true
        menuModel.notchPresentation = model.notchPresentation
        menuModel.geometry = model.geometry
        menuModel.sessions[0].runtime = .codex
        menuModel.sessions[0].workspacePath = "/tmp/notch-companion"
        menuModel.showModelPicker = true
        menuModel.showContextUsage = true
        menuModel.showPermissionModes = true
        try render(UnifiedNotchView(model: menuModel), size: compact, name: "compact-draft-chooser", output: output)
        try render(FullSessionView(model: menuModel), size: full, name: "full-draft-chooser", output: output)
        // The open harness menu beside a long folder in the narrowest panel (a 360-point screen's
        // 336-point panel, less its margins), outlined so any overflow shows.
        menuModel.sessions[0].workspacePath = "/tmp/A deliberately long project folder name"
        try render(DraftDestinationView(model: menuModel, session: menuModel.sessions[0], choosingRuntime: true)
            .frame(width: 296, height: 260).border(Color.red.opacity(0.6), width: 0.5).padding(20)
            .background(CompanionStyle.background).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 336, height: 300), name: "draft-harness-menu-narrow", output: output)
        let emptySuite = NSTemporaryDirectory() + "notch-empty-harness-\(UUID().uuidString)"
        let emptyPreferences = UserDefaults(suiteName: emptySuite)!
        let emptyModel = AppModel(storageURL: temporary.appendingPathComponent("empty-sessions.json"), playsSounds: false,
                                  client: PreviewTransport(), preferences: emptyPreferences)
        defer { emptyModel.shutdown(); emptyPreferences.removePersistentDomain(forName: emptySuite) }
        emptyModel.expanded = true
        emptyModel.notchPresentation = model.notchPresentation
        emptyModel.geometry = model.geometry
        emptyModel.draft = "Keep this draft while setting up a harness."
        try render(UnifiedNotchView(model: emptyModel), size: compact, name: "compact-no-harness", output: output)
        try render(FullSessionView(model: emptyModel), size: full, name: "full-no-harness", output: output)
        model.sessions[model.sessions.count - 1].runtime = .codex
        model.connectionMessage = "Codex connected"
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-codex-draft", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-codex-draft", output: output)
        model.sessions[model.sessions.count - 1].pendingSubmission = PendingSubmission(
            id: "pending-fixture", draft: "Review the plan", userTurnCount: 1, attachmentIDs: [])
        model.sessions[model.sessions.count - 1].runtime = .claude
        model.sessions[model.sessions.count - 1].state = .interrupted
        model.sessions[model.sessions.count - 1].title = "Older Claude session"
        model.errorMessage = "Claude Code has no exact delivery receipt or complete native history for this send check. The saved send remains protected from retry; inspect the exact session in the native runtime."
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-pending-send", output: output)
        model.setSessionVisibility(notchVisible: true)
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-pending-send-read", output: output)
        model.page = .sessions
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-pending-send-read-list", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-pending-send-read", output: output)
        model.setSessionVisibility(notchVisible: false)
        model.page = .session
        model.errorMessage = nil
        model.sessions = originalSessions
        model.currentID = "review"
        model.sessions[0].runtime = .codex
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-codex-conversation", output: output)
        try render(FullSessionView(model: model), size: full, name: "full-codex-conversation", output: output)
        model.sessions[0].runtime = .hermes
        model.sessions[0].isLegacyPrivate = true
        model.connectionMessage = "Legacy Hermes connected"
        // Default controls plus SnapShot: the bar's widest legacy case still keeps the field on its margins.
        (model.showModelPicker, model.showContextUsage, model.showSnapShot) = (true, true, true)
        model.snapShotSource = SnapShotSource(processID: 1, appName: "Safari", windowID: 1, title: "Release notes")
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-legacy-conversation", output: output)
        (model.showModelPicker, model.showContextUsage, model.showSnapShot) = (false, false, false)
        model.snapShotSource = nil
        model.sessions[0].isLegacyPrivate = false
        model.connectionMessage = "Hermes connected"
        model.page = .session
        model.sessions[0].state = .waiting
        model.requests = [
            PendingRequest(id: "q1", kind: .clarification, title: "Hermes has a question", detail: "Which parts should be included in the next review?", choices: ["Keyboard and focus behavior", "Long conversations and code blocks", "Multiple sessions and delegated work"], sessionID: "live-review", questionID: "q1", requestID: "batch", multiSelect: true),
            PendingRequest(id: "q2", kind: .clarification, title: "Hermes has a question", detail: "How detailed should the report be?", choices: ["A short summary", "Detailed findings"], sessionID: "live-review", questionID: "q2", requestID: "batch")
        ]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-question", output: output)
        model.sessions[0].runtime = .codex
        model.connectionMessage = "Codex connected"
        model.requests = [PendingRequest(id: "codex-choice", kind: .clarification, title: "Codex has a question",
            detail: "Which change should I implement first?", choices: ["Keyboard navigation", "Search"],
            sessionID: "live-review", allowsFreeText: false)]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-codex-choice", output: output)
        model.requests = [PendingRequest(id: "codex-approval", kind: .approval, title: "Codex needs permission",
            detail: "Run the project’s test command in the selected working folder?", choices: ["once", "session", "deny", "cancel"],
            sessionID: "live-review")]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-codex-approval", output: output)
        model.sessions[0].runtime = .claude
        model.connectionMessage = "Claude Code connected"
        model.requests = [PendingRequest(id: "claude-question", kind: .clarification, title: "Claude Code · Accent",
            detail: "Which accent should the composer use?", choices: ["Sage", "Amber"], sessionID: "live-review",
            choiceDetails: ["Sage": "Matches the current primary actions", "Amber": "Stands out, but competes with questions"])]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-claude-question-details", output: output)
        model.requests.removeAll()
        // Files an agent delivered, and Codex's non-blocking question card.
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let chart = temporary.appendingPathComponent("weekly chart.png")
        let report = temporary.appendingPathComponent("release-report.pdf")
        try sampleChart().write(to: chart)
        try samplePDF().write(to: report)
        let savedMessages = model.sessions[0].messages
        model.sessions[0].runtime = .codex
        model.connectionMessage = "Codex connected"
        model.sessions[0].state = .finished
        model.sessions[0].messages = [
            ChatMessage(id: "turn", role: "user", text: "Chart last week and write the report.", turnID: "turn"),
            ChatMessage(role: "assistant", text: "Here are the chart and the report.\n\nMEDIA:\(chart.path)\nMEDIA:\(report.path)", turnID: "turn")
        ]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-agent-media", output: output)
        model.sessions[0].messages = savedMessages
        let asked = [AsyncQuestion(title: "Which channel should get the release first?", options: ["Beta testers", "Everyone"]),
                     AsyncQuestion(title: "Anything to mention in the notes?")]
        for (name, status) in [("open", AsyncQuestionCard.Status.open(canReply: true, hint: "Sent as your next message.")),
                               ("busy", .open(canReply: false, hint: "Reply when Codex finishes this turn.")), ("answered", .answered)] {
            try render(AsyncQuestionCard(questions: asked, asker: "Codex", status: status) { _ in true }
                .padding(20).frame(width: 520, height: status == .answered ? 190 : 330, alignment: .top)
                .background(Color.black).foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
                size: NSSize(width: 520, height: status == .answered ? 190 : 330), name: "async-question-\(name)", output: output)
        }
        model.sessions[0].runtime = .hermes
        model.connectionMessage = "Hermes connected"
        model.sessions[0].state = .failed
        model.sessions[0].agents = [ChildAgent(id: "failed-child", title: "Check keyboard navigation", state: .failed,
                                             text: "The task could not finish.\n\nTry again after reconnecting the test device.", turnID: "turn")]
        try render(UnifiedNotchView(model: model), size: compact, name: "compact-failure", output: output)
        let moods: [(CompanionMood, String)] = [(.ready, "Ready"), (.thinking, "Thinking"), (.working, "Working"),
                                                (.answering, "Answering"), (.waiting, "Needs you"), (.done, "Done"), (.failed, "Failed"),
                                                (.sleeping, "Dozing")]
        let sheet = VStack(alignment: .leading, spacing: 10) {
            ForEach([0.0, 1.0], id: \.self) { expansion in
                HStack(spacing: 10) {
                    ForEach(moods, id: \.1) { mood, label in
                        VStack(spacing: 4) {
                            EyesDrawing(expansion: expansion, mood: mood, previousMood: mood, sinceMood: 0.6, sinceGlance: 100,
                                        sinceAttach: 100, time: 0, receiving: 0, pointer: .zero, blink: 0, reducedMotion: false)
                                .frame(width: 76, height: 64).background(Color.black, in: RoundedRectangle(cornerRadius: 10))
                            Text(label).font(.system(size: 10)).foregroundStyle(.white)
                        }
                    }
                }
            }
        }.padding(12).background(Color(white: 0.15)).fixedSize()
        try render(sheet.scaleEffect(2, anchor: .topLeading).frame(width: 1420, height: 400, alignment: .topLeading),
                   size: NSSize(width: 1420, height: 400), name: "eyes-expressions", output: output)
        // Timed moments on the eyes' own clock: nodding off, waking with a start, finishing sparkles.
        let moments: [(mood: CompanionMood, previous: CompanionMood, times: [TimeInterval], label: String)] = [
            (.sleeping, .ready, [0.3, 0.55, 0.8, 1.45, 1.9, 2.4], "Nodding off"),
            (.ready, .sleeping, [0.02, 0.08, 0.16, 0.3, 0.45, 0.7], "Waking"),
            (.done, .working, [0.1, 0.2, 0.35, 0.5, 0.7, 0.95], "Done")]
        let motionSheet = VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(moments.enumerated()), id: \.offset) { _, moment in
                HStack(spacing: 10) {
                    Text(moment.label).font(.system(size: 10)).foregroundStyle(.white).frame(width: 64, alignment: .leading)
                    ForEach(moment.times, id: \.self) { since in
                        VStack(spacing: 4) {
                            EyesDrawing(expansion: 0, mood: moment.mood, previousMood: moment.previous, sinceMood: since,
                                        sinceGlance: 100, sinceAttach: 100, time: 0, receiving: 0, pointer: .zero, blink: 0,
                                        reducedMotion: false)
                                .frame(width: 76, height: 64).background(Color.black, in: RoundedRectangle(cornerRadius: 10))
                            Text(String(format: "%.2f s", since)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.white)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Text("Booped").font(.system(size: 10)).foregroundStyle(.white).frame(width: 64, alignment: .leading)
                ForEach([0.04, 0.1, 0.18, 0.3, 0.45, 0.7] as [TimeInterval], id: \.self) { since in
                    VStack(spacing: 4) {
                        EyesDrawing(expansion: 0, mood: .ready, previousMood: .ready, sinceMood: 100, sinceGlance: 100,
                                    sinceAttach: 100, time: 0, receiving: 0, pointer: .zero, blink: 0, reducedMotion: false,
                                    sincePoke: since)
                            .frame(width: 76, height: 64).background(Color.black, in: RoundedRectangle(cornerRadius: 10))
                        Text(String(format: "%.2f s", since)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.white)
                    }
                }
            }
            HStack(spacing: 14) {
                Text("Writing").font(.system(size: 10)).foregroundStyle(.white).frame(width: 64, alignment: .leading)
                LiveActivityGlyph(kind: .working, symbol: LiveActivity.writingSymbol, written: 12, reducedMotion: false, size: 32)
                LiveActivityGlyph(kind: .working, symbol: "terminal.fill", reducedMotion: false, size: 32)
            }.padding(8).background(Color.black, in: RoundedRectangle(cornerRadius: 10))
        }.padding(12).background(Color(white: 0.15)).fixedSize()
        try render(motionSheet.scaleEffect(2, anchor: .topLeading).frame(width: 1240, height: 880, alignment: .topLeading),
                   size: NSSize(width: 1240, height: 880), name: "eyes-motion", output: output)
        try render(MarkdownContentView(text: response.text).padding(20).frame(width: 560).background(Color.black)
            .foregroundStyle(CompanionStyle.text).environment(\.colorScheme, .dark),
            size: NSSize(width: 560, height: 420), name: "markdown-blocks", output: output)
        try renderIsland(output: output, temporary: temporary, preferences: preferences)
        try renderDelegation(output: output, temporary: temporary, preferences: preferences)
        try renderFork(output: output, temporary: temporary, preferences: preferences)
        try renderRewind(output: output, temporary: temporary, preferences: preferences)
    }

    @MainActor static func image<V: View>(_ content: V, size: NSSize) throws -> NSImage {
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        hosting.layoutSubtreeIfNeeded()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            throw NSError(domain: "InterfacePreview", code: 3)
        }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        window.close()
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }

    /// Tile still frames into one contact sheet.
    @MainActor static func writeSheet(_ frames: [NSImage], columns: Int, cell: NSSize, name: String, output: URL) throws {
        let rows = (frames.count + columns - 1) / columns
        let size = NSSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))
        let sheet = NSImage(size: size)
        sheet.lockFocus()
        for (index, frame) in frames.enumerated() {
            let column = index % columns
            let row = index / columns
            frame.draw(in: NSRect(x: CGFloat(column) * cell.width, y: size.height - CGFloat(row + 1) * cell.height,
                                  width: cell.width, height: cell.height))
        }
        sheet.unlockFocus()
        guard let tiff = sheet.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "InterfacePreview", code: 4)
        }
        try data.write(to: output.appendingPathComponent("\(name).png"))
        print("\(name): \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }

    /// A desktop backdrop with a menu bar, so island tiers read in context.
    @MainActor static func desktop<Content: View>(width: CGFloat, height: CGFloat, band: CGFloat,
                                                 @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.56), Color(red: 0.72, green: 0.62, blue: 0.58)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().fill(Color.white.opacity(0.18)).frame(height: band)
            HStack {
                Text("  Finder   File   Edit   View").font(.system(size: 12, weight: .medium))
                Spacer()
                Text("Mon 9:41  ").font(.system(size: 12, weight: .medium))
            }.foregroundStyle(.white.opacity(0.9)).frame(height: band)
            content()
        }
        .frame(width: width, height: height, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    /// Glance, announcement, and aura fixtures with their own model and storage.
    @MainActor static func renderIsland(output: URL, temporary: URL, preferences: UserDefaults) throws {
        let model = AppModel(storageURL: temporary.appendingPathComponent("island-sessions.json"), playsSounds: false,
                             client: PreviewTransport(), preferences: preferences)
        defer { model.shutdown() }
        let now = Date()
        var waiting = CompanionSession(id: "plan", runtimeID: "live-plan", title: "Plan the next release", state: .waiting,
                                       messages: [ChatMessage(role: "user", text: "Draft the release plan.")])
        waiting.updatedAt = now.addingTimeInterval(-40)
        var working = CompanionSession(id: "compare", runtimeID: "live-compare", title: "Compare the implementation options",
                                       state: .working,
                                       messages: [ChatMessage(role: "user", text: "Compare both options.", createdAt: now.addingTimeInterval(-84))],
                                       tools: [ToolActivity(id: "t1", name: "terminal", detail: "swift test --filter NotchGlanceTests")])
        working.runtime = .codex
        working.updatedAt = now.addingTimeInterval(-3)
        var finished = CompanionSession(id: "review", title: "Website accessibility review", state: .finished,
                                        messages: [ChatMessage(id: "review-turn", role: "user", text: "Review the plan.",
                                                               createdAt: now.addingTimeInterval(-134)),
                                                   ChatMessage(role: "assistant", text: "## Ready for review\nKeyboard focus now follows the reading order, and every control has a visible label.")])
        finished.updatedAt = now.addingTimeInterval(-240)
        finished.changes = [TurnChanges(id: "review-turn", workspace: "/Users/me/Developer/site",
                                        files: [ChangedFile(path: "Sources/Navigation.swift", additions: 84, deletions: 6),
                                                ChangedFile(path: "Sources/Labels.swift", additions: 31, deletions: 2),
                                                ChangedFile(path: "Sources/FocusOrder.swift", additions: 3, deletions: 0),
                                                ChangedFile(path: "Tests/AccessibilityTests.swift", additions: 2, deletions: 0)])]
        // The compare run, after its tests failed: a real failed session with the runtime's reason.
        var failed = working
        failed.state = .failed
        failed.tools = [ToolActivity(id: "t1", name: "terminal", detail: "swift test --filter NotchGlanceTests", state: .failed)]
        failed.messages.append(ChatMessage(role: "assistant", text: "Running the glance tests before comparing both options."))
        let failure = "swift test exited with code 1: 3 tests failed in NotchGlanceTests (row height, stop button, timer)."
        var read = CompanionSession(id: "sounds", title: "Refine the sound palette", state: .finished,
                                    messages: [ChatMessage(role: "assistant", text: "Regenerated all seven cues with balanced loudness.")])
        read.runtime = .claude
        read.updatedAt = now.addingTimeInterval(-7_200)
        read.acknowledgeResult()
        model.sessions = [finished, working, waiting, read]
        model.currentID = "review"
        model.requests = [PendingRequest(id: "q", kind: .clarification, title: "Hermes has a question",
                                         detail: "Which milestone should ship first: the glance or the aura?",
                                         choices: [], sessionID: "live-plan")]
        model.reducedMotion = true
        let external = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), topInset: 0,
                                     leftArea: nil, rightArea: nil, indicatorCount: model.sessionIndicators.count)
        let notched = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 32,
                                    leftArea: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                    rightArea: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
                                    indicatorCount: model.sessionIndicators.count)
        let sceneWidth: CGFloat = 760
        func scene(_ geometry: NotchGeometry, _ presentation: NotchPresentation, height: CGFloat,
                   aura: (NotchAnnouncement.Kind, AuraSample)? = nil) -> some View {
            // Centre the physical camera (or the simulated band) in the scene.
            let originX = sceneWidth / 2 - (geometry.hasHardware ? geometry.hardware.midX : geometry.screen.midX)
            let frame = presentation.frame
            let x = frame.minX + originX
            return desktop(width: sceneWidth, height: height, band: geometry.bandHeight) {
                ZStack(alignment: .topLeading) {
                    if geometry.hasHardware {
                        UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8).fill(.black)
                            .frame(width: geometry.hardware.width, height: geometry.hardware.height)
                            .offset(x: geometry.hardware.minX + originX)
                    }
                    if let aura {
                        NotchAuraView.drawing(kind: aura.0, sample: aura.1, notch: frame.size,
                                              cornerRadius: presentation.cornerRadius, margin: NotchAuraPanel.margin)
                            .frame(width: frame.width + 2 * NotchAuraPanel.margin, height: frame.height + NotchAuraPanel.margin)
                            .offset(x: x - NotchAuraPanel.margin)
                    }
                    UnifiedNotchView(model: model)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: x)
                }
                .frame(width: sceneWidth, height: height, alignment: .topLeading)
            }
        }
        for (name, base) in [("external", external), ("physical", notched)] {
            var geometry = base
            geometry.glanceRows = model.glanceEntries.count
            model.geometry = geometry
            model.glancing = true
            model.notchPresentation = .glance(geometry)
            try render(scene(geometry, model.notchPresentation, height: 240), size: NSSize(width: sceneWidth, height: 240),
                       name: "island-glance-\(name)", output: output)
            model.glancing = false
            model.notchPresentation = .resting(geometry)
            try render(scene(geometry, model.notchPresentation, height: 90), size: NSSize(width: sceneWidth, height: 90),
                       name: "island-resting-\(name)", output: output)
            for kind in NotchAnnouncement.Kind.allCases {
                model.sessions = [finished, working, waiting, read]
                let announcement = try announce(model, kind, failed: failed, failure: failure)
                geometry.announcing = true
                geometry.announcementWidth = announcement.labelWidth
                model.geometry = geometry
                model.notchPresentation = .resting(geometry)
                let sample = NotchAuraTimeline.sample(kind, elapsed: kind == .finished || kind == .hello ? 0.9 : kind == .failed ? 0.3 : 0.55,
                                                      reducedMotion: false)
                try render(scene(geometry, model.notchPresentation, height: 90, aura: (kind, sample)),
                           size: NSSize(width: sceneWidth, height: 90),
                           name: "island-announce-\(kind)-\(name)", output: output)
                geometry.announcing = false
            }
            model.sessions = [finished, working, waiting, read]
            model.setAnnouncementForPreview(nil)
            model.geometry = geometry
        }
        // Live activity: a glyph per busy session in the right shoulder (their
        // dots fold in), including one waiting for an answer.
        func live(_ base: NotchGeometry) -> NotchGeometry {
            var geometry = base
            let activity = model.liveActivity
            let indicators = model.sessionIndicators
            geometry.indicatorCount = indicators.filter { !(activity?.sessionIDs.contains($0.id) ?? false) }.count
            geometry.liveContentWidth = activity?.contentWidth ?? 0
            geometry.liveSessionIDs = activity?.sessionIDs ?? []
            return geometry
        }
        let allSessions = model.sessions
        let allRequests = model.requests
        for (variant, keep) in [("working", ["compare", "review", "sounds"]), ("waiting", ["plan", "compare", "sounds"]),
                                ("solo", ["compare", "sounds"])] {
            model.sessions = allSessions.filter { keep.contains($0.id) }
            model.requests = keep.contains("plan") ? allRequests : []
            for (name, base) in [("external", external), ("physical", notched)] where variant != "solo" || name == "physical" {
                let geometry = live(base)
                model.geometry = geometry
                model.notchPresentation = .resting(geometry)
                try render(scene(geometry, model.notchPresentation, height: 90), size: NSSize(width: sceneWidth, height: 90),
                           name: "island-live-\(variant)-\(name)", output: output)
            }
        }
        model.sessions = allSessions
        model.requests = allRequests
        // Interactive glance: an approval answered in place, and a running row.
        model.requests = [PendingRequest(id: "approve", kind: .approval, title: "Hermes needs permission",
                                         detail: "Run swift test --filter NotchGlanceTests", choices: ["once", "session", "deny"],
                                         sessionID: "live-plan")]
        for (name, base) in [("physical", notched)] {
            var geometry = live(base)
            geometry.glanceRows = model.glanceEntries.count
            geometry.glanceActionRows = model.glanceEntries.filter { $0.quickReply != nil }.count
            model.geometry = geometry
            model.glancing = true
            model.notchPresentation = .glance(geometry)
            try render(scene(geometry, model.notchPresentation, height: 270), size: NSSize(width: sceneWidth, height: 270),
                       name: "island-glance-interactive-\(name)", output: output)
            model.glancing = false
        }
        model.requests = [PendingRequest(id: "pick", kind: .clarification, title: "Hermes has a question",
                                         detail: "Which milestone should ship first?", choices: ["The glance", "The aura", "Both"],
                                         sessionID: "live-plan")]
        var choiceGeometry = live(external)
        choiceGeometry.glanceRows = model.glanceEntries.count
        choiceGeometry.glanceActionRows = model.glanceEntries.filter { $0.quickReply != nil }.count
        model.geometry = choiceGeometry
        model.glancing = true
        model.notchPresentation = .glance(choiceGeometry)
        try render(scene(choiceGeometry, model.notchPresentation, height: 270), size: NSSize(width: sceneWidth, height: 270),
                   name: "island-glance-choices-external", output: output)
        model.glancing = false
        model.requests = allRequests
        // Hold to ask: the listening island with nothing heard yet, with two lines
        // (the newest words lighter), and with a prompt past its six lines.
        let question = "What is the weather like in Berlin tomorrow morning,"
        for (variant, heard, volatile) in [("empty", "", ""), ("words", question, "and should I bring a jacket"),
                                           ("long", String(repeating: question + " ", count: 8), "and one last thing")] {
            for (name, base) in [("external", external), ("physical", notched)] where variant == "words" || name == "physical" {
                model.dictation.setListeningForPreview(volatile: volatile, level: 0.7)
                model.setAskingForPreview(heard)
                var geometry = live(base)
                geometry.askBodyHeight = model.askBodyHeight
                model.geometry = geometry
                model.notchPresentation = .ask(geometry)
                try render(scene(geometry, model.notchPresentation, height: 190), size: NSSize(width: sceneWidth, height: 190),
                           name: "island-ask-\(variant)-\(name)", output: output)
            }
        }
        // Released: the words are settled and on their way as the island closes.
        model.dictation.cancel()
        model.setAskingForPreview(nil)
        try render(scene(model.geometry!, model.notchPresentation, height: 190), size: NSSize(width: sceneWidth, height: 190),
                   name: "island-ask-sent-physical", output: output)
        model.quickAsk = nil
        // A filmstrip of the completion aura around the plain resting band.
        model.geometry = notched
        model.notchPresentation = .resting(notched)
        let times: [TimeInterval] = [0.18, 0.4, 0.62, 0.8, 1.05, 1.5]
        let strip = VStack(spacing: 0) {
            ForEach(times, id: \.self) { time in
                ZStack(alignment: .topTrailing) {
                    scene(notched, model.notchPresentation, height: 86,
                          aura: (.finished, NotchAuraTimeline.sample(.finished, elapsed: time, reducedMotion: false)))
                    Text(String(format: "t = %.2f s", time)).font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white).padding(.top, 60).padding(.trailing, 14)
                }
            }
        }
        try render(strip, size: NSSize(width: sceneWidth, height: 86 * CGFloat(times.count)),
                   name: "island-aura-finished-filmstrip", output: output)
        // Morph filmstrips on the one clock: resting → glance (spring), then
        // glance → full panel (ease-out), sampled at fixed times.
        var morphGeometry = notched
        morphGeometry.glanceRows = model.glanceEntries.count
        model.geometry = morphGeometry
        let opening = UnifiedNotchMotion(from: .resting(morphGeometry), to: .glance(morphGeometry), startedAt: 0)
        let promoting = UnifiedNotchMotion(from: .glance(morphGeometry), to: .expanded(morphGeometry), startedAt: 0)
        let liveGeometry = live(notched)
        let liveOpening = UnifiedNotchMotion(from: .resting(notched), to: .resting(liveGeometry), startedAt: 0)
        let popping = UnifiedNotchMotion(from: .launchSeed(morphGeometry), to: .hello(morphGeometry), startedAt: 0, curve: .liquid)
        let settling = UnifiedNotchMotion(from: .hello(morphGeometry), to: .resting(morphGeometry), startedAt: 0, curve: .liquid)
        for (name, motion, samples, height) in [("launch-pop", popping, [0.1, 0.2, 0.3, 0.4, 0.55, 1.4], CGFloat(100)),
                                                ("launch-settle", settling, [0.1, 0.2, 0.3, 0.4, 0.55, 1.4], CGFloat(100)),("glance-open", opening, [0.04, 0.08, 0.14, 0.22, 0.32, 0.46], CGFloat(250)),
                                                ("glance-promote", promoting, [0.04, 0.09, 0.14, 0.2, 0.28, 0.5], CGFloat(250)),
                                                ("live-open", liveOpening, [0.03, 0.07, 0.11, 0.16, 0.24, 0.46], CGFloat(60))] {
            let morphHeight = height
            // Show the materialize blur and stagger the real motion produces.
            model.reducedMotion = false
            defer { model.reducedMotion = true }
            model.glancing = name == "glance-open"
            model.expanded = name == "glance-promote"
            model.geometry = name == "live-open" ? liveGeometry : morphGeometry
            var frames: [NSImage] = []
            for time in samples {
                model.notchPresentation = motion.presentation(at: time)
                let view = scene(name == "live-open" ? liveGeometry : morphGeometry, model.notchPresentation, height: morphHeight)
                    .overlay(alignment: .bottomTrailing) {
                        Text(String(format: "t = %.2f s", time)).font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white).padding(10)
                    }
                frames.append(try image(view, size: NSSize(width: sceneWidth, height: morphHeight)))
            }
            try writeSheet(frames, columns: 2, cell: NSSize(width: sceneWidth, height: morphHeight),
                           name: "island-morph-\(name)", output: output)
        }
        // The resting contour leaning toward the pointer, settled at each position.
        model.glancing = false
        model.expanded = false
        model.geometry = notched
        model.notchPresentation = .resting(notched)
        let restSize = model.notchPresentation.size
        var pullFrames: [NSImage] = []
        for (label, x, y) in [("Far", restSize.width - 30, CGFloat(110)), ("Near", restSize.width - 20, 70),
                              ("Closest", restSize.width + 4, 44), ("Left", CGFloat(-28), 46),
                              ("Below", restSize.width / 2, 52), ("Lower right", restSize.width + 18, 54)] as [(String, CGFloat, CGFloat)] {
            var pull = NotchPull()
            for _ in 0..<120 { pull = pull.stepped(toward: CGPoint(x: x, y: y), size: restSize, elapsed: 1.0 / 60) }
            model.notchPull = pull
            let originX = sceneWidth / 2 - notched.hardware.midX
            let view = scene(notched, model.notchPresentation, height: 130)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "cursorarrow").font(.system(size: 18)).foregroundStyle(.white)
                        .shadow(radius: 1).offset(x: model.notchPresentation.frame.minX + originX + x - 4, y: y - 3)
                }
                .overlay(alignment: .bottomLeading) {
                    Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).padding(10)
                }
            pullFrames.append(try image(view, size: NSSize(width: sceneWidth, height: 130)))
        }
        model.notchPull = NotchPull()
        try writeSheet(pullFrames, columns: 2, cell: NSSize(width: sceneWidth, height: 130),
                       name: "island-pointer-pull", output: output)
        // The working rim light at fixed lap positions on the open island.
        let panel = external.expandedFrame.size
        let laps: [CGFloat] = [0.1, 0.3, 0.55, 0.8, 1.0]
        let rim = HStack(spacing: 16) {
            ForEach(laps, id: \.self) { head in
                ZStack(alignment: .bottomTrailing) {
                    Color.black
                    WorkingRimLight.light(head: head, cornerRadius: 22,
                                          fade: UnifiedNotchView.edgeFade(band: external.bandHeight, height: panel.height))
                    Text(String(format: "lap %.2f", head)).font(.system(size: 18, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white).padding(24)
                }
                .frame(width: panel.width, height: panel.height)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
            }
        }.padding(16).background(Color(red: 0.36, green: 0.42, blue: 0.56))
        let rimSize = NSSize(width: (panel.width + 16) * CGFloat(laps.count) + 16, height: panel.height + 32)
        try render(rim.frame(width: rimSize.width, height: rimSize.height), size: rimSize, name: "island-working-rim", output: output)
        // Another session's result while the panel is open on this one.
        model.glancing = false
        model.expanded = true
        model.geometry = external
        model.notchPresentation = .expanded(external)
        model.page = .session
        model.currentID = "review"
        model.panelToast = NotchAnnouncement(kind: .finished, sessionID: "compare", title: "Compare the implementation options",
                                             detail: "Option B keeps one presentation clock and needs no second window.")
        try render(UnifiedNotchView(model: model), size: external.expandedFrame.size, name: "island-panel-toast", output: output)
        model.panelToast = nil
        model.expanded = false
        // Empty glance: nothing has run yet.
        model.sessions = [CompanionSession(id: "fresh", title: "New session")]
        model.requests = []
        var quiet = external
        quiet.indicatorCount = 0
        quiet.glanceRows = model.glanceEntries.count
        model.geometry = quiet
        model.glancing = true
        model.notchPresentation = .glance(quiet)
        try render(scene(quiet, model.notchPresentation, height: 150), size: NSSize(width: sceneWidth, height: 150),
                   name: "island-glance-empty", output: output)
        model.glancing = false
        try renderMascot(model: model, sessions: allSessions, requests: allRequests, failed: failed, failure: failure,
                         external: external, notched: notched,
                         scene: {
                             // Compact appearances trim the sheets; load each endpoint before its offscreen capture.
                             model.mascotLibrary.prepare(Array(model.mascotLibrary.clips.keys), synchronously: true)
                             try render(scene($0, $1, height: $2, aura: $3), size: NSSize(width: sceneWidth, height: $2),
                                        name: $4, output: output)
                         },
                         output: output)
    }

    /// Announces a fixture moment the way runtime events do, so the band and
    /// stage show the snapshotted message: the review's answer, the failed
    /// compare run's reason, the release plan's question, or the hello.
    @MainActor static func announce(_ model: AppModel, _ kind: NotchAnnouncement.Kind,
                                    failed: CompanionSession, failure: String) throws -> NotchAnnouncement {
        switch kind {
        case .hello: model.setAnnouncementForPreview(AppModel.helloAnnouncement)
        case .finished: model.announce(.finished, sessionID: "review")
        case .needsInput: model.announce(.needsInput, sessionID: "plan")
        case .failed:
            model.sessions = model.sessions.map { $0.id == failed.id ? failed : $0 }
            model.announce(.failed, sessionID: failed.id, failure: failure)
        }
        guard let announcement = model.announcement else { throw CocoaError(.featureUnsupported) }
        return announcement
    }

    /// Each rendered mascot (characters without assets are skipped): the stage
    /// for each moment, the open panel's header, and every clip with the live
    /// eyes on the face (checks the anchors), stage clips on their island edge.
    @MainActor static func renderMascot(model: AppModel, sessions: [CompanionSession], requests: [PendingRequest],
                                        failed: CompanionSession, failure: String,
                                        external: NotchGeometry, notched: NotchGeometry,
                                        scene: (NotchGeometry, NotchPresentation, CGFloat, (NotchAnnouncement.Kind, AuraSample)?, String) throws -> Void,
                                        output: URL) throws {
        let characters = MascotCharacter.allCases.filter { MascotLibrary.library($0).isAvailable }
        let skipped = MascotCharacter.allCases.filter { !characters.contains($0) }
        if !skipped.isEmpty { print("Skipping mascots without rendered assets: \(skipped.map(\.label).joined(separator: ", "))") }
        for character in characters {
            let library = MascotLibrary.library(character)
            library.maxDecodedSheets = library.clips.count
            library.prepare(Array(library.clips.keys), synchronously: true)
        }
        let style = model.updateStyle
        let appearance = model.companionAppearance
        let character = model.mascotCharacter
        model.updateStyle = .popup
        defer { model.updateStyle = style; model.companionAppearance = appearance; model.mascotCharacter = character }
        model.sessions = sessions
        model.requests = requests
        let approval = PendingRequest(id: "approve", kind: .approval, title: "Hermes needs permission",
                                      detail: "swift test --filter NotchGlanceTests --parallel --num-workers 4", choices: ["once", "session", "deny"],
                                      sessionID: "live-plan")
        let choice = PendingRequest(id: "pick", kind: .clarification, title: "Claude Code", detail: "Which milestone should ship first?",
                                    choices: ["The glance", "The aura", "Both together in one release"], sessionID: "live-plan")
        // The eyes once, then each rendered mascot.
        let looks: [(CompanionAppearance, MascotCharacter?)] = [(.eyes, nil)] + characters.map { (.mascot, $0) }
        func suffix(_ look: (CompanionAppearance, MascotCharacter?)) -> String { look.1.map { "-\($0.rawValue)" } ?? "-eyes" }
        for (name, base) in [("physical", notched), ("external", external)] {
            for look in looks {
                model.companionAppearance = look.0
                if let mascot = look.1 { model.mascotCharacter = mascot }
                for (variant, kind) in [("finished", NotchAnnouncement.Kind.finished), ("failed", .failed),
                                        ("question", .needsInput), ("choice", .needsInput),
                                        ("approval", .needsInput), ("hello", .hello)]
                    where name == "physical" || variant == "finished" {
                    model.requests = variant == "approval" ? [approval] : variant == "choice" ? [choice] : requests
                    model.sessions = sessions
                    _ = try announce(model, kind, failed: failed, failure: failure)
                    model.staging = true
                    var geometry = base
                    geometry.stageBodyHeight = model.stageBodyHeight
                    model.geometry = geometry
                    model.notchPresentation = .stage(geometry)
                    let sample = NotchAuraTimeline.sample(kind, elapsed: kind == .failed ? 0.3 : 0.9, reducedMotion: false)
                    try scene(geometry, model.notchPresentation, max(200, geometry.stageFrame.height + 30), (kind, sample),
                              "island-stage-\(variant)-\(name)\(suffix(look))")
                }
                model.updateStyle = .compact
                model.staging = false
                model.sessions = sessions
                let announcement = try announce(model, .finished, failed: failed, failure: failure)
                var geometry = base
                geometry.announcing = true
                geometry.announcementWidth = announcement.labelWidth
                model.geometry = geometry
                model.notchPresentation = .resting(geometry)
                let sample = NotchAuraTimeline.sample(.finished, elapsed: 0.9, reducedMotion: false)
                try scene(geometry, model.notchPresentation, 90, (.finished, sample), "island-compact\(suffix(look))-\(name)")
                model.updateStyle = .popup
            }
        }
        model.staging = false
        model.setAnnouncementForPreview(nil)
        model.requests = requests
        // The open panel: the mascot stands in the header's left column.
        model.expanded = true
        model.geometry = notched
        model.notchPresentation = .expanded(notched)
        model.page = .session
        model.currentID = "review"
        for look in looks {
            model.companionAppearance = look.0
            if let mascot = look.1 { model.mascotCharacter = mascot }
            // The full panel's character is independent of the update layout too.
            model.updateStyle = .compact
            try scene(notched, model.notchPresentation, notched.expandedFrame.height + 20, nil,
                      "island-panel\(suffix(look))-physical")
        }
        model.expanded = false
        for character in characters {
            let library = MascotLibrary.library(character)
            // Selecting another character above trimmed this one's sheets.
            library.prepare(Array(library.clips.keys), synchronously: true)
            try renderMascotClips(library: library, name: "mascot-clips-\(character.rawValue)", output: output)
            try renderMascotMotion(library: library, geometry: notched, id: character.rawValue, output: output)
            try renderMascotBoop(library: library, id: character.rawValue, output: output)
        }
    }

    /// One cell of a clip on a stretch of stage: the island above its bottom edge
    /// (black), the 16-point overhang band below it (grey, clipped at its end),
    /// and stage clips placed by their edge line with the eyes clipped above it.
    @MainActor static func mascotCell(library: MascotLibrary, side: CGFloat, frame: MascotTimeline.Frame, eyes: EyesDrawing,
                                      spotlight: Color? = nil, wobble: CGSize = CGSize(width: 1, height: 1)) -> some View {
        let standing = library.ground + MascotLayout.stageStanding / MascotLayout.stageSide
        let edge = standing * side
        let overhang = MascotLayout.overhang * side / MascotLayout.stageSide
        let scene = MascotScene(size: CGSize(width: side, height: edge + overhang), restCenter: .zero, restScale: 1,
                                figure: CGRect(x: 0, y: 0, width: side, height: side), reveal: 1, closing: false,
                                spotlight: spotlight, spotlightAmount: spotlight == nil ? 0 : 1, ground: library.ground,
                                stageWeight: 1, onStage: true)
        return ZStack(alignment: .top) {
            Color(white: 0.3)
            Color.black.frame(height: edge)
            MascotDrawing(scene: scene, eyes: eyes, frame: frame, fading: nil, library: library, wobble: wobble)
        }
        .frame(width: side, height: edge + overhang)
        .clipped()
    }

    /// Every clip, base then stage variants, sampled across its length.
    @MainActor static func renderMascotClips(library: MascotLibrary, name: String, output: URL) throws {
        let moods: [String: CompanionMood] = ["emerge": .ready, "idle": .ready, "work": .working, "done": .done,
                                              "wave": .waiting, "wait": .waiting, "fail": .failed, "sad": .failed]
        let order = ["emerge", "idle", "work", "done", "wave", "wait", "fail", "sad"]
        let clips = (order + order.map { MascotLibrary.stagePrefix + $0 }).filter { library.clips[$0] != nil }
        let side: CGFloat = 120
        let cellHeight = (library.ground + MascotLayout.stageStanding / MascotLayout.stageSide) * side
            + MascotLayout.overhang * side / MascotLayout.stageSide
        let columns = 8
        let sheet = VStack(alignment: .leading, spacing: 6) {
            ForEach(clips, id: \.self) { clip in
                HStack(spacing: 4) {
                    let ledge = library.clips[clip]?.ledge
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clip).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                        if let ledge { Text(String(format: "ledge %.3f", ledge)).font(.system(size: 9)).foregroundStyle(.white.opacity(0.6)) }
                    }
                    .frame(width: 84, alignment: .leading)
                    let count = library.clips[clip]?.frames ?? 1
                    let mood = moods[clip.replacingOccurrences(of: MascotLibrary.stagePrefix, with: "")] ?? .ready
                    ForEach(0..<columns, id: \.self) { column in
                        let index = column * (count - 1) / (columns - 1)
                        mascotCell(library: library, side: side, frame: .init(clip: clip, index: index), eyes: previewEyes(mood, time: 0))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(alignment: .bottomTrailing) {
                                Text("\(index)").font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.6)).padding(3)
                            }
                    }
                }
            }
        }.padding(10).background(Color(white: 0.15)).fixedSize()
        let size = NSSize(width: 10 * 2 + 84 + 4 + CGFloat(columns) * (side + 4),
                          height: 10 * 2 + CGFloat(clips.count) * (cellHeight + 6))
        try render(sheet.frame(width: size.width, height: size.height, alignment: .topLeading), size: size, name: name, output: output)
    }

    /// A boop on the header's and the stage's idle pose: the jelly wobble and the eyes' reaction.
    @MainActor static func renderMascotBoop(library: MascotLibrary, id: String, output: URL) throws {
        let times: [TimeInterval] = [0, 0.04, 0.08, 0.14, 0.2, 0.26, 0.34, 0.45, 0.6, 0.85]
        let side: CGFloat = 120
        let clips = ["idle", library.variant("idle", onStage: true)]
        let sheet = VStack(alignment: .leading, spacing: 6) {
            ForEach(clips, id: \.self) { clip in
                HStack(spacing: 4) {
                    ForEach(times, id: \.self) { time in
                        mascotCell(library: library, side: side, frame: .init(clip: clip, index: 0),
                                   eyes: EyesDrawing(expansion: 0, mood: .ready, previousMood: .ready, sinceMood: 100,
                                                     sinceGlance: 100, sinceAttach: 100, time: 0, receiving: 0, pointer: .zero,
                                                     blink: 0, reducedMotion: false, sincePoke: time),
                                   wobble: MascotTimeline.wobble(sincePoke: time, reducedMotion: false))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(alignment: .bottomTrailing) {
                                Text(String(format: "%.2f", time)).font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.6)).padding(3)
                            }
                    }
                }
            }
        }.padding(10).background(Color(white: 0.15)).fixedSize()
        let cellHeight = (library.ground + MascotLayout.stageStanding / MascotLayout.stageSide) * side
            + MascotLayout.overhang * side / MascotLayout.stageSide
        let size = NSSize(width: 20 + CGFloat(times.count) * (side + 4), height: 20 + 2 * (cellHeight + 6))
        try render(sheet.frame(width: size.width, height: size.height, alignment: .topLeading), size: size,
                   name: "mascot-boop-\(id)", output: output)
    }

    @MainActor static func previewEyes(_ mood: CompanionMood, previous: CompanionMood? = nil, since: TimeInterval = 0.6,
                                       time: TimeInterval, pointer: CGSize = .zero, blink: CGFloat = 0) -> EyesDrawing {
        EyesDrawing(expansion: 0, mood: mood, previousMood: previous ?? mood, sinceMood: since, sinceGlance: 100, sinceAttach: 100,
                    time: time, receiving: 0, pointer: pointer, blink: blink, reducedMotion: false)
    }

    /// The mascot in motion through the real drawing code at fixed times: the
    /// eyes travelling onto the face as the stage springs open (stage clips,
    /// overhang allowed), and an animated reel of every act on the stage at
    /// 24 fps. Not a recording of the live window.
    @MainActor static func renderMascotMotion(library: MascotLibrary, geometry: NotchGeometry, id: String, output: URL) throws {
        let emergeLength = library.emergeLength(onStage: true)
        let opening = UnifiedNotchMotion(from: .resting(geometry), to: .stage(geometry), startedAt: 0)
        let emergenceTimes: [TimeInterval] = (1...6).map { 0.3 + (emergeLength - 0.3) * Double($0) / 6 }
        let times: [TimeInterval] = [0, 0.06, 0.12, 0.2, 0.3] + emergenceTimes + [emergeLength + 0.6]
        let stage = geometry.stageFrame
        let rowHeight = stage.height + MascotLayout.overhang + 8
        let strip = VStack(spacing: 6) {
            ForEach(times, id: \.self) { time in
                let presentation = opening.presentation(at: time)
                let scene = MascotLayout.scene(presentation, geometry: geometry, ground: library.ground, staging: true,
                                               expanded: false, spotlight: NotchAnnouncement.Kind.finished.color)
                let frame = library.frame(MascotPerformance(.celebrating, start: 0), appeared: 0, at: time, onStage: true,
                                          reducedMotion: false)
                let silhouette = UnevenRoundedRectangle(bottomLeadingRadius: presentation.cornerRadius,
                                                        bottomTrailingRadius: presentation.cornerRadius)
                ZStack(alignment: .topLeading) {
                    silhouette.fill(.black)
                        .frame(width: presentation.frame.width, height: presentation.frame.height)
                    MascotDrawing(scene: scene, eyes: previewEyes(.done, previous: .ready, since: time, time: time),
                                  frame: frame, fading: nil, library: library)
                        .frame(width: scene.size.width, height: scene.size.height)
                        .clipShape(silhouette.path(in: CGRect(x: 0, y: 0, width: presentation.frame.width,
                                                              height: presentation.frame.height + MascotLayout.overhangClip(presentation))))
                }
                .offset(x: presentation.frame.minX - stage.minX)
                .frame(width: stage.width + 40, height: rowHeight, alignment: .topLeading)
                .overlay(alignment: .topTrailing) {
                    Text(String(format: "%.2f s · %@ %d", time, frame.clip, frame.index)).font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.white)
                }
            }
        }.padding(10).background(Color(red: 0.36, green: 0.42, blue: 0.56)).fixedSize()
        let stripSize = NSSize(width: stage.width + 60, height: CGFloat(times.count) * (rowHeight + 6) + 20)
        try render(strip.frame(width: stripSize.width, height: stripSize.height, alignment: .topLeading), size: stripSize,
                   name: "mascot-stage-reveal-\(id)", output: output)

        // The reel: each act's entrance, then a little of its loop, as the stage plays them.
        func seconds(_ clip: String, _ fallback: TimeInterval) -> TimeInterval {
            library.frameCounts[library.variant(clip, onStage: true)].map { Double($0) / library.fps } ?? fallback
        }
        let program: [(clip: String, mood: CompanionMood, seconds: TimeInterval, tint: Color?)] = [
            ("emerge", .ready, emergeLength, nil), ("idle", .ready, 1.25, nil),
            ("done", .done, seconds("done", 2.4), NotchAnnouncement.Kind.finished.color), ("idle", .ready, 0.5, nil),
            ("work", .working, 3.0, nil), ("wave", .waiting, seconds("wave", 2.3), IslandStyle.amber),
            ("wait", .waiting, 2.0, IslandStyle.amber),
            ("fail", .failed, seconds("fail", 2.0), NotchAnnouncement.Kind.failed.color), ("sad", .failed, 1.25, NotchAnnouncement.Kind.failed.color)]
        let side: CGFloat = 180
        let cellHeight = (library.ground + MascotLayout.stageStanding / MascotLayout.stageSide) * side
            + MascotLayout.overhang * side / MascotLayout.stageSide
        let url = output.appendingPathComponent("mascot-reel-\(id).gif")
        let total = program.reduce(0) { $0 + Int(($1.seconds * library.fps).rounded()) }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, total, nil) else {
            throw AppError("Could not create the mascot reel.")
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var clock: TimeInterval = 0
        var previous = CompanionMood.ready
        for act in program {
            let count = Int((act.seconds * library.fps).rounded())
            let clip = library.variant(act.clip, onStage: true)
            for index in 0..<count {
                let local = Double(index) / library.fps
                let time = clock + local
                let frames = library.clips[clip]?.frames ?? 1
                let eyes = previewEyes(act.mood, previous: previous, since: local, time: time,
                                       pointer: CGSize(width: 2.4 * sin(time * 0.9), height: 0.8 * sin(time * 0.55)),
                                       blink: CGFloat(MascotMotion.blinkAmount(at: time + 6)))
                let view = mascotCell(library: library, side: side, frame: .init(clip: clip, index: index % frames), eyes: eyes,
                                      spotlight: act.tint)
                if let image = try self.image(view, size: NSSize(width: side, height: cellHeight))
                    .cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary:
                                                                    [kCGImagePropertyGIFDelayTime: 1 / library.fps]] as CFDictionary)
                }
            }
            clock += Double(count) / library.fps
            previous = act.mood
        }
        guard CGImageDestinationFinalize(destination) else { throw AppError("Could not write the mascot reel.") }
    }
}
