import Foundation

extension CompanionSession {
    /// Work a sleeping Mac would stall. A turn waiting on you is not, and neither is one that
    /// has said nothing for an hour, so a forgotten dev server cannot drain the battery. A child
    /// that waits for you leads what the session shows, but not here: another may still be working.
    func needsMacAwake(now: Date = Date()) -> Bool {
        nativeActivityUnverified == nil && now.timeIntervalSince(updatedAt) < 3_600
            && (state == .working || agents.contains { $0.state == .working })
    }
}

extension AppModel {
    static let keepAwakeKey = "notch.keepAwake"

    /// Holds off idle sleep while an agent works, and for a minute after for the turn that may
    /// follow. The display still sleeps, and so does a Mac whose lid is closed. The host asks twice a second.
    func updateKeepAwake(now: Date = Date()) {
        if !keepAwake { awakeUntil = .distantPast }
        else if sessions.contains(where: { $0.needsMacAwake(now: now) }) { awakeUntil = now.addingTimeInterval(60) }
        if now >= awakeUntil { releaseKeepAwake() }
        else if awakeActivity == nil {
            awakeActivity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "An agent is working in Notch Companion")
        }
    }

    func releaseKeepAwake() {
        awakeActivity.map(ProcessInfo.processInfo.endActivity)
        awakeActivity = nil
    }
}
