# Verification

This file records what has and hasn't been verified for the current source and
release, plus what each kind of evidence proves. It isn't a change log: a PR
description lists the checks run for that change. Update this file when support
status, acceptance status or a known gap changes.

## Evidence categories

| Evidence | Establishes | Does not establish |
| --- | --- | --- |
| Swift/Python offline tests | Covered routing, persistence, protocol and UI-model scenarios | Real account access or every upstream version |
| Subprocess/protocol fixtures | Message shapes and lifecycle behavior against deterministic fixtures | Live provider behavior |
| Build/signature/resource checks | The built bundle's structure and ad-hoc signature integrity | Developer ID, notarization or Gatekeeper download acceptance |
| Hosted CI on Intel with an ARM cross-build | Tests on Intel and a correctly built `arm64` package | Native ARM test execution |
| Live native prompt | The tested installed runtime/profile and specific scenario | Other runtime versions, accounts or features |
| Offscreen UI fixtures | Layout at sampled endpoints | Physical notch alignment, live hover/drag, glass or smooth motion |
| Downloaded-app test | Installation and launch for that exact ZIP on the tested Mac | Every supported Mac configuration |

Listing and reading tasks through Codex desktop doesn't establish that a session
appears in its visible sidebar, or that live handoff works in general.

## Current status — 2026-11-08

**Release pipeline**

- On 2026-10-29 this repository was recreated from a single snapshot. Releases
  `v2026.10.29-r1` to `v2026.11.8-r6` have been published from it since. The earlier beta `2026.10.28-r2` and the runs below belong to the
  private `notch-companion-prerelease` archive.
- Archived evidence: native ARM CI passed (run `40799805580`): 570 Swift tests
  (18 live tests skipped), 30 Python backend tests (22 native-Hermes tests
  skipped) and 31 release/recovery tests. An ARM runner allocation failure
  happened once (run `40722456527`, no runner and no steps). Automatic Intel
  recovery is unit-tested but hasn't yet recovered a real outage.
- Releases are full GitHub releases marked Latest, with no Beta title or pre-release flag.
- Repository settings were read back on 2026-11-08: public, private
  vulnerability reporting on, issues on, PR creation limited to collaborators,
  workflow token read-only, and only the owner as collaborator. Rulesets: `main`
  requires a PR and blocks force-pushes and deletion; `v*` tags can't be moved or
  deleted. Required status checks aren't set (the check name varies by runner).

**Adapters**

No adapter carries an experimental label any more (maintainer decision,
2026-11-07). The repository went public with the gaps below known and accepted
(maintainer decision, 2026-11-08); Cursor, DeepSeek and OpenClaw don't need live
acceptance before they're advertised.
Every harness now hosts cross-agent delegation. Live acceptance from earlier
private development hasn't been re-run against this source snapshot. Known limits:

