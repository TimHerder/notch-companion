# Native runtime adapters

The companion routes Hermes, Codex, OpenCode, Pi, OpenClaw, Claude Code,
DeepSeek Harness, Antigravity CLI, Cursor CLI and GitHub Copilot CLI through
`RuntimeTransport`. Each
uses its existing native setup. [Verification](verification.md) records installed
versions, real checks and open acceptance work; [adapter
acceptance](multi-harness-handover.md) defines the required checks, upstream
protocol references and distribution boundaries. A technical interface does not
establish permission to redistribute a runtime or offer its subscription login.

## Multi-harness contract

`RuntimeKind` preserves unknown persisted strings: an unavailable future adapter
cannot discard the registry or fall through to Hermes/Codex. Runtime
installation, canonical profile, project directory and native session identity
stay separate. OpenClaw adds its configured agent to the canonical
state-directory identity, encoded without delimiter collisions. Started
conversations keep their identity when defaults change; draft/profile changes
clear obsolete model metadata.

No agent frontend starts at launch. Sends, explicit model requests and setup
connection checks connect the needed route. Model discovery never saves an
unlisted conversation or sends a prompt: DeepSeek ACP and Claude reuse an
initialized session in the same project, Pi reuses a matching session or briefly
opens `pi --mode rpc --no-session`, and OpenCode reads its native HTTP provider
catalog. The first send uses the configured native model unless the user selects
another. Catalogs and context are scoped to profile and project. Billing totals
are never interpreted as current occupancy; unknown usage stays unknown.

`runtime.configuredProfiles` stores the canonical profile of a successful
Settings connection check. Finding an executable alone does not make a harness
ready. Readiness survives orderly disconnects and restarts; location changes and
failed connections invalidate it, and checks cancelled by reconnect or a
location change cannot register stale setup. The draft's harness dropdown lists
only ready, supported profiles without pending location changes; all ten stay
in Settings. A new draft prefers the ready `runtime.default`, then the first
ready harness. With none ready, the UI links to Settings and disables Send while
keeping drafts and attachments. Picker selection launches nothing. Established
conversations keep their runtime/profile and recovery controls when setup is
unavailable. Setup never installs, upgrades, signs in or collects provider
credentials. Claude, Antigravity, Cursor and Copilot (`requiresProjectTrust`) need a saved
project-trust decision before headless hooks load; changing the profile or
project invalidates it.

