import SwiftUI

/// The Goal control's label in the row under the composer: “Goal”, “Goal · 3 of 10”, or paused.
struct GoalButtonLabel: View {
    var goal: SessionGoal?

    var body: some View {
        let title = goal.map { $0.isActive ? "Goal · \($0.turns) of \($0.limit)" : "Goal · Paused" } ?? "Goal"
        // Only a tight row needs the glyph, in place of the words.
        ViewThatFits(in: .horizontal) {
            Text(title).lineLimit(1).monospacedDigit()
            Image(systemName: "scope").font(.system(size: PanelTheme.pick(10.5, 11, 10)))
        }
        .foregroundStyle(CompanionStyle.secondary)
    }
}

/// The bounded Goal overlay: what done means and how many turns it may take, then how far it is.
struct GoalPanel: View {
    @ObservedObject var model: AppModel
    var session: CompanionSession
    var close: () -> Void
    @State private var editing: Bool
    @State private var objective: String
    @State private var cap: Int
    @FocusState private var writing: Bool

    init(model: AppModel, session: CompanionSession, close: @escaping () -> Void) {
        self.model = model
        self.session = session
        self.close = close
        _editing = State(initialValue: session.goal == nil)
        _objective = State(initialValue: session.goal?.objective ?? "")
        _cap = State(initialValue: session.goal?.cap ?? SessionGoal.defaultCap)
    }

    static let help = "Set a goal and the agent keeps working, turn after turn, until it is done"

    var body: some View {
        Group {
            if editing || session.goal == nil { form } else if let goal = session.goal { status(goal) }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(CompanionStyle.secondary)
        .padding(14)
        .onChange(of: session.goal == nil) { _, cleared in if cleared { editing = true; objective = ""; cap = SessionGoal.defaultCap } }
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(CompanionStyle.text)
                .lineLimit(1).monospacedDigit().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            QuietIconButton(symbol: "xmark", label: "Close goal", size: 18, action: close)
        }
    }

    private var form: some View {
        let ready = !objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let new = session.goal == nil
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                header(new ? "Set a goal" : "Edit goal")
                Text(new ? "The agent keeps working until this is done." : "The agent reads the change with its next turn.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("For example: every test passes on a clean checkout", text: $objective, axis: .vertical)
                .gitField(lines: 3...6)
                .foregroundStyle(CompanionStyle.text)
                .focused($writing)
                .accessibilityLabel("What done means")
            HStack(spacing: 6) {
                Text("Stop after")
                NotchStepper(value: $cap, range: SessionGoal.caps, label: "Stop after") { "\($0) \($0 == 1 ? "turn" : "turns")" }
                Spacer(minLength: 0)
                if !new {
                    Button("Cancel") { editing = false; objective = session.goal?.objective ?? ""; cap = session.goal?.cap ?? cap }
                        .buttonStyle(NotchPillButtonStyle(small: true))
                }
                Button(new ? "Start" : "Save") {
                    if new {
                        model.startGoal(session.id, objective: objective, cap: cap)
                        close()
                    } else {
                        model.editGoal(session.id, objective: objective, cap: cap)
                        editing = false
                    }
                }
                .buttonStyle(NotchPillButtonStyle(prominent: true, small: true)).disabled(!ready)
            }
        }
        .onAppear { writing = true }
    }

    private func status(_ goal: SessionGoal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Goal")
            Text(goal.objective).font(.system(size: 12.5)).foregroundStyle(CompanionStyle.text).lineLimit(5).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                GoalBar(goal: goal)
                HStack(spacing: 8) {
                    if let reason = goal.pauseReason {
                        Text(reason).foregroundStyle(goal.pause == .cap || goal.pause == .limit ? CompanionStyle.amber : CompanionStyle.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("Turn \(goal.turns) of \(goal.limit)").monospacedDigit()
                }
                .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 6) {
                if goal.isActive {
                    Button("Pause") { model.pauseGoal(session.id) }.buttonStyle(NotchPillButtonStyle(small: true))
                } else {
                    Button(goal.turns >= goal.limit ? "Continue for \(goal.cap) more" : "Resume") { model.resumeGoal(session.id) }
                        .buttonStyle(NotchPillButtonStyle(prominent: true, small: true))
                }
                Button("Edit") { editing = true; objective = goal.objective; cap = goal.cap }.buttonStyle(NotchPillButtonStyle(small: true))
                Spacer(minLength: 0)
                Button("Remove") { model.clearGoal(session.id) }.buttonStyle(NotchTextButtonStyle())
                    .help("Ends the goal; the conversation stays")
            }
        }
    }
}

/// How much of the goal's turn limit is used.
private struct GoalBar: View {
    var goal: SessionGoal

    var body: some View {
        let used = min(1, Double(goal.turns) / Double(max(1, goal.limit)))
        let shape = RoundedRectangle(cornerRadius: PanelTheme.pick(1.5, 1.5, 0), style: .continuous)
        shape.fill(Color.white.opacity(0.1))
            .overlay(alignment: .leading) {
                GeometryReader { area in
                    shape.fill(goal.isActive ? CompanionStyle.accent : goal.pause == .cap || goal.pause == .limit ? CompanionStyle.amber : CompanionStyle.secondary)
                        .frame(width: area.size.width * used)
                }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
    }
}