- Forks and side chats: offered for Codex and Claude Code only. Codex
  `thread/fork` with `lastTurnId` and Claude Code's `--fork-session` with
  `--resume-session-at` were read from the installed codex-cli 0.162.1 schema
  and Claude Code 2.1.311 CLI and are covered by protocol fixtures and offline
  model tests, with offscreen renders in all three designs; no live fork has
  been run, so whether an unprompted fork is saved natively, and that Claude's
  stream `uuid` always matches its transcript, are unverified. OpenCode, Pi and
  shared Hermes fork natively but aren't wired yet
  ([matrix](backend-runtime.md#forks-and-side-chats)).
- Edit from here (2026-11-17): offered for Claude Code (conversation only),
  shared Hermes (its latest turn only) and OpenCode 2 (conversation, or
  conversation and files). Claude Code's hidden `--resume-session-at` and
  `--rewind-files` options and the `rewind_files` control request were read
  from the installed 2.1.311 binary; Hermes's `session.undo` from the installed
  0.22.3 gateway source; OpenCode's `revert/stage`, `revert/commit` and
  `revert` endpoints from the installed 2.0.30 binary. Covered by unit tests,
  argument fixtures and offscreen renders in all three designs; no live native
  rewind or physical interaction has been run. Unverified: whether Claude's
  truncating resume rewrites its transcript on disk or only branches it at the
  next send (the app resumes at the same answer until a send either way), and
  OpenCode's `files` flag on a real snapshot. On 2.1.358 (2026-12-24, loopback
  stub, no live prompt) the truncating resume accepted the answer of a turn that
  compacted and refused an older one; a fork still accepted the older one.
  Codex 0.162.1 has no rewind for
  the legacy-history threads this app opens, and Pi, ACP, OpenClaw, Legacy
  Hermes and OpenCode 1.x aren't offered ([matrix](backend-runtime.md#edit-from-here)).
- Cursor CLI: not installed here, so prompts and delegation hosting are covered
  by protocol fixtures only. ACP has no pre-approval, so it may ask before every
  companion tool call, and its tool rows may miss the delegation labels.
- GitHub Copilot CLI: not installed or signed in here. `initialize`, `session/list`
  and the signed-out `session/new` error were checked against the published
  1.0.112 binary with an isolated `COPILOT_HOME` and no prompt (2026-11-16).
  Prompts, URL-named modes, the `model` config option, approvals, `session/load`
  replay and delegation hosting are covered by protocol fixtures only; the mode
  and model shapes come from upstream issue reports, not a signed-in session.
  Unverified: `usage_update`, `session_info_update` titles, and whether it asks
  before companion tool calls.
- DeepSeek Harness: profile and extension parity, and delegation hosting through
  the stdio bridge, are covered by protocol fixtures only.
- Antigravity CLI: now runs over `agy acp`. Checked live against agy 1.5.2 with no
  prompt: `initialize`, `session/list`, `session/new` and the delegation bridge
  starting from the session. Still unverified with a real prompt: question and
  MCP tool-call shapes, ACP `usage_update`, whether `session/set_model` stays
  per-session, and resuming an older stream-json conversation that has content.
  Running `agy acp` lets agy's own self-updater run. 1.5.25 (2026-12-24):
  `initialize` in a signed-out throwaway home only; it advertises images and
  `session/fork`. No image has been sent.
- Hermes: delegation hosting relies on Hermes 0.22.3 internals and fails closed
  with a notice if they change. Checked against the installed 0.22.3 with a
  throwaway frontend and no model call; no live delegating prompt yet.
- Hermes 0.23.4 (2026-12-01): its Copilot sign-in left core, which failed the
  authentication guard at startup. Checked against the installed 0.23.4: the
  native guard tests, protected startup with fake keys, the existing profile's
  connection, model catalog and session effort without a prompt, delegation
  hosting, and the adapter's request fields against its wire contracts. Not yet
  checked: a live prompt, and a real credential-hook plugin (an offline fixture
  plugin only).
- Hermes 1.0.8 (2026-12-24): checked against the installed 1.0.8 in a sandboxed
  throwaway profile, with a loopback stub answering as the model, so no live
  model prompt. With a second gateway running on the same profile, chats stayed in
  the protected frontend: create, resume, model and effort, prompt, approval,
  question, steer, interrupt, undo, compress, delegation tools and the platform
  hint. The same launcher also ran a turn on the 0.23.4 source. Refusing an
  unknown relay is covered by fakes only. Not yet checked: the app window itself.
  `persistent` effort was seen refused on an unflagged model; no flagged model
  was tried.
- Hermes's Claude subscription plugin 0.5.10 (2026-12-24, Hermes 1.0.8, Claude
  Code 2.1.358): a short live prompt on Haiku answered twice through the protected
  frontend in a throwaway Hermes home, with the Mac's own Claude Code login,
  which stayed signed in. The user's own profile connected and listed its three
  usable providers with its protected files unchanged, without a prompt.
  Switching between the plugin and OpenRouter in one session was checked offline.
  Not yet checked: a turn during which Claude Code renews its login (the write
  rule is covered by a fixture program with the same signing identifier), tool
  calls, and several pooled logins.