| Adapter | Native frontend and profile | Boundaries |
| --- | --- | --- |
| Hermes | Authenticated headless frontend; selected native Hermes profile | Read-only authentication and source/config protections ([Shared Hermes](#shared-hermes)). |
| Codex | `codex app-server`; selected `CODEX_HOME` | See [Codex](#codex). |
| OpenCode | Owned `opencode serve`, native V1/V2 HTTP/SSE; `OPENCODE_CONFIG_DIR`, project `cwd` | Version/schema-guarded 1.18.34–1.18.x and 2.0.30–2.0.x. Paginated history, exact resume, tools, permissions/questions, session models, owned parent/child status. Saved protections from the older ACP frontend stay intact. |
| DeepSeek Harness | `dsh --profile <existing-name>` with original `$DSH_HOME/profiles/<name>` | ACP. Never creates or patches an `acp`/`sdk` replacement profile. Resume, tools, approvals, negotiated model/image/context support. |
| Pi | `pi --mode rpc`; `PI_CODING_AGENT_DIR`, native session file | Native extensions/dialogs, tools, per-session models, images, settled lifecycle. Context from `get_session_stats.contextUsage` only. Bundled process-only extension provides `notch_ask_user`. Terminal-rendered extension UI and built-in tool approvals are unavailable. |
| OpenClaw | Authenticated WebSocket to the existing loopback Gateway; selected agent | Protocol 4 pairing, sessions/history, chat, approvals/questions, models, tool/child activity, delegation tools through a second role-`node` connection. Never starts/stops the Gateway. Remote/TLS unsupported. |
| Claude Code | Installed unmodified `claude --print` stream-json; `CLAUDE_CONFIG_DIR`, trusted `cwd` | Native hooks/memory, exact UUID resume, models, permissions/questions, child events. Context = latest parent request's input/cache counts against the reported window. Never `--bare`, an SDK replacement or copied credentials; bypass only for confirmed [Full access](#permission-modes). |
| Antigravity CLI | Installed [`agy acp`](https://antigravity.google/docs/ide/extensions/acp/) (ACP v1, shared ACP adapter) with its cached sign-in, never `authenticate`; original `~/.gemini/antigravity-cli`, trusted `cwd` | Exact conversation IDs and resume, file references, tools, approvals, native questions, Auto-edit/Plan modes, model discovery and exact-ID switching, delegation hosting. Context only from ACP `usage_update`. Images when `initialize` advertises them (1.5.25 does). Native permission rules still decide which actions ask. |
| Cursor CLI | Installed `cursor-agent acp` after `authenticate` with `cursor_login`; native `~/.cursor`, trusted `cwd` | Shared ACP adapter. `cursor/ask_question` → question card, `cursor/create_plan` → plan approval, answered in the documented `outcome` shape; requests without `sessionId` are attributed by `toolCallId` or the sole active session, else declined. Sign-in stays with `cursor-agent login`; no profile override. |
| GitHub Copilot CLI | Installed [`copilot --acp --stdio`](https://docs.github.com/en/copilot/reference/acp-server), never `authenticate`; selected `COPILOT_HOME`, trusted `cwd` | Shared ACP adapter. `session/load` replay, tools, approvals, images, models from the `model` config option, Plan mode, delegation hosting. ACP `-32000` before sign-in becomes a `copilot login` hint (`initialize` succeeds signed out, so Settings readiness doesn't prove sign-in). Questions aren't offered (no elicitation form). Its own permission settings decide which actions ask. The saved home is pinned like Claude's: a custom one is set, the default `~/.copilot` stays implicit and an inherited other home is removed, so a session never opens in another home's store. |

### Installed harness compatibility

**Processes and environment.** `NativeJSONProcess` owns bounded JSONL framing,
FIFO final-frame delivery, stale-generation filtering and EOF-first cleanup;
stderr is drained, never stored raw. Reopening waits for retiring owned processes
to release native persistence. Each protocol owns its correlation, deadlines and
terminal semantics: Pi waits for settled lifecycle, OpenClaw uses run/sequence
identities, Claude keeps active children beyond a parent result. ACP Stop
answers the session's open requests as cancelled after `session/cancel`. A
turn's 30-minute deadline restarts while it waits on the user and after each
answer. Expiry sends `session/cancel` for that turn only, with a notice, and
keeps it busy for a 45-second grace: the agent's answer, a result or an
error, settles it as failed and never as a definitive rejection (an error
before any output leaves the send unconfirmed); only a missing answer restarts
the shared process, also leaving the send unconfirmed. A process exit or lost acknowledgement never implies a successful
turn. Native provider/tool environment is kept; inherited host-chat session
IDs, frontend IPC and unrelated runtime identity are removed
(`RuntimeEnvironment.native`). Finder launches get
user/Homebrew search paths, never shell rc evaluation or another app's login.
Claude's default profile leaves `CLAUDE_CONFIG_DIR` unset (setting even the
default path changes its login lookup); a matching inherited override keeps its
exact spelling and a custom profile is pinned explicitly.

**OpenCode.** The server uses a random process-only Basic credential on an
OS-selected loopback port. Subscriptions and bounded snapshots follow exact
owned parent/child identities, and snapshot revisions stop old idle responses
overwriting newer work. Each snapshot rechecks immediate child identities
(including nested descendants); if the set changed, the root stays busy while a
fresh snapshot runs, so a child whose SSE events lag is not missed. A prompt is
posted only after a verified-idle snapshot (briefly rechecked within the
session-opening settling window). A session's native agent is kept on later
turns. Input usage is an estimate; limits come from the native catalog. V2 uses
`/api` endpoints, a fixed `opencode` Basic username, startup-address wire
selection and version/schema checks before session creation. V2 catalogs use the
canonical project, filter disabled entries and keep the native selection ID;
model changes use the session model endpoint and verify readback before Send.
History and inbox entries keep exact client message IDs; queued input, pending
forms/permissions and owned descendants keep work busy. Forms keep field keys,
option values, descriptions and multi-select; unsupported conditional/external
forms are declined visibly.

**Pi.** Models load with `get_state` and `get_available_models`. The temporary
`--no-session` discovery frontend loads the normal profile, project and
extensions, receives no prompt or model command, and closes after discovery or
failure. Context refreshes after responses, compaction and settlement from
`contextUsage` only; null clears stale occupancy. Extensions are passed with
`--extension` without editing the profile or replacing existing extensions.
Question choices include a written answer.

**Antigravity.** One owned `agy acp` process serves every session of the native
profile. Before a session opens, models come from `agy --output-format json
models` and `--print /model`, which start no turn and save no conversation. An
open session's catalog is its ACP `models` state, which uses the same IDs; its
`model` config option names only the family (the thinking level is separate), so
it never replaces the exact model. A change on an idle session uses
`session/set_model`; agy keeps it per session and its empty reply is the only
readback. A cold resume reports the native default, so the saved choice is
applied again before the next send. The global model setting is never changed.
agy's load accepts an ID it never saved, so a resume first pages
`session/list` and refuses an ID agy does not list, unless nothing was ever sent
to that conversation (an unprompted conversation is not listed yet). Resume
replays no history, so history stays incomplete. Questions arrive as
`session/request_permission` with `interaction_` tool-call IDs, because the
companion advertises no elicitation form to agy; their options are answers (one
choice, no written answer), never approvals, and an ambiguous one is cancelled
with a notice. Tool titles drop agy's `Running ` prefix, so the companion's own
tools get their labels.

**OpenClaw.** The companion reads only the selected Gateway/agent configuration
and connects to loopback. It owns a separate device identity and scoped Gateway
credential in Keychain (not copied OAuth). Pairing and scopes stay
Gateway-controlled. Text attachments use native file tools, images the Gateway
attachment format; work folders stay inside the agent workspace. The read-only
JSON5 include resolver follows native merge order, nested relative includes and
`OPENCLAW_INCLUDE_ROOTS`, with canonical and lexical containment, guarded
regular-file reads, cycle/depth/size bounds and no hardlinks. Configuration,
environment and auth are never rewritten.

**History and delivery receipts.** No adapter imports an external roster or
recreates native history from the companion transcript, and incomplete replay
never replaces preserved local history. **Check last send** accepts an exact
native receipt even when display history is partial: OpenClaw checks the saved
input run ID and native input custody; OpenCode uses persisted message IDs and
its unbounded message endpoint. Absence from partial history never proves
non-delivery. DeepSeek, Pi, Claude, Antigravity and ID-less ACP replay keep
unresolved intents protected; no automatic retry is offered. Queued native
input, pending questions/permissions and children stay busy beyond an interim
parent answer.

A quiescent unconfirmed send shows **Send unconfirmed** with an unread failure
dot (not an input-request dot). Reading it or **Mark all as read** acknowledges
that exact send ID persistently, removing it from **Needs you** and **Unread**;
intent, identity, transcript and recoverable input remain, and the next send
still checks delivery. An unresolved intent on a live session blocks silent
reload; a detached historical intent survives Quit/Reconnect without counting as
active work. Native busy/child snapshots are tracked before delivery
reconciliation. Live parent/child work, real questions and unverified native
activity keep their indicators regardless of reading.

## Composer steering and queuing

Return steers while running; Command–Return queues. Both send normally when
idle. Queueing uses the durable `queuedSends` registry and ordinary
`prompt.submit`, so every harness (including Legacy Hermes) supports follow-ups.
Attachments stay with their queued message. User queues are FIFO and wait for
owned children as well as the parent.

| Harness/interface | Steering | Native mechanism and limits |
| --- | --- | --- |
| Codex app-server | Text/files/images | `turn/steer` with `expectedTurnId`, exact client message ID, text and `localImage` inputs. |
| Pi RPC | Text/files/images | Native [`steer`](https://pi.dev/docs/latest/rpc-commands#steer); `agent_settled` stays the completion boundary. |
| Shared Hermes | Text/file references | Typed `session.steer {session_id, text}`; only `status: queued` is acceptance, `rejected` restores the draft. Images require queuing. Acceptance does not prove the model saw it (Hermes may defer during compaction). |
| OpenCode 2 HTTP | Text/files/images | [`POST /api/session/{sessionID}/prompt`](https://dev.opencode.ai/v2/docs/api) with `delivery: steer` and an exact inbox receipt; only after negotiating `opencode-http-v2`. |
| OpenCode 1 HTTP | Queue only | No delivery distinction. |
| Claude Code | Text/files/images | User input with `priority: now`, `origin: {kind: human}` ([SDK changelog](https://github.com/anthropics/claude-agent-sdk-typescript/blob/main/CHANGELOG.md#03286)). Enabled only when `system/init` reports CLI 2.x ≥ 2.1.286. |
| DeepSeek, Cursor and Copilot ACP v1 | Queue only | Standard [`session/prompt`](https://agentclientprotocol.com/protocol/v1/prompt-turn) has no same-turn steering. |
| Antigravity ACP v1 | Queue only | agy [steers](https://antigravity.google/docs/ide/extensions/acp/) with a second `session/prompt` during a turn; the shared ACP adapter allows one prompt per session, so it queues. |
| OpenClaw Gateway | Queue only | Upstream [`/steer`](https://docs.openclaw.ai/tools/steer) can fall back to a normal turn and has no verified receipt/run mapping here. |
| Legacy Hermes | Queue only | Protected bridge. |

Steering stages the draft/files and saves a `PendingSubmission` with
`isSteering` before delivery. Its user row belongs to the running turn,
preserving changes and child ownership. Ordinary turn events cannot confirm it:
only its correlated receipt or the explicit native-history check clears the
intent. Definitive rejection restores the draft beside newer typing; ambiguous
delivery blocks retries. Steering never silently becomes a new turn or an
interrupt. **Steer now** on a queued message takes the same path with that
entry's ID, text and files: it leaves the queue in the save that stages it, a
definitive refusal returns it to its place in the queue (the draft is
untouched), and ambiguous delivery keeps the intent protected. **Edit** moves
an entry back into an empty composer in one save.

Claude: only human composer input takes the priority path with `origin: human`;
delegation messages are never labeled human. The adapter waits for the exact
`command_lifecycle.command_uuid` receipt (or matching user replay), never an
original-turn result; `refused` restores the draft. Accepted IDs survive resume
in-process; a fresh process cannot prove absent history. Pending inputs and
native background tasks prevent premature completion. Every `task_started` holds
the turn open, but only an agent's task (`task_type` `local_agent`,
`remote_agent` or `in_process_teammate`; without the field, one started by an
`Agent`/`Task` call) emits `subagent.start` and `subagent.complete`: a
background shell, monitor or workflow is not a Team agent, and its exit status
is not the turn's. Session-state events are
enabled process-locally, and Stop sends `cancel_queued` so pending steering
cannot restart work.

[Scheduled tasks](interaction-design.md#scheduled-tasks) and PR watch
messages ([Git actions](interaction-design.md#change-summaries)) are agent-kind
queue entries (`scheduled:<name>`, `scheduledLate:<name>`, `prWatch`): unlike
other agent messages they wait, as user messages do, for the session's own
turn and its app-owned children, are not
paused by Stop, keep Quit/Reconnect waiting until sent (unless their delivery
failed), and are delivered on launch. Their IDs derive from the task and
occurrence, or from the watch and its message count (`Delegation.derivedID`),
so a restart finds one already queued or sent and adopts it as the task's last
run instead of adding another. A failed delivery releases a deferred
Quit/Reconnect and does not block Return, Git actions or Edit from here. It is
tried again after the turn of the next message its session's harness accepts
(as are other agents' messages and failed wakes), or at the next launch. A
scheduled run starts its own turn for change cards, like the user's prompt.
Scheduled tasks live in `scheduled-tasks.json` beside the registry (mode 0600;
a file that exists but cannot be read or decoded is left untouched and not
overwritten); a task stores its next occurrence and the latest calendar day a
run, catch-up or skip covered.

Queue entries' attachment and pause fields are optional for older registries.
Stop, failure, disconnect and restart pause the queue (with resume/cancel
controls); a failed head blocks later entries. An entry goes out by itself
(`isDeliverable`) unless it is paused, failed in this run or is before its
`notBefore`; only one that does keeps the session from being idle for Return,
Git actions and `notch_session_wait`. Nothing is delivered while a Git action,
or a rewind restoring files, runs in the session's checkout; it follows when
that ends. Delivery uses the ordinary
staged/pending protections without overwriting the current draft; after restart
a staged entry is kept once, not also restored into the editor. After a quit
during delivery, an entry already in the transcript is dropped on load, and so
is the unconfirmed send when its staged copy holds the text for Check last send.
An unconfirmed send without staged text (an agent's message, a notice, or an
older registry's user entry) stays queued: it waits for Check last send, which
drops it once delivery is confirmed or lets it be delivered when the send proves absent.
Edit and Steer refuse an ID that is the unconfirmed send or in the transcript. Paused queues do
not keep the app busy. **Resume at reset** is an ordinary user entry with
optional `notBefore` (the reset) and `resumesTurnID` (the limit-stopped turn's
visible user row), so older registries decode. Delivery skips an entry before
its `notBefore`; restart, Stop, failure and disconnect never pause a resume
entry, and one not yet due does not keep the app busy. A one-shot timer (and
launch) runs delivery when one comes due. At delivery it is dropped unless that
turn's row is still the latest visible user row of the current native session
(after Start fresh it never is) and the user did not stop that turn (Stop
records the turn before interrupting, so a limit failure arriving afterwards
schedules nothing, and removes a resume already scheduled for the session).
A session last reopened without complete native history (`history_complete:
false`, as Claude Code and Pi report) cannot prove that nothing was sent
natively meanwhile, so its resume is dropped with a notice instead of sent; a
resume reaches Claude Code or Pi only while the session stayed open since the
limit stop. The check runs again inside `submit` after `ensureRuntime`
restores native history, before any send intent: a newer message found there
drops the entry unsent. Native work found while reopening keeps the entry until
that work ends. Any send through
`submit` drops the session's other resume entries as it appends its row, and
Start fresh drops them too. A failed resume send is dropped, not
retried; an uncertain one keeps the usual Check last send protection. Approval and question cards stay authoritative; sending
cannot bypass them.

## Goals

A goal keeps a top-level session working across turns until a definition of
done is met. The registry saves it as the optional `goal` field
(`SessionGoal`: objective, cap, current limit, turns sent, pause reason, latest
goal turn); a goal this build cannot read is dropped, never the conversation.
Delegated children have none.

| Harness | Native goal mechanism | Used here |
| --- | --- | --- |
| Codex app-server | `thread/goal/set`/`get`/`clear` and `thread/goal/updated` (`goals` feature, stable in 0.162.1): an objective with a token budget; on an idle turn end the runtime starts a continuation turn itself, and the model reports `complete` or `blocked` through its `update_goal` tool. | No. Its continuation turns have no user message, so this app's turns (each keyed by a visible user row), Check last send's user-turn count and changes baselines cannot attribute them; it has no turn cap, and an active goal continues after the next turn of a relaunched app. |
| Claude Code | `/goal <condition>` as user input: a session Stop hook that keeps the same turn going until it judges the condition met; trusted workspaces with hooks allowed only. | No. It runs inside one turn, so a turn cap and per-turn pausing cannot apply, and its progress event (`active_goal`) is undocumented for stream-json. Typing `/goal` in the composer still reaches Claude Code as its own command. |
| Antigravity CLI, OpenCode | None found (installed `agy` and OpenCode 2.0.30). | — |
| Every other harness | None known. | — |

Every harness therefore runs the **companion loop**:

- Start queues one message (`ChatMessage.goal` kind, label **Goal**)
  stating the definition of done and asking the agent, when it is fully met, to
  end its final answer with a short summary and a last line containing exactly
  `GOAL COMPLETE`. Every goal message is an ordinary `QueuedSend` delivered by
  `submit` with its ID as the turn ID, so staging, send intents, receipts,
  duplicate protection and Check last send apply unchanged. It waits for the
  session and its children like a user's queued message, and Quit waits for it.
- At `message.complete` (`goalTurnEnded`): when the turn's final answer (its last
  assistant text after its user row) has `GOAL COMPLETE` as its last non-empty
  line, outside a fenced (a fence is indented at most three spaces and closed
  only by the same character, at least as long) or indented code block and not
  quoted, the goal ends
  and a `goalReached` session marker holds the paragraph above it. A
  decorated, partial or mid-answer marker does not count. Otherwise, a turn
  that finished (not waiting on children) queues one follow-up (“Continue
  working toward the goal: … Reply with GOAL COMPLETE on its own last line when
  it is fully done.”) and counts it, unless the goal is paused, a goal message
  is already queued, a question from the turn or an approval is open (the
  user's reply is their own turn, whose end continues), Quit or Reconnect is
  waiting, or the turns sent reached the limit (paused at the cap; Continue
  allows another cap). A goal message already waiting (a goal started during
  the turn) is sent instead of a new one. A turn whose follow-up is queued is
  not announced. Edit rewrites an unsent goal message with the new definition. A
  turn that ends before its send is acknowledged still continues (its own
  delivered entry does not count as queued), and a parent turn that settles
  when its last child finishes or is stopped (native, app-owned or a side
  chat) is evaluated then.
- A user's own message never counts and never pauses the goal. Stop (recorded
  before the interrupt), a failed or interrupted turn, a disconnect, a refused
  goal send (never retried) and a usage limit pause it and drop an unsent
  follow-up, uncounted. `submit` checks, after its asynchronous setup and before
  the send intent, that a goal message is still queued, so Pause, Clear or Stop
  during setup leaves it unsent. Resume at reset continuing the latest goal
  turn counts as a goal turn however it ends (so repeated limits keep to the
  cap) and lifts the limit pause when it finishes; it is not offered for a goal
  turn once the goal has used its turns.
- At launch an unsent follow-up is dropped and an active or limit-paused goal
  reads paused (“Goal paused when the app quit”). A Resume at reset already
  scheduled may still run as before, but the goal sends nothing until Resume.

## Composer commands and file mentions

The composer's `/` list (see [interaction design](interaction-design.md#conversation-usability-and-session-management))
offers only what the harness itself reports and runs when the command arrives
as `/name …` in an ordinary message through this app's send path. The app
defines no commands of its own here. Adapters report a session's list as the
normalized `session.commands {session_id, commands: [{name, description, hint}]}`
event, emitted again whenever the harness reports a change. `AppModel` keeps it
in memory per session and, for drafts, per profile and folder; it is never
saved and never reaches a runtime.

| Harness | `/` list | Source and limits |
| --- | --- | --- |
| Claude Code | Yes | The `initialize` control response's `commands` (name, description, `argumentHint`), which lists only commands that run in print mode: skills, custom and plugin commands and non-interactive built-ins. Read again whenever a session's process opens. `/clear` is left out: it moves the conversation to a new native session the app would no longer follow. |
| Pi | Yes | RPC [`get_commands`](https://pi.dev/docs/latest/rpc-commands#get_commands) after a session opens: extension commands, prompt templates and `skill:` skills, which `prompt` runs or expands. Built-in TUI commands are not listed. Pi refuses an extension command sent as a steer while it works; queue it instead. |
| DeepSeek, Antigravity, Cursor, Copilot (ACP v1) | When reported | ACP [`available_commands_update`](https://agentclientprotocol.com/protocol/slash-commands) (name, description, `input.hint`), whenever the agent sends it; agents run them from `session/prompt` text. An update sent before `session/new` returns is not attributed. |
| Codex app-server | No | Its slash commands belong to the terminal UI, and its skills are invoked by `$name` mentions or skill inputs, not `/name` text. |
| OpenCode (1 and 2 HTTP) | No | Commands run through the separate session command endpoint; the prompt endpoint this adapter uses sends `/name` as plain text. |
| Shared Hermes | No | Commands and skills run through `command.dispatch`; `prompt.submit` sends `/name` as plain text. |
| OpenClaw, Legacy Hermes | No | No command listing is used. |

The `@` list reads the session's working folder. In a Git work tree it runs
`git ls-files --cached --others --exclude-standard -z` (read-only, bounded by
`WorkspaceChanges.run`'s timeout, keeping the first 4 MB of a larger listing;
a listing Git fails shows nothing rather than ignoring `.gitignore`); elsewhere it walks the folder, skipping
hidden files, packages and common build folders (`node_modules`, `build`,
`dist`, `target`, `DerivedData`, `Pods`, `__pycache__`, `venv`, `out`), at most
12 levels deep. In the home folder itself it also skips the folders macOS guards
with a privacy prompt and `Library`. Either way it stops at 20,000 paths. It
runs off the main thread, is cached per folder in memory and is listed again
in the background when the cache is more than 30 seconds old. Choosing writes
plain text; nothing is attached or sent to a runtime by the list.

## Shared architecture

`RuntimeTransport` is the shared `@MainActor` conversation contract.
`RuntimeRouter` owns the adapters and normalizes their events for the app model.

## Session identity and ownership

Each registry entry stores runtime, canonical profile path, native `storedID`,
working folder, local conversation ID, drafts, attachment references, read
receipts, `lastSeenAt` (optional; older entries decode without it), which
only drives the derived auto-archive, and `snoozedUntil` (optional, likewise),
which only hides the entry from the active list until it wakes, and `isPinned`
(older entries decode unpinned), which only lists it under Pinned and keeps it
from auto-archiving. None reaches a runtime. `earlierStoredIDs` (optional) lists the native sessions a
conversation used before **Start fresh**, oldest first, and `limitResets`
(defaulted) keeps when the limit that stopped a turn resets, keyed by its
visible user row. `runtimeID` is a connection-local alias cleared on restart. Native IDs are never rewritten
into another profile's IDs. The router isolates identical
live and request IDs across runtimes/profiles; a connection failure interrupts
only that route, and an unavailable installation does not disable others.
Projects derive from each entry's working folder, or for a worktree session its
`worktree.project`; there is no project field. `worktreeBase` (a draft's New
worktree base) and `worktree` (the app-created worktree) are optional, so older
registries decode without them; neither reaches a runtime, which sees only the
working folder. `forkedFrom` and a message's `nativeID` are optional too (see
[forks](#forks-and-side-chats)).
`pullRequestWatch` (optional) holds a watched pull request's
reported check, review and comment IDs; it calls only the user's `gh`, never a
runtime.

Only companion-created entries (and their delegated children) appear in lists,
search, navigation and indicators. The router refuses `session.list`, ignores
unknown-session events and requires the local identity for create/resume. The
native store stays authoritative; the JSON registry is UI metadata, not an agent
home. Codex's native source may be `vscode`, so source is never an ownership
filter.

**Titles.** A new session shows the first 64 characters of its first prompt
until its runtime names it. A runtime that names its own sessions is sent only
a chosen title with `session.create` (a rename before the first send, a
delegator's, or `create_sessions`'s `title`); without one it names the session
and reports the name as `session.title`. The app applies it only while the
title is still automatic (`titleIsAutomatic`, saved; older entries decode as
chosen), so a rename is never replaced and stays local. Delegated children keep
their delegator's title. The other runtimes are sent the automatic title too,
as their native name. A title that reads exactly `New session` is the
placeholder however it got there: the next send replaces it. A create or resume
result may carry `title` (OpenCode's, for a name generated while the app was
away), applied by the same rule.

| Runtime | Where the name comes from |
| --- | --- |
| Claude Code | Print mode names a session only on request: the first prompt of a session created without a title also sends the control request `generate_session_title {description: prompt, persist: true}`, which saves the name in the native transcript. It is optional: unanswered after 60 seconds or rejected by an older CLI, the prompt's opening words stay. |
| OpenCode | A session created without a `title` gets the server's name after its first prompt: `session.renamed` (2.x) or `session.updated`'s `info.title` (1.x). The dated placeholder (`New session - <ISO time>`) is never reported. Resume returns the saved name as `title`. |
| Hermes | Its own `session.title` event (a derived title first, then the model's). |
| Antigravity, Cursor, DeepSeek, Copilot | ACP `session_info_update` with a `title`; without one the prompt's opening words stay. |
| Codex, Pi, OpenClaw | None (`namesOwnSessions` is false). Codex app-server leaves a thread unnamed (its terminal UI names threads client-side), Pi only has names set by `/name` or the host, and OpenClaw derives a label from the first message. The prompt's opening words stay, here and as the native name. |

Saved app preferences beat environment overrides. Hermes profile fallback is
`NOTCH_HERMES_SOURCE_HOME`, `HERMES_HOME`, then `~/.hermes`; Codex uses
`CODEX_HOME` then `~/.codex`. The default never follows Hermes's mutable
active-profile marker. A profile change affects only the current unstarted draft
and future sessions; started, submitted, ambiguous and legacy conversations keep
their identity, and a moved draft drops its model override/context metadata.
Installation changes apply on reconnect with the usual wait/stop/cancel policy.
Reconnect invalidates cached catalogs and ignores replies from older
connections.

`RuntimeInstallation` searches explicit app locations,
`NOTCH_HERMES_SOURCE`/`NOTCH_CODEX_EXECUTABLE`, PATH, user/Homebrew bins,
literal official Hermes wrappers, Hermes source-root hints and known
Codex/ChatGPT app bundles. It never runs a shell or reads credentials. An invalid
explicit location fails with guidance rather than choosing another installation.
Hermes needs a checkout with `hermes_cli/main.py` and either a `venv`/`.venv`
Python or the managed `.hermes/bin/hermes` launcher, which wins over an old
venv; only its literal interpreter path is read. Bootstrap uses existing native
dependencies with lazy installs and update completion disabled. Arbitrary
pipx/package layouts are unsupported.

## Shared Hermes

`SharedHermesClient` launches the installed interpreter with the bundled
`hermes_frontend.py`, which imports `hermes_cli.main` once (never as a second
`__main__`) and runs `hermes serve` on an ephemeral loopback port with explicit
`--profile` and `serve --isolated`, so the profile stays pinned and no re-exec
discards process-local protections. Swift connects to `/api/ws` with a random
process-only credential and ephemeral URLSession. `session.create` sends
`source: notch_companion` and `follow_profile_config: true`. Hermes persists
history in its usual store and owns session search and memory; the adapter never
inserts rows or copies memory.

The launcher adds a process-local platform hint describing the notch's Markdown
and asking for files as `MEDIA:/absolute/path` lines. Nothing is written; a
user's `platform_hints.notch_companion` overrides it, and an incompatible Hermes
keeps no hint. Once a session asks for delegation, the hint also carries the
delegation instructions and the launcher adds the companion's tools
([Delegation](#delegation)).

Hermes builds with typed wire contracts reject unknown params (error 4000), so
the adapter strips companion-only fields (`project_trusted`,
`activity_unverified`, `pending_turn_id`, `turn_id`, `delegation`,
`native_submission_attempted`) and resume's `cwd`. Those
builds also use JSON-RPC server→client requests (`srq-…` ids): after
`gateway.ready` the adapter sends `client.capabilities {server_requests: true}`,
ignoring rejection from builds without it, which keep `*.request`/`*.respond`.
`approval` and `clarify` become the existing cards: approvals answer with a
response frame; each clarify answer goes through `clarify.lock`, the last lock
resolving the request. `request.cancel` removes the card; `open_requests` on
resume are re-delivered. Other server requests (sudo, secret, vault, desktop
bridges, setup, unknown) get an immediate `-32601` decline and a notice.

**Authentication.** `hermes_shared_auth.py` installs read-only guards before
frontend initialization. Hermes resolves provider, model, endpoint, environment
and static keys itself; profile dotenv loading is kept, inherited
frontend/gateway/session identity removed. Finder launches cannot see
shell-only exports, so credentials belong in Hermes's own setup/.env. Static
credential pools keep native selection and process-local cooldowns but never
persist changes or admit OAuth grants. Codex access tokens are read from native
stores, reread after owner renewal and never refreshed here. Supported: native
API-key providers, named custom endpoints, keyless/local endpoints, read-only
Hermes Codex OAuth and Hermes's official Claude subscription plugin. Declined
until a reviewed adapter exists: other OAuth, Copilot token exchange, cloud SDK
credential chains (Bedrock, Vertex, Entra), other external-process providers and
Codex subprocess transport. The refusal names the provider.

The Claude plugin (`claude-subscription-directsdk-experimental`) runs the user's
own Claude Code for each request. Claude Code stays the owner of its login: it
reads, renews and saves it, and the sandbox lets only a program signed as
`com.anthropic.claude-code` write `~/.claude/.credentials.json` and
`~/.claude.json`. The plugin probes `claude` when it is imported and when it
lists models, so its program is verified first: before any plugin loads, and
after every profile reload, the guard pins the plugin's own command setting in
this process to a Claude Code whose Anthropic signature `codesign` verifies (the
user's configured one, else `claude` on the path), or to `/usr/bin/false` when
there is none. In this process every
direct start of `claude` is checked again, by file identity, so a replaced or
updated program is verified before it runs. The same step forces
`DISABLE_AUTOUPDATER`, so the plugin never runs `claude update` whatever the
profile's `.env` says. Neither changes the profile. Under `plugins.isolation:
host` Hermes first imports a plugin in a throwaway interpreter whose environment
it builds from scratch, so both settings are added to every Python helper this
process starts; Hermes itself cannot run this provider in that mode, and the
refusal says so. Logins the user named in
Hermes's credential pool are kept (never one with a refresh grant). As in Hermes itself, the
plugin's loopback relay passes each request's `Authorization` header through the
Hermes process; the companion neither reads nor stores it. Hermes 0.23
builds move Copilot and similar logins into provider plugins. A plugin that
fills Hermes's credential or refresh hooks, or any other added plugin that isn't
API-key based, is registered as an inert entry without its callbacks; this also
covers plugins loaded or updated later. Other API-key plugins work as installed.
Plugin OAuth token requests and Nous guest logins are refused at their origin.
Auxiliary model paths
keep the same no-refresh boundary. Public-dashboard authentication is
unsupported; the companion never disables that gate or claims desktop service
ownership to bypass it. Incompatible auth interfaces fail with an authored
message.

**Protection.** macOS sandboxing denies writes to installed source, profile
configuration, `.env`, auth, SOUL, gateway identity, skills, profiles, Codex
state, managed interpreter/tool stores and dependency venvs (native generation
leases beside them stay writable). Lexical and canonical paths are both
protected, including symlink targets and missing directories. Named profiles
also protect root identity/auth/shared stores and sibling profiles. Native
session databases, logs and memory stay writable. The worker never sets
`HERMES_DESKTOP`, removes inherited Hermes/Codex frontend identity, and uses a
parent ownership pipe so a dead companion leaves no frontend; the same pipe
carries the delegation tools and per-session bindings. Only its own
process is terminated; the messaging gateway is never started, restarted or
stopped. Hermes 1.0 relays `serve` chats to that gateway by default (starting
one if none runs), which would leave the guards, delegation tools and sandbox
behind. The launcher keeps them in this frontend by switching only its own
process to Hermes's `legacy` sessions mode; the profile's `dashboard.sessions`
is untouched. Builds before 1.0 have no relay, and a build whose relay lacks the
known switch is refused with an authored message. The
launcher refuses to run with automatic session archiving, managed local-model
service ownership or dashboard turn isolation enabled, without changing those
preferences. Startup diagnostics are authored; backend logs, transport
credentials and raw stderr are never shown or saved.

Hermes creates records lazily on the first prompt. If an unused native ID
disappears after restart, a replacement is allowed **only** when persisted
metadata proves no send was attempted and no history exists. A missing submitted
history keeps its original ID and reports an error.

## Hermes computer-use launch compatibility

LaunchServices startup can fail inside the protected frontend, so the bundled
`hermes_computer_use.py` installs a process-local hook that relays only the
CuaDriver launch request to `ComputerUseLaunchRelay` in the companion. Hermes
still resolves the driver and chooses its permission mode, capability manifest,
overlay policy, readiness check, MCP client and session behavior; installed
files are not patched. Missing optional dependencies do not block chat. An
incompatible helper is blocked at tool invocation and never falls back to an
unreviewed relay; a changed upstream launch shape fails closed. Legacy Hermes
does not use this path.

The relay treats launch messages as untrusted. It accepts only the fixed
private-daemon command, a valid future deadline, matching permission-mode flags,
manifest acknowledgement and an unused socket inside its own 0700 lease; it
rechecks lease owner/device/inode and refuses symlinks. It verifies the app
signature and exact CuaDriver bundle/team identity before a fixed `/usr/bin/open`
argument vector. No generic launch facility is exposed, no credentials are
passed, and the user's approval mode is never switched.

Only private sockets issued by that frontend are stopped. Its parent-EOF watcher
cleans up CUA before SIGTERM (Hermes's SIGTERM skips `atexit`) and tracks
partially started backends and late launches through their deadline; Swift
tracks leases independently with awaited cleanup. Existing standard/gateway
CuaDriver processes are untouched. Reference: [Cua Driver daemon
CLI](https://cua.ai/docs/cua-driver/reference/cli/daemon). Fixture coverage is
not live acceptance.

## Claude computer use

Unavailable here. Claude Code adds its built-in `computer-use` server only to
interactive sessions and [documents it as unavailable with
`-p`](https://code.claude.com/docs/en/computer-use). It also reserves the name:
2.1.333 and 2.1.358 refuse a `--mcp-config` entry called `computer-use` and
report it in every turn's `init`. The companion therefore passes no such entry
and declares no dialog kind; a `request_user_dialog` stays unanswered, since the
CLI discards error replies and settles it itself. The runtime note says so.

## Codex

`CodexClient` runs `codex app-server --listen stdio://` with the existing home,
authentication, configuration and project, initializes as `notch_companion`,
and requests persistent threads. It inherits model, instructions, approvals and
sandbox except explicit model choices and [permission modes](#permission-modes),
sent on `turn/start`. It strips this host chat's origin override, thread/session
IDs and desktop-tools pipe. Thread names use native RPC; no files are copied or
edited.

`thread/start`, `thread/resume` and `turn/start` map to the shared contract.
Streaming agent-message items form one response; native turn completion gives
one receipt. Tool items use stable IDs. Delegated thread activity stays under
its companion parent. Resume checks active state; turn IDs guard against stale
notifications. Approvals and multi-question requests use the offered choices and
native wire request IDs; option descriptions and headers stay separate fields.

`request_user_input_async` questions arrive on an `agentMessage` item
(`questions: [{title, options}]`, `delivery: "async"`) whose text merely renders
them. The adapter emits `message.questions`, omits that text (and deltas) from
the answer and resume history, and the card replies with an ordinary send.
Completed `imageGeneration` items with an absolute `savedPath` add a Markdown
image to the answer, live and on resume.

Images use `localImage`; other attachments are local-path references read with
the agent's own tools and policy. Interrupts target only the parent and known
owned children. Shutdown closes only the owned app-server. Reference: [Codex App
Server](https://learn.chatgpt.com/docs/app-server). Native thread persistence
does not imply visibility in the Codex desktop sidebar.

## Change summaries

`CodexProtocolState` turns the owned, active parent's `turn/diff/updated`
aggregate into `turn.changes`. Each update replaces the turn's aggregate (never
summed). External, stale and completed turns are rejected, and child aggregates
are never added to a parent's (shared-file edits would double-count).

For every harness, including Legacy Hermes and Codex without a native aggregate,
the project's Git root and HEAD are recorded off the UI actor before a prompt.
At settled completion with no native aggregate, `WorkspaceChanges` diffs against
that commit plus untracked non-ignored regular files, so commits made during the
turn stay visible and pre-existing or simultaneous edits are labeled workspace
changes. An unborn repository uses an empty baseline. Nested folders resolve to
their Git root. Git runs with fixed arguments, `core.fsmonitor=false`,
`--no-ext-diff`, `--no-textconv`; untracked symlinks are not followed; no index,
refs, files, configuration, auth or history are changed. Capture needs settled
completion: Pi interim messages and OpenClaw queued runs do not trigger it, and
known children or unverified activity block it. Non-Git folders without a native
aggregate have no summary; edits outside the selected project are invisible
(app-owned children add their own groups, see [Delegation](#delegation)).

`TurnChanges` is optional presentation state with a local user-turn identity,
workspace, base revision, source and timestamp; old registries decode without
it, and resume never erases it. A following send waits for the session's pending
snapshot. Background results are scoped to their session/turn, cannot overwrite
a native aggregate and are cancelled on shutdown. Parent completion does not
snapshot while a delegated child is busy.

Limits (`UnifiedDiff`): 4 MiB of Git output or native diff, 200 files, 64 KiB
preview per file (counts cover the full diff). Git commands time out after 5
seconds; untracked scans have a 15-second overall deadline. Errors and limits
produce a visible notice and editor action, never fabricated counts.

**Git actions** (`GitActions.swift`) are the only writes. They run in the
session's folder's repository with argument arrays (no shell), the user's own
environment (so their identity, hooks, signing and credential helpers apply;
`GIT_TERMINAL_PROMPT=0`, `GH_PROMPT_DISABLED=1`) and Git's stderr as the error.
Status is `git status --porcelain=v1 -z --untracked-files=all`. Commit runs
`git --literal-pathspecs add -A -- <included files on disk>` then `git
--literal-pathspecs commit -m <message> -- <included and rename sources>`
(deletions, staged or not, are committed by pathspec alone), so only those paths are
committed and anything else already staged stays staged; no `--no-verify`,
author or config override. Push is `git push -u -- <remote> <branch>` (the
branch's upstream remote, else `origin`), never forced. A pull request needs a
github.com remote (HTTPS, SSH or scp form) and `<remote>/<branch>`: with `gh`
installed and `gh auth status --hostname github.com` passing, `gh pr create
--repo --base --head --title --body` uses the user's own login (no token is
stored; an already open pull request for the branch is adopted), else the
compare URL with `title` and `body` opens in the browser. The link is saved as
the session's optional `pullRequest`. Every action waits for the session tree,
and every session whose folder shares the checkout (one inside the other), to
be idle (as worktree cleanup does, plus an unconfirmed staged send, but not
for a queued message that is paused, failed or not due) and
first recreates a removed worktree through the send path's `recreateWorktree`;
a push re-checks idle after that wait. While a commit or push runs, a send to
any session in that checkout is refused (“Wait for the Git action to finish,
then send.”) and queued messages and wakes wait, so a new turn's edits cannot
join it, and cleanup keeps its worktree. Commit & push is one action:
nothing starts between the two, and a message that arrives meanwhile does not
cancel the push. A push confirmation covers only the branch and
remote it named; if the checkout changed meanwhile, it asks again.
Snapshots are unchanged: a commit never rewrites a saved summary.

Drafting a message never uses another API or SDK. Claude Code's
`session.draft_title` sends `generate_session_title` with `persist: false` to
the session's live process, a side request that adds no turn and keeps the
native name; its title is the subject. No other adapter offers a one-off
request outside the conversation, so they get a deterministic draft (subject
from the session title, body listing the files), as Claude does when the
request fails. Pull request bodies are drafted from `git log` since the base.

## Models and context usage

`notch.showModelPicker` and `notch.showContextUsage` default on and persist an
explicit off; `notch.showPermissionModes` defaults off. They reveal a compact
row below the prompt field. The model picker is a bounded overlay (search,
refresh, Close) that does not move the transcript. The choice is saved per
conversation and applies on explicit Send. Busy parents, delegated children and
unresolved sends block model changes. Changing a draft's runtime replaces its
model choice with that agent's starting one but keeps text/files. Choosing the default for an existing session
stages the concrete current default for the next send.

**Starting model.** `runtime.startingModels` (preferences, keyed by route) holds
the model and effort chosen on an [agent's page](interaction-design.md#an-agents-page).
Creating a session copies it into the session's own choice (`initialModel`), so it is
applied and verified on Send exactly like one picked in the conversation, and
the agent's configuration is never written. Drafts from the app, scheduled runs,
sessions an outside client creates and children delegated to another harness use
it; a child on its parent's harness follows the parent's choice instead.
`followsStartingModel`, saved with the session, says the choice is still
inherited; any pick in the session ends that. Only the catalog of the session's
own `ModelCatalogKey` (route and folder) decides whether the model or effort
exists, since projects can configure different providers. An untouched draft is
brought up to date when that catalog is read, and a first send reads it first if
nothing has.

**Reasoning effort** appears only when the catalog supplies efforts (Hermes,
Codex, Claude). `RuntimeModelChoice.reasoningEffort` persists and reaches the
next explicit send, including effort-only changes and after resume. A model
change keeps an effort only if the new catalog allows it. Other adapters keep
their native effort.

- **Codex:** paginated `model/list` plus `config/read` for the working folder;
  configured models beat catalog recommendations. Efforts come from
  `supportedReasoningEfforts`; returning to default uses the configured effort.
  Model and effort go on `turn/start`. A configured context limit shown in
  Settings is not a claim about the active window.
- **Hermes:** `model.options`, with the launcher adding the installed
  `VALID_REASONING_EFFORTS` and honoring per-model reasoning capabilities;
  `persistent` is offered only on a model flagged `persistent_reasoning`.
  It lists every provider the user set up in Hermes that the authentication guard
  can run, the configured one first; the launcher leaves the others out. The
  chosen provider is always pinned explicitly
  (bare names can auto-route to an unauthenticated aggregator). Hermes answers
  from saved lists and completes them behind, so opening the picker reads again;
  Refresh makes it ask each provider. Before
  switching, poll `session.activate` with `omit_messages` until `info` is not
  lazy (30-second bound) so the deferred default build cannot overwrite the
  choice. Apply with session-scoped `config.set` (`model`, then `reasoning`),
  then verify model and provider in a second snapshot before submitting.
  Busy/deferred switches do not submit; native expensive-model confirmations are
  kept; cancellation or rejection leaves the draft unsent. Never writes a global
  preference. Legacy Hermes has no model selection.
- **Claude:** dedupes resolved model IDs, prefers named labels, excludes
  disabled rows. Without a session, `runtime.models` runs a throwaway
  `--print` frontend with `--no-session-persistence`,
  `--settings {"disableAllHooks":true}`, `--strict-mcp-config` and
  `ENABLE_CLAUDEAI_MCP_SERVERS=false` that answers `initialize` and is stopped
  without a prompt; an untrusted project is probed from a neutral temporary
  folder. A running session's catalog is used instead. Efforts come only from
  `supportsEffort`/`supportedEffortLevels`. Each selection is applied before
  Send with `set_model` and session-only `apply_flag_settings.effortLevel`, and
  `get_settings.applied` must confirm both before the prompt; omitting effort
  clears a prior override. Never `update_settings` or user/project defaults. A
  CLI that cannot apply or verify effort leaves the message unsent.
  **Ultracode** (`RuntimeModelChoice.ultracode`) is offered on the models whose
  efforts include `xhigh`, the CLI's own test, and travels with any effort as
  `apply_flag_settings.ultracode`. Each process reads the profile's own state when
  it opens from `get_settings.applied.ultracodeRequested`, which holds whatever
  the opening model (`ultracode` is on only for a model that offers it), and
  reports it as `profile_ultracode` session info. A rejected read is tolerated; a
  process that stops during it fails the open. Claude drops Ultracode when effort
  changes, so every apply restates it: the conversation's choice, or else the
  profile's own (off on a model without it). The row and switch show that same
  pending state. `get_settings.applied.ultracode` must match; a CLI without the
  field counts as off. Turning it on is refused, leaving the message
  unsent, when `ultracodeAvailable` is false (dynamic workflows off) or missing
  (an older CLI). Delegated children keep their own profile's setting.

**Compact** (`RuntimeKind.compactsContext`) sends `session.compact
{session_id}` to an idle, resumed session, answered once the native compaction
finishes with an optional `summary`; the app then appends a `system` row of
kind `contextCompacted` (never sent, never native history). While it runs the
session counts as submitting, so sends wait and Quit asks first.

| Harness | Native compaction |
| --- | --- |
| Codex | `thread/compact/start {threadId}`. It runs as its own native turn: the adapter keeps the thread busy, suppresses that turn's items, deltas and errors, passes only its `thread/tokenUsage/updated` (no `turn_tokens`), and answers on its `turn/completed` (failed → error). No summary. |
| Claude Code | User input `"/compact"` in stream-json, the documented slash command. The turn's text, tools, titles and `turn_tokens` stay out of the transcript; success needs the native `system/compact_boundary`, else it fails. No summary. |
| Pi | RPC [`compact`](https://pi.dev/docs/latest/rpc-commands#compact) (10-minute deadline); its `summary` becomes the row's text. The app's own `compaction_start` neither marks a run nor posts a notice; `compaction_end` refreshes context as before. |
| Shared Hermes | Typed `session.compress {session_id}` (idle-gated; 660-second deadline, as Hermes's own desktop waits). Only `status: compressed` succeeds; `aborted` or `compressed: false` (another client's lock, with its `message`) fails. Compression rotates the stored key and `session.resume` follows it to the compressed tip, so `storedID` stays. Its `summary` is feedback (`headline`), not the kept context, so the row has none. |
| Others | Not offered. Legacy Hermes's private bridge is not extended; OpenCode's summarize runs a turn its SSE mapping would report as a conversation turn; ACP `/compact` would be an ordinary prompt turn; OpenClaw exposes none. |

**Start fresh** first reopens a conversation whose native session is not
attached in this run, so newer native history is restored above the divider and
running native work refuses the switch. It then clears `storedID` and `runtimeID` (appending the old ID to
`earlierStoredIDs`), resets `nativeSubmissionAttempted`, the context sample, the
in-process permission override and the delegation grant, and appends a `system`
row of kind `newSession`. The next send's ordinary `session.create` opens the
new native session with the same runtime, profile, folder, model and mode, and
always sends the conversation's title so a runtime does not rename it. Every
adapter creates sessions this way; Legacy Hermes cannot (no new private
sessions) and delegated children are not offered it. The previous native
session is not closed; its process stays until the adapter reconnects.

Context usage is the latest native occupancy/request snapshot (`context_used`
or `last.totalTokens`; Hermes `session.info`/`session.usage`/completion usage,
Codex `thread/tokenUsage/updated` and reroute events), never cumulative usage
and never guessed. The composer shows a monochrome gauge; hover and a click
overlay show percentage and abbreviated counts (`20k / 828k`; without a window
the overlay heads with `42k used` and draws no bar), with `≈` for estimates,
`—` and a dashed ring for unknown values.
The percentage is not clamped (`110%` over the window) while the gauge and bar
are; the overlay's bar takes the warning color from 90 %, and its caption names
an estimate, an unreported window or an over-limit report before the report
time ([wording](interaction-design.md#composer-model-controls)). Samples may drop
after compaction, survive restart as a last report, and clear when the reported
model changes. Children never overwrite their parent's context. A late Codex
final usage event counts for the latest turn; old-turn and unowned-thread events
do not. Model names and windows are never hard-coded.

## Permission modes

A session's optional `permissionMode` (`ask`, `autoEdit`, `auto`, `plan`,
`fullAccess`; none = Inherit) persists; an unknown saved value decodes as Inherit.
`RuntimeCapabilities.permissionModes` lists the modes a harness maps (empty
hides the control; capabilities saved without it get the static mapping).
Changes wait for parent, child and unresolved-send work. On explicit Send,
before the model is applied (Auto: after it), AppModel calls `session.permission.set` with the
mode, or without one to return to Inherit after an override was sent this run.
Nothing reaches the runtime on selection, and native configuration is never
written. A failed or unverified change leaves the message unsent with the draft
restored. Mode changes the agent makes itself are not tracked; the saved mode
is reapplied on the next send. A turn sent in Plan saves its ID as
`planTurnID`. Choosing Plan saves the mode it replaced as
`prePlanPermissionMode` (none = Inherit) and marks the latest turn as having
no plan unless it is the `planTurnID` turn; **Plan ready**'s Implement restores that mode, then sends “Implement
the plan.” through the ordinary `submit`. Keep planning saves
`planReadyDismissedTurnID`, and so does a successful `approval.respond` to a
native plan approval: the Claude (`ExitPlanMode`) and Cursor
(`cursor/create_plan`) adapters mark that `approval.request` with `plan: true`.
These fields are optional for older registries (without `planTurnID`, choosing
Plan again sets the latest turn aside as before); an unknown saved mode decodes as
none. The persistent `always` approval is never
exposed.

| Harness | Mapping |
| --- | --- |
| Codex | Sent on `turn/start` only. Ask: `on-request` + `readOnly`; Auto-edit: `on-request` + `workspaceWrite` (the thread's own policy when it has one); Full access: `never` + `dangerFullAccess`; Plan: experimental `collaborationMode` `plan` with the selected or thread model. Overrides persist natively, so Inherit sends the thread's own `approvalPolicy`/`sandbox` from `thread/start`/`thread/resume` (or `collaborationMode: default`) once. `thread/start` omits overrides. Resets stay pending until `turn/start` acknowledges them, and attempted overrides stay tracked if the reply is lost. |
| Claude Code | `set_permission_mode` (`default`, `acceptEdits`, `auto`, `plan`, `bypassPermissions`), verified against the echo (Auto needs one: a reply that names no mode, as older CLIs give, refuses it). Auto (Claude Code only) is listed when the catalog row of the session's model has `supportsAutoMode` and `get_settings` has no `disableAutoMode: "disable"` (under `permissions`, or its older top-level name); an unread catalog lists none. It is sent after `set_model`, because switching to a model without it silently returns the CLI to `default`. A refusal (`error_code` `auto_mode_*`: settings, plan, model, fast mode) shows the CLI's reason and leaves the message unsent. It never uses the bypass flag. Before the first override the profile mode is read from `get_settings` (`effective.permissions.defaultMode`, `manual` = `default`); Inherit restores it once. Each process reports the mode it opened in from `initialize.current_permission_mode` as `profile_permission_mode` session info (a `PermissionMode` raw value, else a title such as `Don't ask` for Claude's `dontAsk`; `manual` = `default`; null when the CLI reports none, clearing a saved one). Restoring Inherit reports the restored mode the same way, since a resumed process can open in another mode than the configured one. A settings `defaultMode` of `bypassPermissions` opens in it without the flag below. `--allow-dangerously-skip-permissions` is passed only to a session opened with Full access or an idle session switched to it, which reopens its process (resuming if history exists). The reopen rechecks ownership after the old process exits; a disconnect during it cancels the launch. |
| ACP (DeepSeek) | Advertised `modes.availableModes` matching a known name (`default`/`ask`, `acceptEdits`/`auto-edit`, `plan`, `bypassPermissions`/`full-access`/`yolo`) are offered via `session/set_mode`; Inherit restores the opening `currentModeId` once. |
| ACP (Cursor) | Only `plan` (Cursor's `ask` is read-only Q&A, not Ask); Inherit restores the opening mode. |
| ACP (Copilot) | Mode IDs are URLs (`https://agentclientprotocol.com/protocol/session-modes#plan`); only that URL prefix is stripped (other runtimes' IDs match exactly), and the full ID is sent. Only `plan`: `agent` follows Copilot's own permission settings (Inherit) and `autopilot` keeps asking, so it isn't Full access. Inherit restores the opening mode. |
| ACP (Antigravity) | Advertised `accept-edits` → Auto-edit and `plan` → Plan (agy 1.5). Its `default` mode follows the native permission rules, which may never ask, so it is Inherit, not Ask; Inherit restores it once. 1.4 advertises no modes. |
| Others | Hermes, Pi, OpenClaw and OpenCode map none. OpenCode V2 prompts have no agent/permission field. |

## Usage

`RuntimeCapabilities.rateLimits` marks harnesses reporting account limits
(Codex, Claude). `RuntimeRateLimit` keeps window name, used percentage, reset
time, reached flag and report time; missing values stay nil. AppModel keeps the
latest per runtime in preferences, merged by window name, cleared when the
profile location changes. The router forwards `runtime.rateLimits` by route.
Views order windows by the duration in their names (`RuntimeRateLimit.sorted`,
the inverse of `label(minutes:)`), extra usage last; a bar's fraction is 1 when
reached, nil when unknown; a reset time already past makes the window unknown
until the next report.
Snooze's **Until limit resets** reads the same stored limits for the session's
runtime: the latest `resetsAt` among reached, not yet reset windows, offered only
when every such window has one.

- **Codex:** `account/rateLimits/read` (`rateLimitsByLimitId` or single
  `rateLimits`; `primary`/`secondary` with `usedPercent`, `windowDurationMins`,
  `resetsAt`) and `account/rateLimits/updated`. A read from the Usage page
  connects the route but creates no thread or prompt.
- **Claude:** `rate_limit_event.rate_limit_info` during turns only
  (`unifiedWindows` when present, else the top-level window; `status: rejected`
  marks it reached).

**Limit stops.** A failed `message.complete` carries `limit_reached: true` when
the harness says the account's usage limit ended it: Codex's
`turn.error.codexErrorInfo` `usageLimitExceeded` (not `rateLimitExceeded`, a
provider rate limit), Claude's assistant `error: "rate_limit"` on a failed
result. The app takes the reset from the stored limits for that harness (the
latest future `resetsAt` of a window reached or at 100 %), reading them once
more when none is known yet, and saves it in `limitResets`. Without a known
reset the turn keeps its ordinary failure line and offers no resume.

**Companion totals** count only companion turns. Adapters report
`session.info.turn_tokens` (the current turn's running total), stored as the
latest user turn's persisted `turnTokens`. Codex: parent-thread
`total.totalTokens` minus the turn-start total, known only for threads started
or first observed in this process; children are not added. Claude: the change in
summed `modelUsage` (input, output, cache read/creation, including subagents)
since the companion turn began, so a steered turn's later result covers its
earlier ones. A steer shares its turn's report and is counted once, on the
turn's first day. Other harnesses report none: unreported, not zero.

**Estimated cost** prices `session.info.turn_usage`, stored per turn as
`turnUsage` (optional; turns recorded before it, and turns without a usable
split, have none): per model, `input` (excluding cache), `output`, `cache_read`,
`cache_write` and `cache_write_1h` (the cache writes kept for an hour; absent
when unknown). `ModelPrice.table` holds USD per million tokens for models whose
standard list price was confirmed on the providers' pages (source and date in
the code); IDs match exactly after dropping a dated suffix or `[1m]`. A model
missing from the table, or cache writes of unknown retention, count as
unpriced tokens, never as a guess. Left out: tiers the recorded usage cannot
tell apart (Claude Haiku 5.5's prompt-length prices, Sonnet 4.5's long context)
and OpenAI GPT-6 and GPT-5.6, which bill cache writes Codex does not report.
Batch, priority/fast and data-residency prices are not applied.

- **Codex:** the parent thread's `total` split (`inputTokens` includes
  `cachedInputTokens`; input plus output must equal `totalTokens`) minus the
  turn-start split, under the model the client sent on `turn/start` (selected,
  else the thread's). A missing `cachedInputTokens` makes the report unusable,
  never all-uncached. A turn that reroutes (at once), has a request whose `last`
  input exceeds 272K tokens (a higher price tier) or is missing, or gets an
  unusable report, reports an empty split, which removes one saved earlier in
  the turn.
- **Claude:** each model's change in `modelUsage` since the turn began; a model
  whose row has ever lacked one of the four counts in this process stays
  unpriced (an empty split when no model is left). Its cache
  writes split by retention only when the turn's assistant messages for that
  model (deduplicated by message ID) carry `cache_creation`
  `ephemeral_5m`/`ephemeral_1h` counts that add up to the change; a model with
  a fast-mode message (`usage.speed` other than `standard`) is left out.

## Delegation

An agent in the notch can hand a task to another configured harness. Tool names,
shapes, error codes and limits follow T3 Code's `orchestratorMcp.ts`. Native
subagents (`subagent.*` events, `ChildAgent` without a session) are separate;
this adds app-owned children.

**Server.** `DelegationServer` listens on `127.0.0.1` only, OS-chosen port
(the saved one while [outside clients](#outside-mcp-clients) are on),
`/mcp`, server name `notch`: minimal MCP Streamable HTTP (`initialize`, `ping`,
`tools/list`, `tools/call` as JSON-RPC `POST`, single or batch; notifications
get 202; `GET`/`DELETE` get 405). Every request needs exactly one `Host` of
`127.0.0.1:<port>` or `localhost:<port>` and no `Origin` but `null`, else 403,
so browser pages and DNS-rebound names never reach it. `initialize` returns the delegation
instructions (empty for OpenCode, whose session instruction entry carries them).
Each native session gets one token (32 random bytes, base64url);
only its SHA-256 is kept, in memory, scoped to the companion session, harness
and a `subagent` flag. Missing/unknown bearer: 401. A `tools/call` whose
`_meta["ai.opencode/sessionID"]` is neither the caller's native session nor one
of its native subagents is `capability_denied`. Tokens expire after 24 hours
unused unless the session is busy, and are revoked when the session's process is
released (`session.disconnected`, route/app disconnect, deletion), its launch
fails, or its installation reports it cannot host (`hosts_delegation: false`,
OpenCode 1.x). Reopening reuses a live token. **Let agents work together** in Settings
(default on) controls injection for new launches; while off, calls fail with
`capability_denied`.

**Tools.**

| Tool | Behavior |
| --- | --- |
| `orchestrator_capabilities {search?}` | Caller's runtime, model and mode (`runtimeMode`/`interactionMode`); every ready harness plus the caller's, with up to 12 models (50 with `search`; where a harness lists several providers each ID is `provider:model`, since they can share names, and `delegate_task` refuses a bare name that several offer), efforts, `runtimeModes`, `canRunChildTask` and constraints; `maxBatchThreads: 20`. Catalogs load as explicit model requests. |
| `delegate_task` | `{task ≤120,000, target{runtime, model?, options{effort}?}, title?, role?, isolation: shared\|worktree, mode: async\|wait, timeoutMs?, clientRequestId? ≤256, runtimeMode?, interactionMode?}` → `{taskId, childSessionId, runtime, model, title, status, workState, summary, hasPendingQuestion, pendingApproval, waitTimedOut, next?}`. `parent_not_active` unless the caller's turn is live. |
| `task_status {taskId}` | Same shape, caller's tasks only (`task_not_found`). A settled result read here is acknowledged and will not wake. |
| `task_cancel {taskId}` | Stops the child's subtree depth-first, drops its wake and agents' queued messages, and pauses the user's own. |
| `create_sessions {sessions[1…20]{prompt?, title?, target?, runtimeMode?, interactionMode?}, clientRequestId?}` | Ordinary top-level sessions in the caller's folder; a prompt is sent first. Same target, mode and trust rules; needs an active turn. |
| `notch_session_list {projectPath?, statuses?, titleContains?, includeSubagents?, cursor?, limit? ≤100}` | Companion sessions of a folder (default: caller's), newest first. |
| `notch_session_read {sessionId?, view? messages\|activity, afterPosition?, limit? ≤100, maxCharsPerItem? ≤50,000}` | Positioned items, paged by `nextPosition`. Reading a child's final answer acknowledges it. |
| `notch_session_send {sessionId, message, mode? auto\|queue\|steer\|restart, clientRequestId?}` | `auto` starts an idle session, steers a running Codex turn, or queues; `steer` fails without one; `restart` interrupts (not children) and sends. A send to a settled child starts a fresh task (new `taskId`, waking its parent). Shown as “From another session”. |
| `notch_session_wait {sessionId, timeoutMs?}` | Until the session's work ends (a caller's child: until its result, `next` on timeout). |
| `notch_session_interrupt {sessionId}` | Plain interrupt of a top-level turn; children keep running. Delegates get `thread_not_interruptible`. |
| `notch_session_update {sessionId?, action: rename, title}` | Renames the session. |
| `pending_request_list` / `pending_request_read` / `pending_request_respond {sessionId?, requestId, answers{questionId: answer}}` | Pending questions only, answered through the card's path. Approval IDs get `capability_denied`: no approval rights. |

`status` is `queued`, `running`, `waiting`, `completed`, `failed`, `cancelled` or
`interrupted`; `workState` is `working`, `waiting_for_children` or
`result_available`. `summary` is the latest answer once settled. Errors are T3
codes in an `isError` result. `wait` defaults to 10 minutes, max 60 (OpenClaw
callers: at most 110 seconds, inside the Gateway's 120-second node call),
counted from the call so creating the child is included, and a timeout never
cancels the child; there is no depth, count or concurrency limit.
Task, send and creation IDs derive from caller + operation + `clientRequestId`
(SHA-256, UUID-formatted), so retries (even concurrent) reach the same work and
are checked against the target's messages, saved intent and queue; without a
key each call is new.

`notch_session_send` and `notch_session_interrupt` refuse a target with a
broader mode than the caller (Inherit target needs a Full access or Inherit
caller; an Inherit caller reaches only Ask and Plan targets). Waiting messages
go to the target's `queuedSends` and the background send path once its turn
ends; one already in history after restart is dropped, and one the harness
refuses stays queued until the session's next accepted send or the next launch
rather than retrying on every event.

**Children.** A child is an ordinary session of its target harness and default
profile in the parent's folder (OpenClaw keeps its agent workspace), with
`parentSessionID` and optional `delegation {taskID, clientRequestID, role,
completionWake, readCompletionID, wokenCompletionID, wakeMessageID, cancelled}`.
Its first message is the task, prefixed `Act as the <role> sub-agent for this
task.` when a role is given, sent as a background send through the normal
staging, intent, duplicate and delivery protections without touching the
composer or banner. A child inherits the parent's model only on the same
harness. Any ready harness can be a child; only hosting harnesses give it tools.
Claude, Antigravity, Cursor and Copilot children need the user's existing trust for that
harness and folder (`capability_denied` otherwise).

**Worktrees.** `isolation: worktree` runs `git worktree add --no-track -b
notch/<name>` from HEAD of the parent folder's repository into
`Worktrees/<repository>-<hash>/` beside the registry and starts the child in the
matching subfolder. A name already taken by a folder or branch gets the next
`-2`, `-3` suffix. Uncommitted edits stay out; outside Git is
`invalid_request`; Git's own error is reported. The worktree inherits the
folder's trust. A draft that chose **New worktree** uses the same code on its
first send, before the native session opens, from its chosen base branch
(`worktreeBase`; local or remote-tracking, never set as upstream), named from
its title and the first 8 characters of its ID; a refusal restores the draft
and sends nothing. Both save a `worktree` record (main checkout, project
folder, branch, path, and the optional `base` a pull request targets: HEAD's
branch, the local base, or a remote-tracking base without its remote).

The app removes only worktrees it recorded, and only under its own Worktrees
folder, never the user's. Settings → **Remove worktrees** (`archived` default,
`inactive` after 7 days, `never`) is checked 30 seconds after launch and every
ten minutes against each top-level session, whose children follow it; it
needs the whole tree idle (not busy, submitting, unconfirmed, queued, waiting
on children or creating a child). A worktree another session works in (such as
one `create_sessions` started in the caller's folder) is kept. Removal first
checks that Git still lists the path as a worktree on its recorded branch, so a
detached HEAD (whose commits would lose their reference) or someone else's
checkout at that path is kept. It is `git worktree remove <path>`
without `--force`, so a worktree with uncommitted or untracked files is kept
(`kept`, retried after an hour), then `git branch -d <branch>`, which keeps an
unmerged branch. A removed worktree (`removed`) or one deleted by hand comes
back before the next send or on Restore with `git worktree add <path>
<branch>` (a shared child's send recreates the ancestor's worktree it works in;
paths are compared with symlinks resolved); if that fails (the branch was merged and deleted, for example) the
error shows, the draft stays and nothing is sent. A restore and a send share
one attempt, and both wait for a cleanup pass in progress. Git's stderr is
read alongside its output, so a noisy hook cannot stall a command. Continuing in the
original folder instead is not offered.

**Questions.** A child's question (not an approval) queues a “Delegated
question” notice to its parent pointing at `pending_request_read`/`respond` or
the user, unless a blocking `wait` returns it instead; the notice is dropped if
answered or expired first. The user can always answer in the child.

**Permission modes.** Plan < Ask < Auto-edit < Auto < Full access. A child
inherits the parent's mode stepped down to the broadest the target maps: under
Auto, Auto only on a Claude Code model that has it, else Auto-edit where mapped.
Auto's `runtimeMode` name is `auto`, beside T3 Code's three. A target mapping
none runs only under a Full access or Inherit parent (else refused, reported as
`canRunChildTask: false`). An explicit mode above the parent's is
`runtime_mode_escalation_denied` (or `interaction_mode_escalation_denied` from
Plan); one the target lacks is `invalid_request`. Under Inherit only Plan and
Ask are allowed. Inherited Full access counts as confirmed.

**Results and wakes.** A settled child result (with completion receipt) wakes
its parent for async tasks or a `wait` that returned early. `wait` polls every
250 ms and returns early on a question or approval. A due wake is saved in the
child's record before sending. If the parent's turn has ended, it is a
background `delegationResult` message (the “Delegation result” row) naming
`taskId` and `sessionId` and inlining the answer up to 16,000 bytes, else
pointing at `task_status`. While a Codex parent runs, the wake steers that turn
(`turn/steer`) so its changes, tokens and failures stay together; a refused
steer waits for the turn end and that parent is not steered again until then. A
wake that lost the parent to another send waits for that turn. After a crash, an
undelivered wake is sent; one received or held as an unconfirmed send is not. A
failed wake send is kept for the parent's next accepted send or the next
launch, not retried in a loop.

**Change summaries.** Each child's settled snapshots fold into the parent
`TurnChanges` of the delegating turn (`ChildAgent.turnID`) as `delegated`, one
group per child labeled “Title · Harness” (“· worktree”), latest per path across
its settled turns. A child's baseline records `preexisting` fingerprints
(SHA-256 of counts and preview patch) of files dirty at its start; a workspace
capture drops files whose fingerprint is unchanged, so earlier user/parent edits
are not credited to it (agent-reported aggregates stay whole). Shared children's
paths are excluded from the parent's own list when workspaces match
(`ownFiles`); worktree paths stay separate. Limits: one level (grandchildren stay
with the child); parent edits in a shared folder during a child run are credited
to the child; a rename shows on the next settled turn.

**Busy and stop.** App-owned children are mirrored into the parent's `agents` as
`ChildAgent` rows with `sessionID`, `runtime` and `role`, so busy, attention,
team counts and Quit/Reconnect waiting treat them like native children. A parent
whose turn ended stays Working while a child works or a wake is due. **Stop**
interrupts the parent then its children depth-first, drops their wakes and
agents' queued messages and pauses the user's own there; the user's next message
to such a child continues it. `interrupt(cascade: false)` leaves them running.
Pending child creation is
tracked under its parent before catalog or worktree preparation; cascading Stop,
Reconnect and shutdown cancel it, and a cancelled preparation never registers or
sends a child (created worktrees remain). A client closing its connection
cancels its tool call; an abandoned `wait` never acknowledges a result. An ACP
session reloaded while live keeps the bridge it was opened with.

**Injection** (`hostsDelegation`: Claude, Codex, OpenCode 2, DeepSeek, Pi,
Cursor, Copilot, Antigravity, Hermes, OpenClaw; version-specific, rerun native acceptance before release). An adapter
may report `hosts_delegation` with a session or model catalog; `false` drops
that route from hosting until it reports otherwise, and `orchestrator_capabilities`
then says its children cannot delegate:

| Harness | Mechanism |
| --- | --- |
| Claude Code 2.1.287 | `--allowedTools mcp__notch__*` (Plan: only `orchestrator_capabilities`, `notch_session_list`, `notch_session_wait`, `pending_request_list`, `pending_request_read`); instructions as `appendSystemPrompt` in `initialize`; then the server, bearer header and 65-minute `timeout` via `mcp_set_servers`, so the token never enters argv. No `--mcp-config` or `--strict-mcp-config`: user servers stay. A failed registration leaves the session usable with a notice. |
| Codex 0.162.1 | Per-thread `config` on `thread/start`/`thread/resume` with only `mcp_servers.notch` (`url`, `http_headers.Authorization`, `tool_timeout_sec: 3900`), keeping user servers. Instructions as `additionalContext` `notch_delegation` (`kind: application`) on the thread's first turn in this process; `developerInstructions` untouched. |
| ACP (DeepSeek, Cursor, Copilot) | A stdio MCP server in `session/new`/`session/load` `mcpServers`: the companion executable with `--notch-delegation-bridge`, endpoint and token in its `env`. It relays JSON-RPC lines concurrently (65-minute timeout) and answers a revoked token with an error. Instructions come from the server's `initialize`. Without delegation `mcpServers` is `[]`. |
| Antigravity CLI 1.5.2 | The same stdio bridge in `session/new`/`session/resume` `mcpServers`; agy starts it when the session opens and caches the tool descriptors and server instructions (never the endpoint or token) under its app data `mcp/notch/`. Instructions also go in `_meta.antigravity.systemPrompt.append` on every open when `initialize` advertises it, since agy keeps them only for its process. Nothing is written to its configuration (`agy mcp add` would). |
| Pi 1.3.0 | Bundled `pi_delegation.mjs` via `--extension`, endpoint and token in the process environment (deleted before the agent runs commands). Registers tools as `mcp__notch__<tool>`; `before_agent_start` appends instructions. Uses `node:http`, not `fetch`, so hour-long waits are not cut. Nothing written to the Pi home. |
| OpenCode 2.0.30 | One runtime server per session, `notch-<first 16 hex of SHA-256(native ID)>`, added with `PUT /api/experimental/mcp/{server}?location[directory]=<session folder>` (`type: remote`, bearer header, `oauth: false`); runtime-only, so it ends with the owned server and nothing is written to configuration. Added when the session opens and again before each prompt, because an idle folder drops runtime servers. Every server at a folder is visible there, so each session's rules (`PATCH /api/session/{id}` `permissions`, its other rules kept) end with deny `notch-????????????????_*` (one `?` per hex digit, so a user's own `notch-…` server stays usable), then allow its own `<server>_*`; earlier companion rules, the old `notch-*` deny included, are replaced. A session opened without delegation gets the deny alone and loses a stale `notch` instruction entry. Instructions as session instruction entry `notch`. A failure leaves the session usable with a notice. OpenCode 1.x reports `hosts_delegation: false`. |
| Hermes 0.22.3 | No per-session MCP option on `hermes serve`, so the companion's `hermes_frontend.py` registers native tools `mcp__notch__<tool>` in a `notch` toolset (`execution_timeout` 3900). Before a frontend's first delegating `session.create`/`session.resume`, the client writes the tools and instructions as a JSON line on the ownership pipe and waits for `NOTCH_DELEGATION {"ready": true}`; after each reply it writes `{"bind": <live session id>, url, token}`. Tokens stay in the frontend's memory, out of argv, environment, disk and `session.*` params. A call finds its live session by the agent's stored key (also after a compression rotation) and posts `tools/call` with that session's bearer; unbound callers, Hermes subagents and revoked tokens (401 forgets the binding) get `capability_denied`; Stop closes the request. `notch` joins an explicit toolset list (`tui_gateway.server._load_enabled_toolsets`); `None` already means all, `[]` stays empty. Instructions extend the `notch_companion` platform hint; tool search may defer the tools as it does MCP tools. Changed internals or a name clash (a user MCP server called `notch`) fail closed with a notice; the session stays usable. Nothing is written to the profile. Legacy Hermes does not host. |
| OpenClaw (Gateway protocol 4) | A second Gateway connection with role and client mode `node`, the same Keychain device, no operator scopes and its own per-role device token in Keychain. Every agent profile of one Gateway shares that device, so their connections share one node link: it opens with the first session launched with delegation, serves the delegating sessions of every profile, and closes when the last operator connection that launched a delegating session disconnects, so the Gateway withdraws the tools. It declares only `mcp.tools.call.v1` and publishes every tool with `node.pluginTools.update` as `notch_<tool>` (`pluginId: node-mcp`, `mcp {server: notch, tool}`). A `node.invoke.request` runs only for a companion-owned session key that was launched with delegation, as that session through the loopback server with its own token; any other caller gets `capability_denied`. The Gateway's invoke deadline bounds the call, and a cancelled invoke cancels it. Instructions come in the `orchestrator_capabilities` result. Node pairing and command approval stay with OpenClaw (silent for a local Gateway by default). A required pairing, filtered tools (unapproved commands or `gateway.nodes.pluginTools.enabled: false`) or a dropped link become notices; chat keeps working and the next session launch retries. The Gateway lists the tools for every agent while the node is connected. Nothing in the OpenClaw configuration is written. |

### Outside MCP clients

Settings → **Let other apps use your sessions** (default off) lets MCP clients outside the
app use the same server with a token the user creates in Settings. While off,
no outside token is accepted and the port is OS-chosen as before; turning it
off closes their open requests. While on, the server starts at launch on the
last saved port (`outside.port`), or a new OS-chosen one that is then saved;
Settings flags a port that differs from the one the user last saw.

Each token (32 random bytes, base64url) is shown once. Only its SHA-256 is
kept, with its name, creation and last use (saved at most once a minute), in
preferences; every saved hash is compared in constant time. Tokens survive
restart, are independent of session tokens, and the Let agents work together
switch does not affect them. Revoking one deletes it and closes that client's
open requests.

An outside caller owns no session (`outside:<token ID>`). `initialize` returns
instructions for this narrower set and `tools/list` lists only:

| Tool | Outside behavior |
| --- | --- |
| `notch_session_list` | Top-level sessions of every project, or one `projectPath`; children only with `includeSubagents`. |
| `notch_session_read` / `notch_session_wait` | Any session by `sessionId` (required). A read never acknowledges a child's result. |
| `notch_session_send` | `auto`, `queue` or `steer` to a top-level session, with the same staging, intent, duplicate and receipt protections; in its own mode, never widened. Shown as “From <client name>”. |
| `create_sessions {sessions[]{prompt?, title?}, projectPath?, clientRequestId?}` | In the default folder or a project with sessions, with the default harness, its profile and default permission settings, and the user's project trust; the prompt is shown as from the client. |
| `pending_request_list` / `pending_request_read` | Questions only, by `sessionId`. |

Anything else is `capability_denied`: `orchestrator_capabilities`,
`delegate_task`, `task_*`, `notch_session_interrupt`, `notch_session_update`,
`pending_request_respond`, `restart`, a send to a child, any `runtimeMode`,
`interactionMode` or `target`, and another folder for `create_sessions`. No
OpenCode `_meta` session check applies to them.

## Forks and side chats

A fork is a new companion session (`forkedFrom`, optional: source session,
title and native ID, the answer's user-row IDs and native message ID, and
whether it was the latest answer) whose first `session.create` carries a
`fork` parameter, so the adapter opens a native fork instead of a new session.
It happens when the user asks, after the whole source tree is idle with no
unconfirmed send; while it opens, the source and the fork count as submitting,
so sends, archive, delete, worktree cleanup and Quit/Reconnect wait for it. A
failure removes the new entry and shows the harness's error. Until a send to
the fork is attempted (`nativeSubmissionAttempted`), every reopen forks the
source again from the same point, since an unprompted fork may not be saved
natively; the earlier unused fork may remain in the harness's own store. A
whole-session fork (Claude Code without the answer's ID) is made again only
while that answer (`answerID`) still ends the idle source; otherwise the send
fails with an explanation rather than forking a longer history; for the same
reason Claude refuses to reopen such an unsent fork for Full access. Codex forks
keep their recorded turn and are always made again. The fork's transcript is the source's saved messages,
tools and turn ends up to the answer; native history becomes authoritative on
later resumes. A side chat adds `parentSessionID` and a `ChildAgent` row (role
`side chat`, its own turn ID) with no `delegation`, so busy, attention,
Quit/Reconnect and team counts include it, while it never wakes the parent,
relays its questions, answers `task_status` or folds into the parent's
changes; its unread result gives the parent a new completion receipt. Bring back queues a
`QueuedSend` of kind `sideChat` with an ID derived from the side chat and its
answer, delivered by the queued-send path with its duplicate protections.

| Harness | Native fork | Offered |
| --- | --- | --- |
| Codex | `thread/read` (`includeTurns`) finds the turn holding the answer's user message (`clientId`, item ID or turn ID), then [`thread/fork`](https://learn.chatgpt.com/docs/app-server) with `lastTurnId` (inclusive; refused for a running turn), `cwd` and the delegation `config`. No rollback is needed. An answer a later steer continued in the same turn cannot be a boundary and is refused. | Every finished answer that ends its turn |
| Claude Code | A new process `--session-id <new> --resume <source> --fork-session`, plus `--resume-session-at <assistant uuid>` (print mode) to stop after that answer. The adapter records the turn's last top-level `assistant` frame `uuid` as the answer's `native_message_id`. `--fork-session` writes a new transcript and leaves the source's alone. | Answers with a recorded ID; else the latest answer only (whole-session fork) |
| OpenCode 2.0 | `POST /api/session/{id}/fork {before?}` copies history before a message, but records the source as the fork's `parentID`, so the companion's owned child tracking would count the fork as the source's subagent. | Not offered yet |
| OpenCode 1.x | `POST /session/{id}/fork {messageID?}`, same parent caveat. | Not offered yet |
| Pi | RPC [`fork {entryId}`](https://pi.dev/docs/latest/rpc-commands#fork) (before a user message) and `clone` (whole branch) switch the RPC process to the new session, so a fork needs a second process on the source file. | Not offered yet |
| Hermes (shared) | `session.branch {count?}` / `branch_whole` on a live session create a new stored session and a live one inside the frontend; `count` counts native rows (tools included), not answers. | Not offered yet |
| ACP (DeepSeek, Cursor, Copilot, Antigravity) | ACP v1 has no fork; `session/fork` is an unstable proposal. Antigravity CLI advertises it since 1.5.23 (`sessionCapabilities.fork`); the companion does not use it yet. | No |
| OpenClaw, Legacy Hermes | None through the Gateway or the protected bridge. | No |

## Edit from here

A rewind removes one of your messages and everything after it from the
current native session, using the harness's own rewind, then returns the
message's text and files to the composer (ahead of any newer draft, as a failed
send does); nothing is sent. It runs after confirmation, with the session tree
idle: no turn, child, staged or unconfirmed send, open question or approval,
queued message (the user's, a goal's or an automation's, unless its delivery
failed) or Git action in that checkout. Restoring files also waits for
every other session working in the same folder, and while it runs no session in
that checkout may start a turn. While it runs the session counts as submitting.
A steer is never a rewind point: it continues an earlier row's turn, whose
tools, changes and outcome cannot be split. The registry must save before the harness is asked. A failure changes
nothing locally but the live alias (the next use resumes and restores native
history, so a rewind whose outcome is unknown reconciles) and shows the
harness's error. Success removes those rows, their tools, change summaries,
turn ends, outcomes, token reports and limit resets, and native agents of the
removed turns; app-owned children those turns started are archived, not
deleted, and no result whose wake left the conversation (nor any result of
those children) wakes the parent again: their `completionWake` is cleared, and
a Resume at reset waiting in those children is dropped.
Removed goal turns leave the goal's `turns` count, its `turnID` clears when
that turn was removed, and the goal pauses until Resume; no queued entry keeps
a `resumesTurnID` of a removed turn. Where the adapter returns native history it replaces the current
segment, as on resume. Forks of a removed answer stay valid (separate native
sessions; a whole-session fork refuses to refork once its answer no longer ends
the source). A message you send now records its `attachments` (optional on
`ChatMessage`), so older messages return their text only.

| Harness | Conversation | Files | Offered |
| --- | --- | --- | --- |
| Claude Code | The idle process is reopened with `--resume <id> --resume-session-at <uuid>` (print mode's truncating resume), keeping the chain through the answer before your message (its recorded `native_message_id`). The point is saved as the session's optional `resumeAt` and every reopen resumes at it until the next send is attempted (a definitive send failure keeps it); Start fresh clears it. | File checkpoints (`rewind_files`, `--rewind-files`) are off in print mode unless `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` was set when the edits were made, so not offered. | Your messages after an answer with a recorded ID, never the first, one following a fork's copied history, or one whose kept answer predates the last compaction: the CLI refuses an ID it compacted away (“No message found”), and the few recent answers it keeps are not told apart. A Compact row marks the app's own compaction; `compact_boundary` inside a turn is saved as `compactedTurnID` |
| OpenCode 2 | `POST /api/session/{id}/revert/stage {messageID, files}` then `POST …/revert/commit`, which deletes the message and every later one; a failed commit clears the staged revert (`DELETE …/revert`), and a failed history read after a commit still reports success, so the app cuts locally. A failed commit request re-reads history first: the boundary gone means it committed; unreadable, the error says the outcome is unknown. The adapter first refreshes and refuses unless the native message exists and the native user turns from it match the conversation's. Offered only when the server's schema lists all three endpoints (reported as the `rewind` capability). | The same revert with `files: true` restores OpenCode's file snapshots. | Any of your messages |
| Hermes (shared) | `session.undo` drops the latest user turn and everything after it, durably in its session database. | None. | Your latest message only |
| Codex | `thread/rollback` is gone from 0.162.1; its `thread/revert {threadId, beforeTurnId}` refuses `legacy` history-mode threads, which this app opens. | None (`thread/revert` leaves files). | No |
| OpenCode 1.x, Pi, ACP, OpenClaw, Legacy Hermes | 1.x's `revert` stays pending until the next prompt; Pi's `fork` opens a new session and its tree navigation is interactive only; ACP v1 has no rewind; OpenClaw and the private bridge expose none. | — | No |

## Capability boundaries

UI approval buttons honor offered scopes; `always` approval is never exposed.
A deny reason goes only where the native reply has a message for the agent:
Claude Code's `can_use_tool` deny `message` (“The user denied this action:
<reason>”; without one, the plain “The user denied this action.”) and
OpenCode's permission reply `message` (1.x `reply: reject`, 2.x `decision:
reject`), which OpenCode hands the agent as the user's feedback. Codex
app-server decisions, ACP `request_permission` outcomes, Hermes and OpenClaw
approval decisions and Pi (no approvals) have no
message field, so their requests carry no `deny_reason`.
Codex question options honor native free-text availability. The companion is not
a secret-entry or native-dashboard surface: Hermes secure input,
terminal/preview/window actions, tours and MCP setup callbacks, and Codex secret
questions, MCP elicitation, device-auth and unknown server requests are declined
explicitly with a visible notice, never left waiting. The user authenticates in
the runtime's own interface.

## Preservation, transition, and duplicate-send protection

Registry entries decoded with native IDs or history but no runtime become
`Legacy Hermes`, pinned to the original private profile; old empty drafts become
shared Hermes drafts. The registry is backed up to
`sessions.json.before-runtimes` first; an unreadable registry or failed backup
is never overwritten. **Continue in Hermes…** creates a separate shared Hermes
draft with a private transcript export (visible messages, tools, child
summaries) attached, plus the old draft and attachments. The original stays
unchanged and resumable; nothing native happens until Send, and no history is
rewritten or merged. Exports are mode 0600 in the private `Migration Context`
directory.

The registry is `sessions.json`, which lists one file per session, in order, in
the `Sessions` folder beside it (folder 0700, files 0600). A save writes a new
file for each session that changed since the one before, publishes the new list
with one rename, then removes the files it no longer lists, so what is on disk
is always one whole save. Each file and folder is synced before what depends on
it; a failure after the rename is reported, keeps both saves' files and is tried
again by the next save. One serial writer keeps saves in the order they were
asked for, and `sessions.json.lock` (`flock`) makes running copies of the app
take turns: the last save wins, whole. A copy that cannot get the lock at launch
(it waits 5 s) shows what it read but saves nothing until it is reopened, since
that may mix two saves. At launch a session file that cannot be
read stays listed and untouched, and a message names the folder; if none can be
read, or the list has another version or file names, nothing is read, saved over
or removed. Unlisted files with this writer's names are removed once a day old. The single
file earlier builds wrote is read, split at the first save and kept as
`sessions.json.before-split` (one an earlier build writes after that is kept as
`sessions.json.before-split-latest`); an earlier build refuses the new list as
unreadable and leaves it alone, so going back means renaming that copy to
`sessions.json`, without what happened since. The save that follows
activity (800 ms after the last event, keystroke or selection, and at most 5 s
after the first) is written off the main thread; a save that gates a send or a native call is on disk, after
any earlier one, before its caller continues. Quitting waits for the last one.

A saved staging record keeps submitted text/files as the composer clears, before
any asynchronous setup, and is projected into the transcript without touching
native history. Setup failure or restart before the send intent restores it
beside any newer draft. A durable send intent is written immediately before
native submission. Acknowledgement or observed turn events discard the staging
record without consuming newer input, even identical text. A lost
acknowledgement keeps a recoverable intent, blocks automatic retry and silent
reload of an attached session, and offers **Check last send**. After disconnect
or restart that input alone does not block Quit/Reconnect, but its receipt
protection persists. Resume reconciles the intent against recorded user turns
before another send; a missing submitted record is never guessed away. A worktree session's
worktree is created or recreated after the staging record and before the send
intent, so a Git failure restores the draft like any setup failure. Git
actions on a change card wait for an idle session tree and never run while a
send is staged or unconfirmed. Start fresh is refused while any of
this is pending, and the turns, receipts and change summaries of earlier native
sessions stay with their rows. Busy
native conversations are observed without appending competing turns.
Quit/Reconnect offer wait, explicit stop or cancel, and wait for tracked
parent/child terminal events, not just interrupt acknowledgements.

## Validation

Run `scripts/check.sh` for the offline suite and packaged-app checks. Native
acceptance is opt-in; see [native build](native-build.md#validation) and
[verification](verification.md). Never enable live account tests in a public
pull-request runner or copy authenticated profiles into CI.

## Legacy private Hermes adapter

`HermesClient` runs the installation's `venv/bin/python` (or `.venv`) with the
bundled `hermes_bridge.py`, which imports Hermes's `tui_gateway.entry`
dispatcher and never launches, restarts or stops the messaging gateway. Private
state lives in `~/Library/Application Support/NotchCompanion/hermes/`;
`Workspace/` there is the default working directory. `sandbox-exec` denies
writes anywhere in the original Hermes home and checkout, including from child
tools; bytecode writes are disabled. This protects the installation; it is not
an application sandbox.

On connection the bridge copies the owner's configuration and dotenv into 0600
files in a 0700 directory, keeping model, reasoning and tool settings, using a
separate workspace, enabling tool lifecycle events, disabling compute-host
isolation and clearing provider fallbacks. SOUL.md is copied if present.
Sessions, databases, schedules, memories, hooks and plugins are never copied.
Owner settings take effect on reconnect.

### OAuth is borrowed without taking ownership

The `openai-codex` refresh grant is single-use, so the bridge **never copies or
uses the original refresh token**. A process-local adapter reads the current
unexpired access token from the original store whenever Hermes (or the
auxiliary model) resolves it. Static API-key pool rows may be copied; OAuth rows
and grants never are. The original Hermes is the only refresh owner: an expired
token yields an actionable error (renew in Hermes, then reconnect), never silent
authentication, rotation, a paid-model fallback or an auth edit. Source files
are not patched.

`disconnect()` terminates only its own process, letting Hermes's SIGTERM handler
persist history, with a bounded fallback. Reconnect resumes known conversations
via `session.resume`; transient runtime IDs are never durable identity.

## Normalized conversation contract

```swift
@MainActor
protocol RuntimeTransport: AnyObject {
    var onEvent: ((String, [String: Any]) -> Void)? { get set }
    var onConnectionChange: ((Bool, String?) -> Void)? { get set }
    func connect() async throws
    func request(_ method: String, params: [String: Any]) async throws -> [String: Any]
    func disconnect()
}
```

The legacy stdio wire is newline-delimited JSON-RPC 2.0 with ID-correlated
replies. Connect waits for `gateway.ready`; RPCs time out after 90 seconds.
Parsing is incremental and bounded; raw stderr is never displayed or persisted.
Wire events (`method: "event"`, `params: {type, session_id, payload}`) reach
`onEvent` as the type plus a **flattened payload with `session_id` added**; UI
never parses envelopes or terminal output. Other adapters normalize to the same
methods and events.

| RPC | Request | Important result |
| --- | --- | --- |
| `session.create` | `title?` (absent when the runtime is to name the session), `cwd?` | `session_id` (live), `stored_session_id` (durable), `info` |
| `session.resume` | `session_id: durableID` | `session_id`, `session_key`, `messages`, `running`, `status`, `info` |
| `prompt.submit` | `session_id`, `text`, `surface: "hud"` | `status: "streaming"`; content arrives by event |
| `session.interrupt` | `session_id` | acknowledgement; wait for the terminal turn event |
| `session.compact` | `session_id` (idle) | after the native compaction finishes; optional `summary` |
| `file.attach` | `session_id`, absolute `path` | `attached`, `path`, `ref_path`, `ref_text` |
| `image.attach` | `session_id`, absolute `path` | image added to pending attachments |
| `image.detach` | `session_id`, attached `path` | `detached`, remaining `count` |
| `approval.respond` | `session_id`, `request_id`, `choice`, optional `reason` (only with `deny`, only for a request marked `deny_reason`) | `resolved` |
| `clarify.respond` | `request_id`, `answer`, optional `question_id` | `status`, optional remaining question IDs |

Dropping and submission are separate: hover and drop make no runtime requests.
On explicit Send the app creates/resumes the runtime and calls the attachment
RPCs. Non-image `ref_text` is appended to the submitted prompt (removing its chip
omits it). Images are implicit pending attachments, so removing one must call
`image.detach`. Attachment RPCs never submit a turn.

| Event | Payload |
| --- | --- |
| `message.start` | starts a turn |
| `message.delta` | `text` delta |
| `message.interim` | `text`, `already_streamed` |
| `message.complete` | authoritative `text`, `status` (`complete`, `interrupted`, `error`), `usage`, optional warning/error, optional `limit_reached` |
| `tool.start` | `tool_id`, `name`, `context`, optional `args` |
| `tool.complete` | same `tool_id`, `name`, `summary`, `result`, `duration_s` |
| `session.info` | model, working directory, tools and other metadata |
| `session.title` | `title`: the runtime's own name for the session |
| `error` | `message` |
| `approval.request` | `request_id`, redacted `command`, allowed `choices` (`once`, `session`, `always`, `deny`), optional `plan`, optional `deny_reason` when the native deny reply carries a message |
| `clarify.request` | `request_id`, `question`, `choices`, optional `multi_select`; or `questions: [{qid,question,choices,multi_select}]` |
| `clarify.expire` | `request_id` to dismiss |

**Reply segments.** The app keeps a turn's text in the order it was written,
adapter-agnostically. Once a `tool.start` follows text or non-blocking
questions in the current assistant message, the next text (delta, interim,
completion or non-blocking questions) starts a new assistant message, dated
when its first text arrives; a leading blank-line separator is dropped. `message.interim` and `message.complete` text
that the turn's segments already hold (compared without whitespace: all of them
joined, as Codex, ACP and OpenCode report, or a suffix, as Claude and Hermes
report only the final message) keeps them; other text replaces the current
segment's, or starts a new one after a tool call. Calls still running at
completion are finished with an end time. The latest visible user row's
`turnEndedAt` is saved when the turn completes, fails (`error`), or is
interrupted by a disconnect, so a steer or wake keys its own block; its
`turnOutcome` saves how the turn itself ended (a failed delegated child leaves
it finished). A turn the runtime never reports ending (a relaunch while busy,
the client disconnecting, a Stop it never confirms) records `interrupted` unless
an outcome is already saved, and loading an older save records its latest
turn's stop or own failure the same way; a turn without an outcome reads as
finished, so the session's later state never relabels it. The final segment is the session's latest answer
(`latestResponse`, delegation summaries and results). Native history splits replies at the same boundaries, keeping
per-role counts aligned with saved messages: Codex rows end at tool items (a
turn's first reply keeps the turn ID, later ones `turn:item`), OpenCode joins
consecutive assistant messages and splits at tool parts (a refresh delivers text
written before a tool part it has not seen yet, then the poll's tools, then
later text), and ACP load replay joins agent chunks until a
tool call. A restored reply without a native time or saved match takes the
previous row's time instead of the restore time. Resume history covers only the
current native session: rows up to the latest `newSession` row stay as saved,
the rest are matched against the native rows, and the current segment's
`contextCompacted` rows are put back after the message they followed. A send's
`userTurnCount` and Check last send's prefix comparison count only that
segment.

Native delegated work emits `subagent.start`, `subagent.thinking`,
`subagent.tool` and `subagent.complete` on the parent session, identified by
`subagent_id`, `child_session_id`, `delegation_id`, optional `parent_id` and
`depth`, with `goal`, `task_count`, `task_index`, `model`, `tool_count`,
`toolsets`; progress adds `text`, `tool_name`, `tool_preview`; completion adds
`status`, `summary`, `duration_seconds` and usage. **Delegation is
asynchronous:** the parent's `message.complete` may precede its children, so
keep each child active until its own `subagent.complete`.

## Legacy verification

`Tests/Backend/verify_bridge.py` and `verify_approval.py` have live modes that
use real account quota, temporary app-owned state and clearly named test
sessions; read their arguments first. Use the installed Hermes dependency
interpreter, never run live modes in ordinary CI, and never change the source
profile, config, auth or Gateway identity to make them pass.
`NOTCH_HERMES_SOURCE`, `NOTCH_HERMES_SOURCE_HOME` and `NOTCH_HERMES_HOME`
override development discovery; the bridge refuses app storage overlapping the
original home.