- OpenClaw: delegation hosting through a role-`node` Gateway connection is
  covered by a fake-Gateway fixture only (OpenClaw isn't installed). Node
  pairing, command approval and the agent's `sessionKey` form are unverified.
- OpenCode: 2.0.30 per-session delegation servers were checked live with no
  prompt (opt-in test with an isolated data folder; `~/.config/opencode`
  unchanged). Not yet checked with a model call: whether the deny rule hides
  other sessions' servers or only refuses them, and whether child sessions
  inherit the rules; the `_meta` ownership check covers both. OpenCode 1.x
  doesn't host. The child-discovery race and the unstable pre-send snapshot are
  covered by offline fixtures only, not live OpenCode.
- Pi: no terminal-rendered extension UI and no built-in tool approvals.
- Compact, Start fresh and Resume at reset (2026-11-16): covered by unit tests,
  protocol fixtures and offscreen renders only, no live native prompt. Codex's
  `thread/compact/start`, its `contextCompaction` turn and the
  `usageLimitExceeded` error shape come from the installed 0.162.1's own
  generated protocol schema; Pi's `compact` RPC and events from its installed
  RPC documentation; Claude Code's `/compact` and `compact_boundary` from the
  Agent SDK's slash-command documentation, not a print-mode prompt; Hermes's
  `session.compress` result and resume-to-tip from the installed 0.22.3 source. Claude
  Code 2.1.358 accepts `/compact` as stream-json input and reports
  `compact_boundary` before its result (loopback stub). Not yet checked live:
  whether Codex reports the reached window
  before or after the failed turn, and Claude's `rate_limit` category on a real
  limit stop. Legacy Hermes, OpenCode, ACP agents and OpenClaw offer no Compact.
- Goals (2026-11-16): the companion loop is covered by unit tests (marker
  parsing, follow-ups through the queue, cap, Stop, failure, limit and Resume at
  reset, open questions, busy children, launch, decoding) and offscreen renders
  in all three designs, no live native prompt. Every harness runs the companion
  loop. Native mechanisms found but not driven
  ([matrix](backend-runtime.md#goals)): Codex's `thread/goal/*` (from the
  installed 0.162.1's generated schema and the `goals` feature list) and Claude
  Code's `/goal` Stop hook (from the installed 2.1.311's own strings). Not yet
  checked live: how reliably each model ends with `GOAL COMPLETE`.
- Deny reasons: Claude Code's deny `message` is covered by protocol fixtures,
  and OpenCode's reply `message` by the offline HTTP fixture and the installed
  OpenCode 2.0.30's own reply schema (read from the binary, no prompt). Not yet
  checked with a live prompt: how either agent words its response to a reason,
  and OpenCode 1.x.
- Session titles: a session sent without a chosen title took its runtime's name
  in a live native prompt (macOS 27.2, arm64, 2026-11-11) on Claude Code
  2.1.311, OpenCode 2.0.30 and Antigravity CLI 1.5.3. The same prompt showed
  Codex 0.162.1 leaves its thread unnamed. Hermes 0.22.3's `session.title` is
  read from its installed source only (its sign-in needed renewal, so no prompt
  ran). OpenCode 1.x and the ACP title update for Cursor and DeepSeek are
  covered by fixtures only.

- Claude computer use: unavailable. Installed 2.1.333 and 2.1.358 refused the
  companion's former launch entry as a reserved name in every turn's `init`, with
  the project's `/mcp` switch off and on, so the entry and its approval were
  removed.
- Claude Code 2.1.358 (2026-12-24): driven over the companion's stream-json
  requests in a sandboxed throwaway configuration, with a loopback stub answering
  as the model, so no live model prompt: `initialize`, models, efforts and
  Ultracode, permission modes, approval, question, subagent, steer, interrupt,
  title, `/compact` as stream input, resume, fork and truncating resume. Four
  turns with the companion's launch arguments reported no `init` error.
  Not yet checked: a signed-in account and the app window itself.
- Claude Code Ultracode: the `apply_flag_settings`/`get_settings` shapes were
  checked live against Claude Code 2.1.308 with no prompt (throwaway
  `--no-session-persistence` frontend), including keeping an `--effort ultracode`
  profile's own state across an effort change and reading it from
  `ultracodeRequested` when the opening model lacks Ultracode. Restating it beside
  effort, the profile's own state across a reconnect, the workflows-off refusal,
  a CLI without the field and a process stopping during the opening read are
  covered by protocol fixtures, and the row's tag and
  the picker's switch by the `model-chooser-ultracode` offscreen fixture in all
  three designs. Not yet checked with a live Ultracode prompt or a physical click.
- Claude Code Auto permission mode (2026-12-24): checked against the installed
  2.1.358 in a sandboxed throwaway configuration with a loopback stub answering as
  the model, so no live model prompt: the echo, a turn reporting `auto`, both
  `disableAutoMode` settings, a model without it (not listed, refused, and
  silently dropped to `default` after a model switch) and reading the settings
  without a session. Claude's safety check runs on its server; through the stub's
  address it could not run, and the CLI denied the risky command rather than
  running it or asking, so expect that behind an `ANTHROPIC_BASE_URL` proxy.
  Offering, send order, refusal, delegation ranks and Codex's rejection are
  covered by unit tests and protocol fixtures, and the chooser by the
  `permission-modes-auto` offscreen fixture in all three designs. Not yet
  checked: Claude's own review blocking an action, a plan or organization that
  refuses Auto, and a signed-in account.

**Interface**

- The island update, stage, "Worked for" fold, context bubble and session list
  are covered by offscreen fixtures in all three designs. No physical-notch,
  live-hover or VoiceOver acceptance has been done for them.
- Responsiveness (2026-11-23): what publishes the model (pointer samples, a
  conversation already read, the host's refresh), the registry's bytes and the
  order of its writes, and the cheaper text checks are covered by offline
  tests. The main-thread cost per 60 Hz tick was measured with the opt-in
  offscreen harness ([native build](native-build.md#validation)) on one Apple
  silicon Mac in an optimized build, before and after, over a 400-turn session:
  a pointer sample 56 → 0.4 ms, a frame of the notch moving 56 → 6–8 ms, a
  delta in another session 56 → 5–8 ms, a delta in the session shown 103 → 14
  ms, and a save of a 52 MB registry after one session changed 564 → 15 ms;
  scrolling itself stayed at about 8 ms. That is not a frame rate: nothing was
  measured on the physical notch, in the running app or with Instruments. The
  closed notch at rest (2026-12-24): the real host with a mock transport over
  217 sessions used 9–10% of one core before and 4.5–5% after its tick and its
  eyes stopped repeating unchanged work, awake and dozing alike. One
  hosted test checks that the transcript is drawn again for a turn unfolding
  and a new message, not for each value it reads from the model.
- Session files (2026-12-24): order, additions and removals, which files a save
  writes, the split of an earlier single file with both backups kept, files a
  crash left behind, one and all files unreadable, a later layout, a failure at
  each step of a save that syncs, overlapping saves of two writers and the
  latest a draft is saved are covered by offline tests. In an optimized build
  over a synthetic 77 MB registry of 217 sessions on one Apple silicon Mac, a
  save after one ordinary session changed wrote 77 → 0.33 MB, loading took
  about 490 → 100–190 ms and the loaded registry 303 → 138 MB of memory; the
  split itself took about 0.8 s, once, off the main thread. Not yet checked: a
  real registry, two real processes, and power loss during a save.
- Scheduled tasks and PR watch: schedule arithmetic (DST in both directions,
  time-zone change, clock set back, weekly, hourly, once), missed-run catch-up
  and skipping, waiting on a busy destination and on the previous run, restart
  deduplication, the send path's label, and PR events, deduplication, back-off
  and merge stop with a fake `gh` are covered by unit tests; the pages by the
  `--automations-only` and `--git-actions-only` offscreen fixtures in all three
  designs. Not yet checked live: a run across real sleep and wake, a real
  time-zone change, and `gh pr view` against a real pull request.
- Markdown tables, the deny reason field and Find in the full-session window
  are covered by offline tests and the `--transcript-only` offscreen fixtures in
  all three designs. Not yet checked live: ⌘F/⌘G through the menu, Return,
  ⇧Return and Escape in the find field, trackpad scrolling of a wide table, and
  VoiceOver reading a table.
- The composer's settings row under the field, the draft's centred harness and
  folder choosers and the file drop list (current, recent and New session) are
  covered by offline tests and offscreen fixtures in all three designs. Not yet
  checked live: a physical drag across the rows, the drag image gliding into the
  attach button, the chip's spring and the new attach sound on speakers.
- The panel header, Changes open by default, snooze, queued
  Edit/Steer, the Plan ready row, agent logos and the quieter Instrument design
  are covered by offline tests and offscreen fixtures in all three designs. Not
  yet checked live: hover and pressed states of Instrument's white keys, the
  question card's More button and scroller flash, keyboard shortcuts for queued
  messages, and a snooze waking on a real question or approval.
- Keep awake (2026-12-24): when a turn holds off idle sleep and lets go is
  covered by offline tests that read macOS's own list of power assertions for
  the process. Not yet checked: a Mac left alone on battery through a long turn.
- Composer completions: the `/` and `@` triggers, ranking, hint selection,
  the open list owning ↑/↓, Return, Tab and Escape (and not opening under
  marked text), the per-session and per-folder command cache, Claude's
  `initialize` command list without `/clear`, ACP `available_commands_update`,
  Pi's `get_commands` and the Git and walked file lists are covered by unit
  tests and protocol fixtures; the lists by offscreen fixtures in all three
  designs (`--completion-only`). No live native prompt has sent a listed
  command to any harness, no physical input method or VoiceOver has been
  tried, and which ACP agents send `available_commands_update` is unverified.
- Continue and the panel's keys (2026-12-24): when Continue is offered, its one
  message and the untouched draft, the order ⌘1 to ⌘9 follow, and digits and
  Return in a question (choosing, several choices, typing into a field, never
  answering a permission request) are covered by offline tests, the last ones
  with key events sent to a real window. Not yet checked: the Session menu's
  keys through the physical notch, and Continue against a live harness.
- Worktree sessions and worktree cleanup: creating a session's worktree from
  a local base branch, a refused creation keeping the draft, cleanup keeping
  uncommitted work and unmerged branches, a delegated child following its
  parent, the user's own worktree left alone, and recreation from a kept
  branch are covered by unit tests against temporary Git repositories; the
  draft's workspace choice, base-branch picker, Git error and branch chip by
  offscreen fixtures in all three designs (`--worktree-only`). No live native
  prompt has run in a worktree session, and the picker has not been used
  physically. Children isolated before this change have no worktree record,
  so their worktrees are never removed.
- Git actions (Commit, Push, Open pull request on the latest change card):
  status parsing, committing exactly the included paths (literal pathspecs,
  renames, staged and unstaged deletions, an excluded staged file left
  staged), a recreated rename source left out, sessions sharing a checkout
  waiting for each other, cleanup keeping a worktree during a push, a send
  refused during a Git action, a failed push retried, a push
  confirmation re-asked after a branch switch, a failing hook's output with
  nothing committed, `git push -u` to a local bare remote, push confirmation
  for a default branch, GitHub remote detection, the compare URL, `gh pr
  create` arguments and an existing pull request (a fake `gh` script), the
  recorded worktree base and the idle gate are covered by unit tests against
  temporary repositories; the row appearing for a session in the project's main
  folder, and no row or gap outside Git, by a hosted view test; Claude Code's
  `session.draft_title` (persist false, no turn) by its protocol fixture; every
  state by offscreen fixtures in all three designs (`--git-actions-only`). No
  live push, pull request, signed commit, real hook or live Claude title draft
  has run.
- macOS notifications and the estimated cost: which moments notify (snoozed,
  on-screen, child results and questions), their removal once read, the price
  table, per-model recording from Codex and Claude protocol fixtures and the
  Usage page's estimates are covered by offline tests; the denied switch and the
  Usage page by offscreen fixtures in all three designs. Not yet checked live:
  the authorization prompt, delivery and click-through from Notification Center
  in an ad-hoc-signed build, and whether installed Codex and Claude Code report
  splits that pass the checks (a turn that does not shows its tokens as
  unpriced).
- Outside MCP clients: hash-only token storage surviving restart, the
  constant-time match, revocation closing an open `notch_session_wait` over the
  socket, the outside tool set and every `capability_denied` refusal, listing
  across projects, steer/queue sends labelled with the client and retried once,
  `create_sessions` folder rules, the saved port with fallback and its notice,
  and the Host/Origin guard (also for session tokens, over the socket) are
  covered by unit and protocol tests (`DelegationTests`); the Settings block
  and a “From <client>” message by offscreen fixtures in all three designs
  (`--outside-clients-only`). No real outside client (Claude Desktop, Codex,
  Cursor, Claude Code) has connected yet, and no snippet has been pasted into one.

- Configurable shortcuts and dictation: which keys a recorder accepts, cancels,
  clears or refuses (including the other action's combination), persistence
  (including a shortcut turned off) and draft joining are covered by offline
  tests, and so is dictation waiting for an input method's composition,
  including Send or a queued Edit replacing it, against the real editor
  coordinator with simulated marked text. The recorder view's monitor and
  window handling are not tested, and no physical input method has been tried. The
  microphone's converter tap feeding macOS's on-device transcriber is covered
  by an opt-in test (`NOTCH_RUN_DICTATION_TEST=1`) with synthesized speech.
  Parakeet's download, load and transcription are covered by an opt-in test
  (`NOTCH_RUN_PARAKEET_TEST=1`, cached in `~/Library/Caches/NotchCompanionTests`)
  checked on 2026-11-08 on an Apple silicon Mac with macOS 27: the
  download is 483 MB, and synthesized English and German speech, with no
  language chosen, came back word for word through the 16 kHz microphone tap.
  The engine preference and Parakeet's missing and Delete states are covered
  offline, and the Settings rows and the welcome's dictation step by offscreen
  fixtures in all three designs (`settings-parakeet-560`, `compact-welcome-3`). Not yet checked live: speaking into a physical
  microphone, the Microphone permission prompt, a model download started from
  Settings or the welcome, a Parakeet preview while speaking, the idle unload, a failed load
  followed by Try again, or a shortcut another app already holds.
  Hold to ask: sending the heard words as a new session with the default
  harness and folder while the panel stays closed, keeping words that cannot be
  sent in a draft, the island's height per line and its six-line limit, its
  spring and close, and the microphone level are covered by offline tests; the
  island by offscreen fixtures (`island-ask-*`); and the real host opening,
  growing, closing and clearing it by `--island-smoke` on 2026-11-11 (a
  notched MacBook, macOS 27), entered through a fixture hook rather than the
  key or a microphone. In that run 29 older smoke checks fail, as they do on
  `main`: most compare the window, which now carries the flares' margins and
  the pointer pull's room, with the body. Not yet checked live: holding and releasing the
  physical shortcut (Carbon's release event), speaking into the island, the
  bars following a voice, a Parakeet preview in it, or a send to a real harness.
  FluidAudio
  is pinned, but it fetches the model from the Hugging Face repository's
  `main`, so a later upstream change to the weights would reach new downloads.

**Not yet done**

- A downloaded release hasn't been installed through Gatekeeper on another Mac.
- No full manual secret review has been done. Before the switch to public, a
  pattern scan of every pushed branch and tag found only test fixtures, and every
  author address is the GitHub noreply address. A scan isn't a certification.
- The bundled agent marks haven't had a formal rights review. The maintainer kept
  them following t3code's practice; see [third-party marks](third-party-marks.md)
  for what that comparison covers.
- No physical UI acceptance of a release build has been done.

## Release acceptance

The repository went public before these checks passed (see
[releasing](releasing.md#public-repository)). They remain the bar for calling a
release accepted:

- Test the exact downloaded ZIP on another Mac or clean account: extract, move to
  Applications, Gatekeeper approval, launch and agent setup.
- For each agent advertised as supported, test a real prompt, a tool or approval
  interaction, cancellation, restart and exact native session resume.
- Check provider/profile continuity without copying or changing credentials.
- Check physical-notch and external-display placement, hover, keyboard input,
  drag/drop, readable text, Reduce Motion and ordinary macOS permission prompts.
- Replace the app with an update only after all parent and child work is idle,
  then check that drafts, history, native IDs and read receipts survived.

When recording results, include the tested OS, architecture, runtime version,
scenario and outcome. Leave out account names, profile contents, raw transcripts
and real session identifiers.
