# Interaction design

This is the current UI contract: Quiet Companion, white eyes as the resting
character (joined by a [mascot](#mascot-stage), Mote, Fold or Soot, when the
island opens if selected), one continuously expanding notch with island tiers
(glance, announcement or stage, live activity), a two-row expanded header, and
per-session status dots. Test results and native evaluation limits live in
[verification](verification.md).

## Release version

The bottom of Settings (compact panel and full-session window) shows the
bundle's stamped calendar release and build, for example
`Notch Companion 2026.10.27-r1 · Build 1`, as selectable text. A bare SwiftPM
executable shows `Development build`. PR builds carry a preview marker and show
`Preview pr-N-HEAD12` even when numeric bundle version fields exist. Under it, a
quiet footnote says the agents' names and logos are their owners' trademarks and
that Notch Companion is not affiliated with or endorsed by them (the README
carries the same line).

## Placement and expansion

The eyes sit in a black extension immediately left of the physical notch; the
camera housing hides anything drawn behind it.

- The resting extension has **exactly the notch's height**, top and bottom
  aligned, so both read as one seamless silhouette: no shorter capsule, step or
  floating container.
- With a physical notch, the band height is the reported top safe-area inset
  plus 1 point (the bare inset leaves a visible seam). Use that height for eyes,
  hit area, launch, live activity and announcements.
- Width is the camera width plus a 58-point left extension and a right shoulder
  of at least 24 points that grows to keep every dot outside the camera.
- Without a notch, simulate a 200-point camera: one centred 258 × 32 band.
  Account for neighboring menu-bar content.

Opening expands **one panel and one black silhouette** to 560 × 544 points
(clamped on small screens): a 64-point header above a fixed 560 × 480 content
region. The header is two rows on one grid:

- **Top row** (band height + 4): the eyes, 1.7× larger, with their left edge on
  the 20-point content margin, and 24-point icon controls (Mark all as read on
  Your sessions, New, Settings gear) at the right margin, 6 points from the
  top. No text, so a physical camera never splits a word.
- **Title row** (28 points): the page title with Back and the Team chip. On a
  session, a status dot follows the title (6.5 points in the session's status
  colour; a lit 6-point LED in Instrument): it breathes while work runs (still
  under Reduce Motion) and hides when nothing is live or unread. Its word
  (“Done”, “Needs your answer”, the running tool) is its tooltip and the
  title's spoken value; banners and the transcript explain the rest. States
  the user must act on (**Check native work**, **Send unconfirmed**) keep the
  word as a short amber subtitle directly under the title.

Content starts directly under the title row; the transcript's own 14-point
inset and edge fade give it air.

Displays without a notch use the 32-point simulated band, so the layout is the
same on every Mac. These are regions inside one `UnifiedNotchView`, not
separate windows.

One `NotchPresentation` snapshot supplies progress, native frame, header
height and the [island tiers'](#island-tiers) amounts (`peek`, `announce`,
`live`, `stage`, `hello`). That progress drives the host frame, outline clip,
mascot expansion and content fade; there is no independent body window, body
mask or expansion animation.

- Expansion uses the panel spring: 95% open at 0.23 s, content interactive at
  progress ≥ 0.95, outline overshooting about 1.5% and settling by 0.5 s.
  Progress itself never exceeds 1. Width trails height (see
  [organic island](#organic-island)).
- Collapse is a 200 ms ease-out. Both are top-anchored; reversals take time
  proportional to remaining progress. Reduced motion snaps all state together.
- Lay the transcript out at its endpoint size and reveal it through the one
  outer shape; never stretch text or draw beyond the curved outline.
  Pointer/drop hit testing matches the visible shape.
- Header and transcript use normal `VStack` layout (offset transforms blanked
  history during native resizing). Programmatic scrolling uses SwiftUI's scroll
  proxy with a zero-sized position observer. No force-redraw workarounds.

| State | Behavior |
| --- | --- |
| Resting | Small white capsule eyes, quiet idle, occasional blink. |
| Pointer nearby | Eyes follow the pointer with eased movement. |
| Pointer touches the companion | A boop: the eyes flinch shut, then pop into a `^ ^` smile with a small hop, within 0.85 s. A visible [mascot](#mascot-stage) also wobbles like jelly about its feet or sill, the eyes riding its face. Once per touch, at most every 0.85 s, never during a file drag; skipped under reduced motion. |
| Hover preview | With **Open on hover** on (`notch.openOnHover`, default on), 120 ms of resting-band hover opens the [glance](#island-tiers) or, with Hover preview set to Full panel, the passive panel. No typing focus. Off: the notch stays closed until a click, shortcut or file drag. |
| Open for input | Clicking opens and pins the panel; clicking a preview promotes it rather than closing it. Hover, click or shortcut opening plays the opening cue once (respecting Sounds and volume); pinning does not replay it. |
| Expanded character | Eyes: the same white eyes, 1.7× larger, at the left of the top row. No body, mouth or color inversion. Mascot: the eyes travel onto the [mascot's](#mascot-stage) face in the header's left column. |
| Thinking | Expanded, eyes look up and drift. |
| Answering | Expanded, eyes look toward the transcript. |
| New tool call | Expanded, a brief glance toward the transcript. |
| Working | Expanded, narrowed eyes scan like reading; the title's status dot breathes and its tooltip names the running tool. |
| Pointer leaves | A passive preview closes 300 ms after the pointer leaves the unified surface; the full panel plays the collapse cue once, the glance closes silently. Moving within it never dismisses it. |
| File approaching | Drag entry opens the panel before the drop, widens the eyes and lists where the files can go. |
| Needs input | Wider eyes with a small periodic hop; expanded, they look toward the request. |
| Finished | A brief `^ ^` smile with three twinkles, then settled. |
| Dozing | After 150 s with no work, question, announcement, open tier or nearby pointer, the eyes nod off into soft `‿ ‿` lids that bob with slow breaths; a pointer within 140 points wakes them with a small start. |
| Disconnected or failed | Worried flat ovals, inner ends raised, one short shake; clear text when opened. |

Work-specific poses apply only in the expanded panel; the resting band and
glance keep pointer-following eyes while work runs.

Control–Option–Space (by default) opens the panel for input. Escape dismisses
it and suppresses automatic reopening until the pointer has left. Drafts
survive dismissal. Preserve keyboard access.

**Global shortcuts.** Settings → **Open the notch**, **Dictate a new
session** (Control–Option–V by default) and **Hold to ask**
(Control–Option–A, see [dictation](#dictation)) each show a pill with the
combination (`⌃⌥Space`). Clicking it reads “Type shortcut…”: the next key with Control,
Option or Command (or a bare F1–F20) becomes the shortcut; Shift alone or a bare
key answers “Add ⌃, ⌥ or ⌘”, another action's combination “Used by …”, Escape
cancels and a bare Delete turns it **Off** (it stays off across launches). One
recorder listens at a time; while it does, no shortcut fires and Escape
does not close the panel, and it stops when its window loses the keyboard
(collapsing the notch, clicking elsewhere). A restore button returns a changed
shortcut to its default unless another action now uses that default.
Shortcuts are Carbon hot keys (no Input Monitoring), which also report Hold to
ask's key coming back up; one another app holds
shows an amber warning and drops from the menu-bar tooltip and menu. Without
on-device speech the two dictation shortcuts are neither registered nor shown. Preferences:
`notch.shortcut.openPanel`, `notch.shortcut.dictate`, `notch.shortcut.ask`
(empty data = off).

**Keys in the open panel** and the full-session window, through the app's
Session menu: ⌘N starts a session (the notch reuses an untouched draft), ⌘1 to
⌘9 open the sessions in the order Your sessions shows them, with its filter and
search, and ⌘. stops the current turn. In a question, 1 to 9 choose an answer
and Return replies while no text field has the keyboard; typed into a field they
are text. A permission request takes no plain key, since its card can appear
while you type. The welcome takes none of these.

Gaze and blink are continuous, sampled at 60 Hz; one 18 ms exponential filter
eases gaze, with no second SwiftUI spring. A frame that looks like the last one
is not drawn again, with positions snapped to an eighth of a Retina pixel, and
the dots and mood that tick reads are worked out again only after a change to
sessions, requests or the selection. Tracking reaches 1,200 points; the
expression/blink range is 140 points, and hover-to-open still requires entering
the resting band. Expression changes blend over 220 ms. An approaching file widens the
eyes; avoid large idle bounces. Expanded attention uses fixed directions toward
the transcript and request area, not tracked row positions. Reduced motion
keeps each state's static pose, drops scans, hops, shakes, glances and timed
smiles, and suppresses pointer movement.

## Right-side session indicators

Each session has its own dot, in session-list order by stable ID. Delegated
children contribute to their parent instead of adding dots.

| Session state | Dot |
| --- | --- |
| Working session/child | Orange, breathing slowly (static under reduced motion). |
| Waiting session/child | Orange. |
| Unread failed session | Red. |
| Unchecked finished session | Green. |
| Idle, interrupted, or read finished/failed | Hidden. |

A [snoozed](#conversation-usability-and-session-management) session keeps its
working dot but shows no unread dot until it wakes.

Dots are 5 points wide at 8-point spacing. A physical notch reserves at least
24 points on the right and grows that shoulder to keep every dot outside the
camera; a row wraps only at the screen edge. External mode fits dots inside the
simulated camera and stays 258 points wide. Expanded bounds do not change when
a dot is acknowledged. Sessions shown in the [live activity](#living-island)
fold their dots into it; other dots keep their order after it.

**Read receipts.** Only reading a selected conversation after the notch fully
expands (or the active full-session Conversation tab) acknowledges its current
result. Sessions, settings, activity, team views or a stored selection alone do
not. A result arriving while its conversation is shown is acknowledged
immediately. A locked or off-console desktop is not a check-in. Receipts persist
across relaunch; new turns, rejected sends, late delegated results and
[Mark as unread](#conversation-usability-and-session-management) can produce new dots; duplicate terminal events never resurrect a read dot.

**Mark all as read** (checkmark beside Your sessions, notch and full-session
sidebar) acknowledges every current result and saves immediately, leaving work,
history and selection intact; it is disabled with nothing unread. Session rows
show a green check or red mark only while unread; once read they keep only a
quiet mark for a failure and dim their title. Tooltips and accessibility labels
distinguish read and unread.

## Island tiers

Between the resting band and the full panel sit small tiers of the **same**
silhouette, panel and clock: `NotchPresentation.peek` (the glance, or
[Hold to ask](#dictation)'s listening island) and `.announce`
(widened band) interpolate on one `UnifiedNotchMotion`.

**Glance (hover).** With Hover preview set to Glance (`notch.hoverPreview`,
default), resting-band hover opens a pure-black island about 420 points wide,
centred like the panel, top-anchored, covering the band and camera.

- The band keeps the eyes (slightly larger) at the left and, right of the
  camera, a summary (“1 needs you · 2 working · 1 new”, symbol counts where
  words do not fit, or “All caught up”).
- Below: up to three 44-point rows by priority (needs you, working, unread
  failure, unread result, then recent; quiet archived,
  [auto-archived](#conversation-usability-and-session-management) or snoozed
  sessions and untouched drafts skipped; a snoozed session's unread result
  counts as quiet). Each has a status glyph (spinning orange arc;
  solid discs with a dark mark for a pulsing amber question and, while unread,
  a green check or red warning, so the rows that need you are never the
  dimmest; quiet marks once read),
  title, runtime, live turn timer or age, and one line of real detail (the
  question, running tool and argument, streaming tail, failed child, “Asks: …”,
  or the result's first line, e.g. “Sent report.pdf”).
- A 34-point **New session** row names the harness a new draft would use; with
  no rows it is the only row. It opens the panel on a ready draft, reusing an
  untouched one. Height follows the rows and re-springs when they change.
- Opening uses a light spring (about 3% overshoot, settled in 460 ms); scalar
  states stay within their endpoints and rows materialize one after another.
  Closing is the 200 ms ease-out; promotion uses the panel spring.
- The glance is silent, takes no focus and never acknowledges a result.
  Clicking a row opens that session; clicking elsewhere, the shortcut or a file
  drag promotes it to the full panel with the opening cue and drop targets.
  Outside clicks close it.

**Announcement.** When a session finishes, fails or asks for input while the
notch is not expanded, the band keeps its height and widens on the right (the
camera-side edge never moves) to show the colored status icon and the session
title, then one line of the message, sized to the text within 120–230 points.
The icon and its color carry the verb, so no “Done”/“Failed”/“Needs you” word
is drawn; VoiceOver still hears “Done: <title>. <message>”, the message cut at
400 characters. The title comes first at its full width; the message follows
in secondary color only in the width left beside it, and is left out rather
than shown as a stub when less than 70 points remain (the stage and glance
still show it). Both truncate at the tail. It springs open, holds 4.2 / 5 /
6 s (done / failed / needs you), and retracts over 340 ms. The eyes take the result's expression
and look at the label. Clicking it opens the session; hovering opens the
glance. Dots stay to the label's right.

The message is a snapshot taken when the moment is announced, so it keeps
saying what happened even if the session moves on during the hold:

- Done: this turn's answer as one plain line (Markdown removed), never the
  prompt or an earlier turn's answer.
- Failed: the runtime's reason from its error event, else the reason the
  failed turn's own terminal event or notice gives, else “Send unconfirmed”,
  the failed delegated child, this turn's last answer, or “Something went
  wrong”.
- Needs you: the question's text, or the command an approval wants to run.
- The first-launch hello reads “Hi! Hover here to begin”.

**Aura.** A click-through, non-activating `NotchAuraPanel` ordered directly
**behind** the notch panel mirrors the presentation while an effect plays, then
orders out; the black body hides the inner half of each stroke so light seems
to come from the edge. Finished: two traces race from the bottom centre around
both corners (720 ms), a mint flare with streaming dashes, and an expanding
ring (about 2.1 s). Failed: a red double flicker while the island shakes (see
[island delight](#island-delight)). Needs input: two amber breaths and a gentle
ring. Reduced motion keeps only a soft fade. The aura owns no geometry, input
or expansion and never plays while the full panel is open.

**Toast.** In the open panel, a result from a session other than the one being
read appears as a small capsule below the header (status glyph, title, then
one line of the message by the band's rule, only in the width the title
leaves, and “Open”; no verb word, VoiceOver keeps it), at most 380
points wide, for the same hold, until the panel closes or that conversation
opens; clicking it opens the session. The band, toast and aura never play for a conversation
that is on screen. VoiceOver hears each announcement.

**Status effects** (`notch.statusEffects`, default on) controls announcements,
toasts, the aura and the rim comet; its Preview button closes the panel and
plays the finished effect. Dots, eyes, sounds and receipts are unaffected.

**macOS notifications** (`notch.systemNotifications`, Settings, default off)
also posts each announced moment of a top-level session (finished, failed,
needs you) to Notification Center at the moment the notch announces it,
independent of Status effects: the session title, then the harness and the verb
(“Codex · Done”), then the announcement's message (the answer's first line, the
failure's reason, the question or the command). Never while that conversation is
on screen in the panel or the full-session window, never for a snoozed session,
and never for a delegated child's own result; a child's question appears under
its parent's title (it wakes a snoozed parent, so it notifies) and opens the
child's card. No sound of its own (the app's
cues play). Each session keeps at most one notification, replaced by the next
and removed once the session is read (opening it, or Mark all as read) or
deleted. Clicking one opens the panel on its session. Turning the switch on asks
macOS for permission (alerts only); while denied, an **Allow in System
Settings** button beside the switch opens System Settings → Notifications on the
app's page. Authorization belongs to the bundle identifier
(`com.notchcompanion.mac`) and needs no entitlement, so the ad-hoc signature
does not affect delivery and a rebuild keeps the choice; a bare SwiftPM
executable has no bundle and never posts.

## Living island

None of these adds a window or a second outline animation.

**Live activity.** While sessions work or wait, the band's right shoulder shows
one glyph per busy session: needing-you first (amber pulsing question), then
working newest first, each a ring spinning around its running tool's glyph
(terminal, file, edit, search, web, delegated agents, plan, or a sparkle while
thinking), morphing as tools change. At most four glyphs; further sessions keep
their dots. No turn timer in the notch.

- Physical notch: the shoulder is an 8-point camera gap + glyph row (at least
  38 points; each glyph beyond two adds 21) + 12 points, so one or two glyphs
  mirror the eyes' 58. Simulated notch: the band widens 24 points, centred.
- `NotchPresentation.live` springs like the other tiers and retracts over
  340 ms; content materializes from a blur and glyphs scale in and out. An
  announcement takes the shoulder for its hold, then hands it back.
- Clicking a glyph opens its session. **Live activity** (`notch.liveActivity`,
  default on) off restores dots alone.

**Interactive glance.** A row whose pending request is simple gets a 30-point
line of choices answered in place: approvals offer **Deny** and **Allow once**
(broader grants stay in the full card; an approval without a one-time choice
opens the session); a single-choice question with up to four options totalling
56 characters offers each. Answers use the card's native path, duplicate
protection and send cue; the glance stays open. Hovering a running row swaps
its runtime name for a **Stop** that interrupts without opening or selecting.

**Motion language.** Panel content and announcement/live labels materialize
from a light blur; timers roll digits; tool
glyphs morph. A faint rim along the open island's sides and bottom (starting
below band height) defines it against dark wallpapers.

**Press.** Holding a click on the band or glance band squeezes the island about
its centre (2% of width, 3% of the glance body height, 110 ms) with the top on
the screen edge and the band at notch height. Release springs back, or straight
into the panel when the click opens it. Skipped under reduced motion.

**Launch and welcome.** At launch a drop with the eyes in it pops out of the
top edge (see [organic island](#organic-island)). On a new user's first launch
the [welcome](#welcome) follows at 3 s and ends with a sage **Hi! Hover here to
begin** announcement (skipped with Status effects off).

**Gestures, haptics, login.** **Swipe on the notch** (default on): a
two-finger swipe down over the band or glance opens the panel; up over the
glance or the panel's header row closes it. Transcript scrolling is unchanged,
finger direction counts regardless of natural scrolling, each gesture acts once
and momentum never acts. **Haptic feedback** (default on) taps a Force Touch
trackpad when the glance opens under the pointer, a swipe lands, or a dragged
file crosses between drop targets. **Open at login** registers a login item and
links to System Settings when macOS needs approval. **Keep the Mac awake while
agents work** (`notch.keepAwake`, on by default) holds off idle sleep during a
turn, a child's included, and for a minute after it. A turn that waits for you
or has reported nothing for an hour does not hold it; a child waiting for you
does not hide another one still working. The display still sleeps,
and closing the lid still sleeps the Mac.

## Island delight

Each effect is brief, driven by real state, and dropped under reduced motion.

- **Failure shake.** The island shakes horizontally like a rejected Face ID:
  at most 6 points, dying away over 0.5 s. Only the notch and aura windows move;
  `NotchPresentation`, geometry and hit testing stay put, and the window lands
  exactly on the announced band.
- **Announcement icons act out their verb,** which they replace as a word in
  the band and on the stage: Done draws its check, Hi waves, Failed wiggles,
  Needs you hops.
- **Writing waveform.** While an answer streams, its live glyph is three bars
  that jump as text arrives and settle within about a second of a pause.
- **Working shimmer.** A soft highlight sweeps a glance row's tool or
  thinking line while work runs, never a streaming answer.
- **Rim comet.** While agents work, a small warm light laps the open glance or
  panel rim every 4 s, emerging below the band.
- **Landing dots.** A dot that becomes a result or question pops and sends one
  thin ring; unread dots also do this once at launch.

## Organic island

- **Flares.** Concave pure-black fillets join the silhouette's sides to the top
  edge: 8 points at rest, up to 12 as a tier opens, never more than a third of
  the height. They draw in a 12-point window margin each side, take no clicks,
  and leave geometry, layout and hit testing unchanged.
- **Launch hello.** The island pops out as a drop the camera's width (160
  points without one), hanging 30 points below the band, corners radius +10,
  eyes 1.3× larger in the middle of the part below the camera. `hello` lowers
  and enlarges the eyes with the height; `helloCentre` centres them with the
  width. On a notched Mac the drop grows from the bare physical notch (no
  flares, eyes hidden), forming its flares (`flares`) as it drops; without a
  camera it starts as a bead 45% of its width. It stretches about 20% deeper
  (ζ 0.45, 0.6 s) and spreads 0.2 s later (ζ 0.55, 0.62 s); eyes blink awake
  at 0.9 s; at 1.7 s it spreads to band width, the eyes sliding into the left
  extension, then rises into the band. Each phase settles within 1.4 s. A
  geometry change retargets the drop; hover opens the glance as usual. Dots and
  live activity fade in as it settles. Skipped under reduced motion.
- **Stretch and spread.** On every spring the growing dimension leads and the
  other follows 50 ms behind (40 ms for the panel), settling together: opening
  tiers grow tall and narrow, then the width overshoots slightly. Progress,
  opacity and interactivity follow the height. A springing outline is never
  shorter than both ends, so it cannot bare the camera's edge. Content is laid
  out at final width and clipped. Closing keeps its ease-out. Pin content to the
  window's top, not centred: AppKit rounds fractional frames outward, and
  centring uncovers the top pixel row mid-animation.
- **Pointer pull.** Within 90 points of the resting band, the nearest stretch
  of outline leans toward the pointer, up to 10 points, tapering to nothing at
  the edge so it never passes the pointer. It fades along the outline (24-point
  Gaussian) and to nothing at the top edge, only adds black outside the body,
  follows with a 60 ms ease and a critically damped depth spring (no wobble).
  Opening tiers absorb it. It draws in the window margins (11 points below the
  band), takes no clicks and leaves geometry unchanged; the aura ignores it.
  **Pointer pull** (`notch.pointerPull`, default on); skipped under reduced
  motion.

## Mascot stage

Appearance and update layout are independent settings; all four combinations
work:

- **Notch updates** (`notch.updateStyle`): **Compact** (`compact`) keeps the
  [announcement](#island-tiers) in the resting band; **Popup** (`popup`,
  default) opens the stage below.
- **Companion** (`notch.companionAppearance`): **Eyes** (`eyes`) or **Mascot**
  (`mascot`, default), which adds a character to the stage and full panel. The
  resting band and compact updates always show only the eyes.
- **Mascot** (`notch.mascotCharacter`, shown only with Mascot): **Mote**
  (`mote`, default), **Fold** (`fold`) or **Soot** (`soot`). Unknown values
  fall back to Mote; a character without bundled sprites falls back to the
  eyes. Switching while shown lets the new one emerge in place.

Saved values migrate at launch: `shoulder` becomes Compact; a missing
appearance follows the update style (Compact → Eyes, Popup → Mascot). Both are
then written, so changing one never changes the other after relaunch. Dots,
live activity, glance, toasts, sounds, aura and receipts behave the same in
every combination.

**The mascots.** Three Blender-rendered characters (see
[native build](native-build.md#mascot-assets)) of similar height with blank
faces darker than their bodies. The app draws the **live white eyes onto the
face** from per-frame anchors, so gaze, blinks and every expression carry over,
and the eyes hide when the face turns away. At rest only the eyes show.
Signature moments:

- **Mote — phase through:** drifts up through the stage's bottom edge, tail
  curling around the border.
- **Fold — unfold:** unfolds from a flat paper square around the eyes, hood
  first, then sleeves.
- **Soot — windowsill:** climbs up and hangs on the stage's bottom edge, mittens
  gripping over it, lower body hidden; on Done it hops up.

**Becoming the mascot.** As the panel or stage opens, the body grows around the
eyes (the emerge) while the eyes travel onto the face on the same clock. During
an emerge the eyes keep the size and turn of its last frame; only their centre
follows the body. Closing shrinks the body back toward the eyes. In the panel
the mascot stands in the header's left column across both rows; the title row
starts beside it.

**Acts.** The mascot acts from the eyes' mood: calm (ready, dozing), busy
(thinking, working, writing), a wave then eager wait (needs you, and the
first-launch “Hi, I’m <name>”), a celebration (done), failure settling into
sadness (failed). Entrances wait for the emerge, play once, then cut to their
loop; a newer act cross-fades over 0.22 s; an entrance older than a second does
not replay on reopen. Reduced motion shows each act's first pose without the
emerge.

**Boop.** Once the mascot is mostly out (reveal ≥ 0.5) the pointer boops its
body: an ellipse 60% of the figure frame wide, from 20% below its top to the
feet, cut off below the island edge plus overhang. Before that, and with Eyes,
the boop target is a 28 × 20 point ellipse around the eyes, scaled with them.

**Clips, ledges and overhang.** On the stage a character plays
`stage-<clip>` where rendered, else the base clip; the header always plays base
clips. Handing over to the panel cross-fades the clip set over 0.22 s while the
figure glides to the header. The 150-point stage frame (4 points from the
island's left) puts its **edge line** on the island's bottom edge: the clip's
`ledge` (behind which body and eyes hide), else a standing line 10 points below
the feet. On the stage only, the mascot may draw up to **16 points below the
island** (mittens, a tail), clipped to the silhouette lengthened by that margin
times stage progress; the panel and resting band never overhang. The native
window grows down by the margin only while the stage shows; that strip takes no
hover, clicks, swipes or drops, and the window top, flares, aura and hit regions
are unchanged.

**The stage.** With Popup, a result, question or failure (and the hello) grows
the notch into a 440-point-wide island below the band, top-anchored and
centred like the glance, on the glance's spring, corners radius +14. It uses
the one panel, silhouette and clock (`stage`), never shows while the panel is
open (the toast stands in) or over an open glance (the edge still lights).

- Rows, without a verb row:
  - a header: the acting status icon (14 points, colored), the title (15
    semibold, one line) and, trailing in faint monospaced digits, the runtime
    and how long the turn worked (“Codex · 2:14”);
  - the message (12.5 points, 78% white), up to three lines, two when answers
    or a command follow;
  - for a finished turn with changes, one quiet line such as “4 files +120 −8”
    with the counts in green and red;
  - for an approval, “Wants to run” and its command in a monospaced inset
    field that wraps between any characters for up to three lines and only
    then truncates at the tail, never in the middle; the body grows with it;
  - the answers directly beneath.

  Message, line, field and answers hang after the icon's column.
- Content is kind-aware. Results and failures show the announcement's snapshot
  (see [announcement](#island-tiers)), never live status such as “Thinking…”;
  a question shows the live request, so one answered meanwhile shows **Answer
  sent** (an answered approval keeps “Wants to run” and its snapshotted command
  in the field, the same full command as before the answer; only speech is
  cut to 400 characters).
- The body height is measured from this content and the text width before the
  stage opens, and re-springs if it changes (the next question, a late change
  summary). With Eyes, the eyes stay in the band; the text starts 8 points below
  it with a 20-point inset, and short results leave no empty space. With
  Mascot, the mascot stands at the left, about 150 points tall, the body keeps
  at least 132 points for it, and the text block is centred vertically beside
  it.
- The stage has **no buttons of its own**: clicking outside its answers opens
  the session on the panel spring, the mascot gliding into the header; hovering
  away lets it retract. The opening area shows a pointing hand; answer controls
  keep their cursors (the reply field an I-beam). VoiceOver reads it as a button
  with a Dismiss action.

**Answering on the stage.** A native question or approval shows up to two
lines of question with answers directly beneath, on the same native path and
duplicate protection as glance and card: **Deny** / **Allow once**; a
single-choice question's options (up to four, any length) as wrapped pills; and,
when the runtime allows a written answer, a reply field that sends on Return (a
failed send keeps the text). Each answer row is 26 points with 4 between, and
grows the stage. Clicking the field lets
the non-activating panel take the keyboard without activating the app; the stage
gives it back as it retracts. After answering it shows **Answer sent** and
retracts 1.6 s later, unless the batch's next question takes its place.
Several-choice questions, more than four options and approvals without a
one-time choice show the question only; clicking opens the full card.

**Holds.** The stage retracts after 6.5 / 7.5 / 12 / 7 s (done / failed / needs
you / hello). It stays while hovered or while its reply field is edited, then
retracts 0.3 s after the pointer leaves. Swipe up dismisses, down opens the
session. It retracts over 340 ms and suppresses the hover glance while shown.

## Welcome

First-run setup lives inside the notch, offers detected harnesses and live
appearance previews, and uses neutral wording without a character voice.

- **When.** 3 s after first launch, if `notch.welcomed` is unset and no session
  has messages or a native identity, the panel opens on the welcome. The key is
  set as it opens, so quitting midway does not repeat it; existing users are
  marked welcomed. Settings → **Welcome · Show again** replays it.
- **Where.** A page of the one panel (`PanelPage.welcome(step:)`). The header
  keeps only the eyes or mascot and a **Skip** button (not on the last step);
  New, Settings, Back, the title row and composer are hidden. Each step
  centres a title, a secondary line and its choices a little above the middle;
  the footer has a page indicator, **Back** and **Continue**/**Done** as the
  primary (Return). Steps blur through each other over 0.34 s (fade under
  reduced motion). The step lives in the page, so it survives the panel closing
  for a preview.
- **Agent** (*Choose your agent*): installed harnesses in catalog order, with
  their [logo](#agent-logos) and install location; the default agent if
  found, else the first, is preselected. Choosing sets the default agent and the
  untouched first draft's harness; **Continue** checks the connection, showing
  failures in the panel's error line. With none found: *Install an agent*, setup
  links and **Check again**.
- **Look** (*Pick a companion*): cards for **Eyes**, **Mote**, **Fold** and
  **Soot**, each idling live with its signature. Each card uses its own mascot
  library holding one decoded sheet, so the header mascot is never trimmed.
  Choosing sets Companion and Mascot; the header shows it emerging.
- **Updates** (*How should updates appear?*): **Compact** and **Popup** cards.
  Every press sets Notch updates and plays the Settings preview (“Sample
  update”): the panel closes, then reopens on this step. No sample with Status
  effects off.
- **Dictation** (*Choose how to dictate*), only on Apple silicon, where
  Parakeet runs: **macOS** and **Parakeet** rows in an inset list like the
  agent step's. macOS: built in, one language (the system's or one picked in
  Settings), whose speech model macOS downloads on first use if needed.
  Parakeet: far more accurate, gets technical terms right and detects the
  language spoken (25 European languages), which macOS can't; downloads about
  480 MB once from Hugging Face. Choosing sets **Dictation engine** as
  Settings does, so choosing Parakeet starts its download; Settings' download
  row (progress, **Downloaded**, a failure with **Try again**, **Delete**)
  shows under the list while Parakeet is chosen. macOS stays the default.
- **Start** (*Final touches*): the chosen companion above the Default folder
  and Open at login rows (the Settings controls).
- **Done or Skip** returns the page to the session, closes the panel and plays
  the hello in the chosen style. Open on hover, sounds and haptics stay on by
  default and are not asked.

## Compact panel

A stable structure: session heading, scrollable conversation region, composer.
The notch is a complete place to read the conversation, not a preview. Your
sessions has no composer: the list uses the whole content region and opening
the page focuses search. Drafts, attachments and file drops are unaffected (a
drop opens its session).

- Attachment chips and the bounded multiline editor use internal space; neither
  grows the panel.
- The header has New and a gear that toggles Settings in place. Settings uses
  the full content region without the composer, its destination controls or
  attachment strip, and links to the full-session window. Returning restores
  the composer with draft and attachments. Detail views keep Back.
- The transcript fades over 14 points at both edges, under the header and above
  the composer, in every design and both surfaces, on an eased ramp so a line
  cut by the edge dissolves instead of reading as sliced. Its 14-point inset
  keeps content at rest out of the fade.
- Show the full conversation in true order: a turn's text and tool calls appear
  in the order they began. Text the agent writes between calls is commentary,
  one step smaller and quieter, with no header or Copy. Consecutive calls form
  a run of single-line rows (status icon, name, middle-truncated detail; the
  status word is spoken, not shown) with no card in Refined and Tahoe and log
  lines in Instrument; a finished run outside a fold reads “N tool calls”. In
  Refined and Tahoe a failed call's name takes the failure colour beside its
  icon; Instrument marks it with a red `ERR` tag.
- **Live current-turn cap:** only the newest run shows its latest three calls,
  newest at the bottom, with older calls behind “N earlier tool calls”; new
  calls roll rows upward. Stable tool identities update rows in place. The cap
  limits only the live summary, never history. A footer under the newest
  content reads “Working for 42s”, ticking for the whole turn while text
  streams (“Waiting for your reply…” while the agent waits on you, beside a
  still question mark in the needs-you colour in Refined and Tahoe and a steady
  amber LED in Instrument; never the spinner), followed by
  any delegated agents still working and, during a goal turn, a quiet
  **Goal · turn 3 of 10**.
- **Finished turns** read: your message, a **Worked for 2:14** fold (collapsed
  by default), the answer, then its changes (open for the latest finished turn,
  see [Change summaries](#change-summaries)). The answer is the last text the
  turn wrote; it keeps the full body style and Copy on hover, and ordinary
  replies carry no harness-name header (relayed messages keep their label).
  Beside Copy (always shown in Instrument's log header), and in the answer's
  context menu, **Quote in reply** puts the whole answer as a Markdown block
  quote (`> ` on each line) and a blank line at the caret of this session's
  composer in the same surface, on a line of its own, keeping the draft and
  focusing the composer. SwiftUI offers no way to read a text selection, so
  selected text cannot be quoted on its own. Beside them, **Fork from here**
  (also in the context menu and as an accessibility action) appears where the
  harness can fork at that answer (see [forks](#forks-and-side-chats)). The
  fold holds the commentary and runs in order, indented on a thin leading rule;
  unfolding it stops transcript following. With nothing to fold, the duration
  is a quiet line; a turn saved without its end reads “Worked · N steps”.
  Durations read 8s, 2:14, 1:02:10. A turn the account's usage limit stopped,
  when its harness reports the reset, reads **Limit reached · resets 3:40 PM**
  (the app's time style, a weekday and date when not today) in place of
  “Failed after”, with **Resume at reset** at the end of that line while it is
  the latest turn and nothing is scheduled (see Queue).
- **Context compacted** is a quiet rule-line row where a [Compact](#composer-model-controls)
  finished; when the harness returned a summary, its chevron unfolds it as
  quiet selectable text on the same leading rule as a turn's work.
  **New session** (with its glyph, no chevron) marks where [Start fresh](#composer-model-controls)
  opened a new native session; everything above it stays. **Goal reached**
  (a check in the done colour) ends a [goal](#conversation-usability-and-session-management);
  the agent's summary is the answer's last paragraph right above it.
- A turn that ended before writing any text has no answer: its work stays open
  under its header. A turn's own failure or stop names it, “Failed after 1:03”
  or “Stopped after 12s”, on that header or on the fold above whatever text it
  wrote (a failed delegated child does not, and a send that failed before it
  became a turn never relabels the one before: a turn ended by a quit, a
  disconnect or a Stop the runtime never confirms keeps “Stopped”). A turn
  whose questions above its answer are still open keeps its work unfolded, so
  the card stays in view; it folds once you reply. A steer or wake starts its own
  block; blocks split from a running turn stay open until the turn ends, and a
  block without its own end ends when the next one in its turn begins.
- Persist turn IDs, end times and outcomes with messages and tool metadata so
  blocks stay correct after reconnect or resume.
- Long tool labels truncate with a way to see the full text.
- Streaming updates within the existing region, never resizing the notch.
- **Responsiveness.** Every view of the model is evaluated again when it
  publishes, and the panel stays mounted while the notch is closed, so the
  model publishes only what changed. What the host samples each frame stays
  off it: the eyes read the gaze on their own clock, and the pointer pull
  publishes to the contour alone. The transcript reads the model through one
  value and is evaluated again only when that value changes: another
  session's events, a frame of the notch moving and typing a draft leave it
  as it is. It builds its timeline once per change to the session and redraws
  only the rows whose content changed. What changes without a publication
  (a send in flight, a delegated tree settling, the clock, the disk) reaches
  the open panel, and the full-session window while it is in front, through
  the host's refresh twice a second. Where that does not reach, a view brings
  its own timeline: a delivered file's card and the row that may hold one
  (each second), an age in the glance (each quarter minute, where every step
  of the label falls); the transcript's snapshot also holds how a
  limit-stopped turn's reset reads, which follows the day and the time zone.
- Input and approval requests never rotate out with ordinary activity rows.
- Scrolling up stops following new content until the user returns with
  **Jump to latest** or scrolls to the end. It stops at once, also while text
  streams. Layout never stops it: new rows being measured, tool rows arriving
  and finished groups folding keep a running conversation at its end.
- Each session has its own scroll view, opened at its end (a bottom initial
  offset). Reusing one across sessions, or scrolling a new one down from the
  top, can blank a lazy transcript whose unfolded turns are taller than the view.
- Progress describes observable work, such as “Reading a file”.

## Change summaries

Each coding turn can show a **Changes · N files · +A −D** card directly under
its final answer (below the turn's folded work), in the notch and full-session
window, so a finished turn reads as its answer and its files together. Open, it
lists paths, change kinds and per-file line counts; clicking a file opens its
selectable unified diff below it (green additions, red removals) in a bounded,
independently scrolling viewport. Binary files show a Binary label, not line
counts. An open card lists the first six files (three in the notch, so the
answer and the card's header stay in view above them) and an **N more files**
row that reveals the rest.

The latest finished turn's cards (Changes, Workspace changes, delegated
groups) start open; older turns' start collapsed. A running turn, its steers
and a message still sending (until the runtime confirms it, even once it shows
as working) are not finished, so the turn before them stays the latest until
the new one ends. Turns the companion sent for an agent (a delegation result,
a relayed question, a message from another session) continue the user's own
turn before them: its cards stay open beside theirs, so a delegating turn's
child changes are open when the child's result arrives. Opening or closing a card is remembered per
session and turn until the app quits, shared by the notch and full window; a
turn that stops being the latest keeps that choice, or collapses if untouched.
Opening by default keeps transcript following; the user's own expansion,
reveal or file inspection stops it. The notch never grows; content scrolls.

**Open file/project in VS Code** uses the installed editor, else Cursor, Zed or
Xcode, else asks the user to pick an app. Right-click either action for
**Choose editor…**, which is remembered; the picker uses the above-notch modal
handling. Launch via LaunchServices with file URLs (no shell interpolation) and
collapse the notch after opening. Missing or deleted files stay reviewable in
the saved diff; deleted rows offer opening the project. The editor shows the
current file; the inline diff is the saved turn snapshot.

Codex's native aggregate is labeled **Changes** with an agent-reported note.
Other runtimes, or Codex turns without it, use **Workspace changes**: a Git
snapshot against the turn-start commit, including staged, unstaged and
untracked non-ignored files; its note says it includes pre-existing and
concurrent edits. Snapshots wait for parent and delegated work to settle.
Summaries stay attached to their turns; old conversations are not backfilled.
Empty results and non-Git folders without a native diff add no card. A
[worktree session](#projects) snapshots, and opens files in, its worktree. Read
errors and oversized diffs show an explanation and the editor action, never a
partial total. See the [runtime limits](backend-runtime.md#change-summaries).

**Git actions.** The latest finished turn's open card (Changes or Workspace
changes, in the notch and full window) ends with a quiet row of text buttons
for the session's folder: **Commit…**, **Push** and, once the branch has a
github.com remote and has been pushed, **Open pull request**. The row is
hidden outside Git (a worktree session keeps it while its worktree is removed,
which the first action recreates) and disabled with a caption while the
session, a delegated child, another session working in the same folder or an
unconfirmed send is busy. Every form opens
inline in the card, never as a menu or window:

- **Commit…** lists every staged, unstaged and untracked non-ignored file with
  an include checkbox (all on), a message field, **Cancel**, **Commit & push**
  and **Commit N files**; with no files it says “Nothing to commit.” A blank
  message offers **Write message**: Claude Code drafts the subject without a
  turn, other harnesses fill a draft from the session title; either way the
  changed files follow and the user edits it. A rename whose source was
  recreated and left out is refused with an explanation, since committing the
  rename would take the new file too. A hook or Git failure shows
  Git's output in red and keeps the form.
- **Push** pushes the current branch. The session's own `notch/…` worktree
  branch pushes at once; the default branch, `main`/`master` or any other
  branch first asks inline (“Push main to origin? It is the repository's
  default branch.”). Errors show Git's message.
- **Open pull request** shows the head branch, an editable base (the
  worktree's recorded base, else the remote's default branch), the title (the
  last commit's subject) and a description drafted from the branch's commits.
  Creating it records the link, which then replaces the action as **Pull
  request #N** (opens in the browser) and joins the folder chip's tooltip.
  Without a signed-in GitHub CLI, GitHub's compare page opens in the browser
  instead. Other hosts offer Push only.
- **Watch**, a quiet eye action before a github.com **Pull request #N** link,
  first checks the user's installed `gh` with `gh auth status`; without it the
  card's error line says to install it and run `gh auth login`, and nothing is
  watched. While watching, a filled eye replaces it (help: what is watched;
  click stops), and the session's `pullRequestWatch` survives restart. Every 2
  minutes while the app is open, `gh pr view <url> --json` reads state,
  mergeability, checks, reviews and comments, and `gh api` the newest 100
  inline review comments (which `gh pr view` leaves out); new events become **one**
  short message per poll, one line each with names and links: a check that
  failed (“Check `build` failed on PR #12: <link>. Investigate and fix it.”),
  all checks passing after a reported failure, a review requesting changes, a
  review summary, inline review comments (counted per person) or a PR comment
  from anyone but the PR's author (the session's
  own automation posts as the author), new merge conflicts, or merged/closed,
  which also ends the watch. Comment and review text stays out of the message:
  it is other people's text, and the agent can read it with `gh`. The first
  poll counts existing reviews and comments as seen; a check already failing
  is reported. Check runs (by name, link and start), reviews and comments are
  remembered by ID with the watch, and each message's ID derives from the
  watch's generation (new each time Watch is chosen) and count, so repeated
  polls and restarts never resend and watching again never collides. Messages go through the
  normal send path, waiting in the session's queue while it works, labelled
  **PR watch**. A failed poll never messages the session: it backs off (4, 8,
  16 … up to 30 minutes), turns the eye amber and puts the error in its help.

## File drops

1. A dragged file enters the band; the eyes widen and the panel opens before
   the drop. An inset **tray** under the header lists where the files can go,
   one row each, headed “Attach 2 files to”: the session on screen (marked
   **Current**, a delegated child included), then up to three other sessions
   from Your sessions, most recently active first (never archived,
   auto-archived, snoozed or delegated ones), then **New session** as a dashed
   row naming the harness it would use. A row names its session and harness.
   The conversation stays visible behind a light blur and darkening, with a
   subdued header and crisp eyes. Never separate floating windows.
2. The hovered row gains an accent fill and **Release to attach** (a trackpad
   detent as the file crosses rows). Only the rows accept files; the tray's
   title, padding and corners, the header and margins reject drops while
   keeping the chooser open. Rows meet edge to edge, so there is no dead gap
   between them. The silhouette is unchanged. Rows accept files only after the
   expansion settles at its final size (a spring's overshoot would shift them
   under the pointer), and are hit-tested with the very layout they are drawn
   with; they keep a comfortable height on small screens and the tray never
   grows past the content area. Each row's spoken label names its harness, so
   sessions sharing a title stay apart.
3. On drop the tray dissolves (0.18 s), the file's drag image glides into the
   attach button of the notch composer's session page (as last measured on this
   screen; when the destination shows a question, approval or project trust
   instead, or nothing was measured yet, it vanishes where it was dropped), and
   its chip springs into the field as the transcript gives way (0.36 s). The eyes follow it down and give a quick
   smile. The rows are fixed at drag entry, so a selection change elsewhere
   never redirects the drop. New session creates a fresh draft without
   interrupting work or changing other drafts; another session keeps its draft.
4. The panel pins open on the destination, the conversation shows removable
   attachments and the composer takes focus.
5. The user adds instructions and sends explicitly.

Dropping never deletes or moves the original and never runs a task. Readable
regular files are staged locally; backend attachment RPCs run on send; errors
stay visible and staged files remain for retry. A session deleted or archived
mid-drag takes nothing and never passes the files on to another one. With no
usable session only New session is offered. Multiple files attach together;
duplicates are ignored. Cancelling creates nothing. The conversation stays
mounted under the chooser, and showing it does not acknowledge an obscured
unread result. Subdued background controls get no clicks or accessibility
focus. The file picker and full-session window attach to their composer
directly; a drop on the full-session window lands where it was dropped. Reduce
Motion drops the glide, the spring and the eyes' reaction.

## Delegated agents

One mascot shows the parent's overall state; never a separate panel or mascot
per child. Navigation:

```text
Parent session
  -> Team summary, e.g. “2 working · 1 finished”
    -> Bounded list of delegated agents
      -> Selected agent's status and recent activity
```

Each level replaces the detail region with a clear route back; outer
dimensions stay fixed, and larger teams scroll rather than grow. Name children
by role or task and distinguish running, finished, failed and waiting in text,
not only visually. Child results stay with the parent; final synthesis belongs
to the parent's result. Children started in another harness use the same
navigation; see [Delegation](#delegation).

## Visual identity

Quiet Companion: white eyes on the black notch, graphite surfaces, warm white
text and muted sage actions. The mascot is neutral, not green. Personality comes
from expressions, gaze, blink timing and restrained reactions. Keep the
expanded UI quiet and native; playful effects stay brief, with no constant
bouncing or unsolicited large expansions. The expanded panel has three
[designs](#panel-designs); the compact tiers look the same in all of them.

**Notch body** (`notch.bodyStyle`): **Black**, **Glass** or **Smoked**
(default: a 55% black layer over the glass). Glass and Smoked use an active
`NSVisualEffectView` with `.behindWindow` blending and dark HUD material so the
desktop shows through even in a non-key preview; a SwiftUI glass effect alone is
not a window backdrop, and a glass tint vanishes while non-key, so smoke is a
black layer. Resting is always pure black; glass styles keep the band height
black and fade to glass over the next 80 points. Body controls by design:

- **Refined and Tahoe:** on Black, header buttons and Jump to latest use Liquid
  Glass; on glass bodies, plain white-8% fills (no glass on glass). Refined's
  composer is a solid white-6% field on every body. Tahoe's composer is Apple's
  gray fill under Liquid Glass on Black, translucent on Glass and Smoked; its
  other fills stay translucent except the sent bubble, menus and drop tray.
- **Instrument:** flat hairline keys and inset fields on every body, no Liquid
  Glass; Jump to latest is a solid black key.

The full-session window follows the same Notch body setting immediately,
including controls, sidebar and the area under the title bar, with a uniform
material (no band or 80-point fade) and a clear, non-opaque backing, on every
page and design.

### Full-session window

A sidebar and main pane with no title strip: content runs under transparent
title-bar chrome so the sidebar tint and panel background reach the traffic
lights. The title stays set for Mission Control and the Window menu. Size and
position are remembered (`FullSessionWindow`).

- Every page uses one header: optional back chevron, 19-point title, optional
  one-line subtitle, trailing controls (Conversation / Activity / Team).
  A session's subtitle never contradicts its transcript: the harness and
  “Needs your answer”, “Working for 0:42” (ticking), **Send unconfirmed** or
  **Check native work**; otherwise a connection problem while idle; otherwise
  how the last turn ended (“Worked 2 min ago”, “Failed 1 h ago”, “Stopped just
  now”). “Connects when you send a message.” is left for a session with no
  connection that has not run a turn, and a connected one says so.
- Header, banners, transcript, tabs and composer share one centred column at
  most 820 points wide; Settings, Usage and Scheduled use 620.
- Settings heads its groups in every design (Instrument words three
  differently): Sessions, **Your agents** (the ones set up here), Composer, Work
  (delegation, continuing after limits, other apps), Notch, General and **Add
  another agent**; before any is set up, one **Agents** group lists them all. An
  agent is one row that opens its [page](#an-agents-page): its logo, its name,
  the model its new sessions start with when you chose one, and its state. Only a running
  connection (done colour) and changes waiting for a reconnect (amber) carry a
  dot.
- **What a setting does.** Every setting that is not plain from its name has an
  explanation in everyday words. Resting the pointer on its row for about half a
  second shows it in a small bubble over the page, under the row (above it near
  the page's end); an info mark appears beside the name meanwhile, so a resting
  page carries no marks. VoiceOver speaks it as the row's hint. Elsewhere help
  texts are ordinary tooltips, which the notch panel shows although the app is
  never active.
- Settings opens in the main pane from a **Settings** row at the foot of the
  252-point sidebar, with **Scheduled** above it and **Usage** between them
  when **Show usage** is on.
  Clicking the selected row, Back or a session change returns to the session.
  Choosing a runtime from Settings opens its chooser or its page; Back returns
  to Settings. Opening the window from the notch's Settings footer opens
  Settings.
- Empty Activity and Team say so instead of showing a blank pane.
- **Find.** ⌘F (Edit → Find → Find…) opens a find field under the header while
  a session is shown, switching to Conversation; it uses the session search
  capsule's look in each design. It searches the session's whole transcript,
  case- and diacritic-insensitively: your messages, answers, commentary,
  delegation results and tool calls (name and detail), inside folded “Worked
  for” turns and collapsed tool runs too. A match is a row; the field reads
  “N of M” (“No matches”). A new search selects the newest match; Return or ⌘G
  goes to the next, ⇧Return or ⇧⌘G to the previous, wrapping. The current row
  is outlined (find yellow in Refined and Tahoe, the signal in Instrument) and
  centred, unfolding its turn or tool run and stopping transcript following.
  Escape or Done closes it and following resumes, as Jump to latest does.
  Changing session closes it. The notch panel has no Find: it is nonactivating,
  so the menu commands are enabled only while this window is key.

### Panel designs

`PanelTheme` (`notch.panelTheme`, Settings → **Panel design**, default
Refined) selects one of three designs. `CompanionStyle` tokens dispatch on it,
and views whose anatomy differs switch on it. Switching rebuilds the panel roots
(`panelThemed()`) immediately; page, drafts and sessions survive. The resting
notch, dots, live activity, announcements, aura, rim comet, glance and stage use
`IslandStyle`, which is identical in every design.

- **Refined** (default): 4/8 grid; type scale 20/15/13/12/11; radii
  6/10/14/18; `well` cards and a `raised` bubble. Status colors match the
  island dots (working orange, needs-you amber, done green, failed red); sage
  only for the primary action. A faint bloom around the open eyes. The composer
  is one field with an inner bar (see [composer model controls](#composer-model-controls),
  as in every design); user messages are right-aligned bubbles; approvals,
  questions and project trust are amber-rimmed cards; copy on hover or focus;
  scroll edges fade.
- **Tahoe:** Apple-native. Dark-Aqua label opacities, gray fills,
  `Color.accentColor` for the primary action, switches and selection, system
  status colors. Lit disc header controls; capsule buttons with a lit glass
  edge; Settings, setup, projects and delegated work as grouped lists with
  colored icon tiles; menu-style choosers. The composer is a rounded field
  (18-point radius) with its bar inside.
- **Instrument:** monochrome with one international-orange signal (`#FF5A1F`)
  that means live work (the working lamp, timer and log line) and focus (the
  prompt chevron and caret), nothing else. Other statuses use the island's
  colors: done green, needs-you amber (questions, approvals, project trust,
  setup, **Limit reached** and full meters), failures and errors red. The
  primary action (Send, Stop, Implement, Reply, Save) is a lit white key.
  Tracked uppercase SF Mono only for section headers (rule labels, project
  headers, the Changes title, a code block's language), tool log lines and
  status lamps' labels; buttons, chips, segmented controls and metadata use
  sentence-case SF (**Set up**, **Archived**, **Copy**, “2 files”, “Hermes ·
  now”, “You”), and counts are never zero-padded. One decorative motif: the
  ruled scale under the header with the viewfinder brackets around the open
  eyes (no dot grid, crop marks or row numbers). Hairlines, 3–4-point radii,
  LED lamps, tool calls as log lines, code line numbers, segmented meters, a
  diffstat, square switches and a fader slider. Pinned banners (connection,
  errors, deferred work, a delegated task needing attention) sit on an opaque
  panel-colored strip with a hairline under it. The composer is an inset
  readout: a prompt chevron on the first line and the bar along its bottom
  edge.

### Agent logos

Where the user picks an agent (the agent chooser, including Settings' default
agent, the welcome's agent step and a draft's harness button and menu) each row shows the
agent's official mark at about 16 points (14 in Instrument's harness menu)
just before its name. The mark keeps its own colours in every design: never
tinted, desaturated, cropped or stretched; an optical scale offsets padding
built into a file (Codex's Blossom, Antigravity). It never replaces the name,
and VoiceOver reads only the name. Menus are wide enough that the longest name,
DeepSeek Harness, shows in full beside its mark and the selection mark. A
runtime without a bundled mark shows its name alone. Logos stay out of the island, session rows, the composer bar's
labels, the app icon and marketing assets. Sources and owners:
[third-party marks](third-party-marks.md).

## Controls and window behavior

Use the shared controls in `NotchControls.swift`, which draw each control in
the current design. Reserve the accent (sage, system accent, or Instrument's
lit white key) for the primary action (Send/Stop, Reply, Allow once, Save). Every
control has hover and press feedback. The gear toggles Settings directly;
**Open full session** lives in the Settings footer. Offline state appears in the
top banner and Settings, not in the composer.

Use inline choosers inside the fixed panel, with plain monochrome buttons and
no native menu tracking.

- A new draft's empty conversation holds only its harness and folder
  buttons, side by side in its middle (no greeting or hints; with no harness
  ready, “Connect a harness to get started.” above them). The harness button
  (its [logo](#agent-logos), name and a chevron) opens a compact overlay
  over itself from its leading edge, as a native pop-up menu opens (so it stays
  inside the narrowest panel beside a long folder name), of harnesses (each its
  logo and name) whose current profile passed a Settings
  connection check. Readiness survives restart; profile or installation
  changes and failed connections require a new check. With none ready, link
  to Settings and keep drafts and files editable with Send disabled. The
  detailed chooser stays in Settings for the default agent. Connection timing:
  [runtime contract](backend-runtime.md#multi-harness-contract).
- When the draft's folder is in a Git repository with a commit, a third
  button follows them: the **workspace** choice, **Local** (default, the
  folder itself) or **Worktree · <base>**. Its overlay opens from its trailing
  edge with **Local** and **New worktree**; choosing New worktree keeps it open
  on a **Base branch** section: a **Search branches…** field over the local
  and remote-tracking branches (`origin/HEAD` left out), the repository's
  current branch first, marked “current”, and chosen by default. Choosing a
  branch or Local closes it. OpenClaw drafts (their agent's workspace) and
  folders outside Git offer no choice; changing the folder or choosing OpenClaw
  returns the draft to Local. On the first send the companion creates the
  worktree (see [projects](#projects)); if Git refuses, the draft, files and
  choice stay, the error shows and nothing is sent.
- The Archived chip toggles; choosing it again returns to the active list. Row
  ellipses expand actions inline; right-click keeps the native menu.

`CompanionPanel` stays nonactivating and above the menu bar: set `.statusBar`
after `isFloatingPanel`, which resets the level (a lower level routes top-band
clicks to the menu bar and triggers outside-click dismissal). Header control
clicks pin an existing hover preview.

Pickers and alerts the notch opens run modally one level above it. `runModal`
drops a panel to the modal-panel level beneath the notch, so a common-mode
timer keeps it raised until the modal session ends. Outside clicks never
dismiss the notch while a modal is up. Anything opened in another app (file,
folder, link) collapses the notch so it is not hidden beneath it.

Background cursors need `HoverCursor` and the window-server
`SetsCursorInBackground` connection property; ordinary cursor setting is
ignored for a background app. Use its pointing-hand/I-beam regions and give new
pressable views `pressableCursor()` (shared button styles already do).

## Conversation usability and session management

Icon controls have subtle hover feedback; session rows visibly and accessibly
identify selection.

- **Composer.** Grows from one to four lines, then scrolls. Return or
  Command–Return sends when idle; Shift–Return inserts a newline; marked
  input-method text is never submitted. While working, Return steers where the
  native interface supports it and Command–Return queues a follow-up. The hint
  reads `↩ to steer, ⌘↩ to queue for later` and stays inside the field below
  typed text. Queue-only harnesses, Hermes image input, or a parent waiting only
  on children show a queue-only hint; Return then keeps the draft and explains
  Command–Return, never silently substituting interruption or queuing.
  [Runtime compatibility](backend-runtime.md#composer-steering-and-queuing)
  decides the hint in both surfaces and all designs. While working, Send is
  Stop; a typed draft turns it into the key for what Return does, by the same
  rule as the hint: **Steer message** (↩) or **Queue message** (⌘↩ only) in its
  symbol, help and VoiceOver label, with a quiet Stop beside it.
- **Paste.** ⌘V in either surface's composer stages what text can't hold as an
  ordinary attachment, its chip springing in like a dropped file's; nothing is
  sent. Files copied in Finder attach as a [drop](#file-drops) does, originals
  untouched. A picture on the pasteboard (a ⌃⇧⌘4 screenshot, an image copied
  from a browser or Preview) goes into [SnapShot's](#snapshot) private folder as
  `Pasted image.png`, only for harnesses that accept images; elsewhere nothing
  is staged and the error line says the harness doesn't accept images. Text of
  32 KiB or more becomes `Pasted text.txt` in the same folder. Removing a staged
  paste before sending deletes its file; a sent one stays. Shorter text types as
  before, and text wins when the pasteboard also holds a picture (rich text from
  a document). ⌘⇧V (**Paste as Plain Text**) always types the pasteboard's
  text, however long.
- **Prompt recall.** In an empty composer without marked input-method text, ↑
  replaces the draft with this session's previous prompt (your own messages,
  text only); again goes further back and stops at the oldest. ↓ goes forward and
  finally back to empty. In an unedited prompt of several lines (wrapped ones
  included) the arrows move between its lines first. Once the recalled text is
  edited, the arrows move the caret
  again. Recall never touches attachments, the queue or other sessions' drafts;
  Option–↑ still edits the newest queued message.
- **Completions.** One inline list, anchored above the composer field over the
  transcript (inside the fixed panel, never resizing it; no native menu or
  extra window), in the notch and the full-session window. It uses the
  design's popover surface (Refined's card, Tahoe's menu with an accent
  selection, Instrument's black plate with the white cursor bar and mono
  names); about six rows show, then it scrolls. Each row is a name and a
  one-line description, truncated. Typing filters it. While it is open it owns
  ↑ and ↓ (prompt recall applies only when it is closed); Return or Tab chooses
  (Return never sends, ⌘↩ and ⌘⇧↩ included; ⇧↩ alone still inserts a newline); Escape closes
  it and keeps the text, and it stays closed for that word. A click chooses a
  row. Marked input-method text never opens or chooses. VoiceOver hears the
  number of rows and the selected row when it opens, and each row ↑/↓ selects.
  - **`/` commands and skills.** `/` as the draft's first character lists the
    session harness's own commands and skills as the harness reports them
    ([support by harness](backend-runtime.md#composer-commands-and-file-mentions));
    a harness that reports none shows no list. Matches on the name rank by
    prefix, then inside the name, then letters in order. Choosing writes
    `/name ` over the typed word; a harness's argument hint follows and is
    selected, so typing replaces it. The user sends normally. A draft uses the
    list its harness last reported in the same profile and folder until its
    own session reports one.
  - **`@` file mentions.** `@` starting a word lists files in the session's
    folder (its worktree for a worktree session); a session without a folder,
    or a folder the app can't read (an OpenClaw agent workspace), shows
    nothing. Filtering is fuzzy on the relative path: a match in the file's own
    name ranks first, then a match in its path, then letters in order, shorter
    paths first; at most 50 rows. A row shows the file name and its folder.
    Choosing writes `@relative/path ` as text, a reference the agent reads with
    its own tools, not an attachment; a path with whitespace is written
    `@"relative/path"`, the quoted form Claude Code reads; choosing inside one
    replaces it through its closing quote.
- **Queue.** Queued messages appear above the field in order, three visible
  rows then scrolling; hover shows the full text and file names. Each row
  offers **Steer now** while the running turn can be steered (the steering path
  and its protections; a refusal returns it to its place in the queue, never
  over the draft), **Edit** (its text and files move back into the composer and
  out of the queue; disabled with “Send or clear your draft first” unless the
  draft and files are empty) and Cancel. In an empty composer Option–↑ edits
  the newest queued message and Command–Shift–Return steers the oldest; the
  caret lands after the restored text. Text
  and attachments are saved before the composer clears, and before an edit
  leaves the queue. Queues wait for parent
  and child work. Stop, a failed turn, a disconnected frontend or restart pauses
  them until **Resume queued messages**. A refused queued send keeps its one
  saved copy and pauses the rest. Unconfirmed sends keep **Check last send**
  protection. A normal idle send works while the queue is paused, while a
  Resume at reset waits and after an automated message failed.
  **Resume at reset** queues one “Continue where you left off.” that is not
  sent before the reset. Its row reads **Resumes at 3:40 PM** with **Send
  now** and Cancel (no Edit or Steer; Option–↑ and Command–Shift–Return skip
  it). It waits for parent and child work like any queued message, is never
  paused by Stop, a failure, a disconnect or a restart, and is sent only while
  the app runs (at launch when it came due meanwhile). Until then it does not
  hold Quit. It is dropped, unsent, once any other message reaches the session
  (yours, a wake, another session's, or one found in native history when the
  session reopens), Stop is pressed, or Start fresh opens a new native session;
  a session reopened without complete native history (Claude Code, Pi) drops it
  with a notice rather than guess. A send that fails is not retried. Settings → **Continue after a
  usage limit** (off by default) schedules it for every limit-stopped turn.
  The limit's own notice (Claude Code, Codex) leaves once a turn starts again in
  the session it stopped, whether by a resume, **Continue** or a wake. It stays
  when that send fails (a failed resume puts its reason there instead) and when
  another session's turn starts.
- **Continue.** The line of the latest turn that was stopped, failed or lost its
  connection offers **Continue**, which sends “Continue where you left off.” as
  one ordinary message and leaves the draft alone. Nothing sends it on its own.
  It is absent while the session works, a send is unconfirmed, a message is
  queued or a goal is set (it has its own Resume), for Legacy Hermes, and where
  a known reset offers Resume at reset instead. A send the harness refused
  returns to the composer, so it leaves no turn to continue.
- **Goals.** The first goal message is a card labelled **Goal** holding only the
  goal; each follow-up is a quiet rule line, **Continuing toward the goal**. What
  the companion adds for the agent (its instructions, and `GOAL COMPLETE` in the
  answer that completed the goal) is never shown, copied, quoted or found by a
  search; the saved history keeps it. Goal messages never
  appear among the queued rows above the field. A goal continues after each
  finished turn until the answer ends with `GOAL COMPLETE` (a Goal reached
  row), and pauses on Stop, a failed turn, a usage limit (Resume at reset may
  continue it), a disconnect, its cap (“Goal paused after 10 turns”) or a quit;
  an open question waits for your reply, and your own messages leave it running
  ([Goal control](#composer-model-controls),
  [runtime contract](backend-runtime.md#goals)).
- **Plan ready.** When a turn finishes in Plan, the composer field gains a
  slim first row on its own surface, above a hairline: **Plan ·** and the
  plan's name, the first heading of the turn's last answer (as plain text,
  without a leading “Plan:” or “Plan – ”; a hyphen counts only with a space
  after it, so “Plan-B rollout” keeps its name), or **Plan ready** when it has none; then **Keep
  planning** as quiet text and **Implement** as its one action (Refined's
  neutral pill, so sage stays with Send; the accent key in Tahoe; the lit
  white key, like Send, in Instrument). It is never a separate band or tint. Implement
  returns to the permission mode used before Plan was chosen (Default
  permissions when there was none) and sends “Implement the plan.” through the
  normal send path, leaving the draft alone; when nothing could start it stays
  in Plan and the row returns. Keep planning hides it for that turn, across
  restarts. It is not shown while busy, after a failure or Stop, for a turn
  that ran before Plan was chosen (switching away from Plan and back keeps
  a plan whose turn ran in Plan), or once that turn's native plan approval
  (Claude `ExitPlanMode`, Cursor `create_plan`) was answered, allowed or
  denied. The island tiers are unchanged.
- **Sending.** After validation, text and files leave the composer immediately
  while setup continues. The message enters the transcript with an 8-point
  upward arrival and fade over 180 ms (immediate under Reduce Motion), with a
  “Sending…” label during setup; its identity is kept when native submission
  starts so it is never inserted twice. Animate only the transcript insertion,
  not the editor clearing. Definitive failure restores the original text ahead
  of any newer draft (separated by a blank line) and its files. Uncertain
  delivery keeps the message and **Check last send** instead of a duplicate
  retry.
- **Rendering.** Assistant and delegated results render headings, lists,
  quotes, rules, fenced code and GitHub-style pipe tables; code scrolls
  horizontally with its own Copy. A table needs a header row and a delimiter
  row with the same number of cells, both with a pipe (`:` sets a column's
  alignment, `\|` is a literal pipe); short rows are padded and extra cells
  dropped, and anything else stays a paragraph. Cells take inline formatting at
  the body size; the header is semibold over the design's hairline (Refined's
  hairline, Tahoe's separator, Instrument's strong rule), with fainter rules
  between rows. A cell wraps past 260 points, and a table wider than the column
  scrolls horizontally inside it, like code, never widening the panel. User
  messages stay literal.
- **Destination.** On secondary pages with a composer (not Settings, Your
  sessions, runtime setup/chooser or Welcome), it names the selected parent
  session. A draft chooses its folder in its empty conversation until its
  native session exists (OpenClaw drafts keep their agent's workspace); a
  started session's folder sits in the composer's bar and opens in Finder. Settings labels the separate default “Default folder
  for new sessions.”
- **Session browsers.** Both share search, rename, archive/restore and one
  **Archived** chip inside the search capsule in every state, typing included.
  With Archived on, the title reads **Archived** and Back (the notch header's
  chevron; a chevron before the sidebar title) returns to the active list; the
  Snoozed page works the same way. The Needs you and Unread filters remain in
  the model, not the interface.
  - The default list shows only active sessions: working, needs you, unread
    result or failure, unconfirmed send, a draft with text or files, the
    selection, and read idle sessions not yet auto-archived, never a snoozed
    one. It ends with quiet **Snoozed · N** and **Archived · N** rows (each
    only while it has sessions); with nothing active it reads “All caught up”
    above them. Empty states start at the rows' content inset.
  - **Auto-archive** is derived, never a flag. A top-level session that is
    read, idle, not submitting, with no pending or queued send and an empty
    draft, lists under Archived once the later of its last activity and
    `lastSeenAt` is older than Settings → **Archive read sessions after**
    (`sessions.autoArchiveAfter`: 1 hour, 12 hours (default), 3 days, Never;
    1h, 12h, 3d where the 252-point sidebar is too narrow for the words).
    The selection and pinned sessions never auto-archive; `lastSeenAt` is set
    when a session is opened, read, restored, unpinned or stops being the selection. The list re-evaluates every minute. Sending,
    opening or Restore brings it back.
  - **Remove worktrees** (`sessions.removeWorktrees`, below it in Settings):
    **When the session is archived** (default; by hand or auto-archive),
    **After 7 days inactive** (the later of last activity and `lastSeenAt`;
    never the selection) or **Never**, reading **Archived**, **7 days** and
    **Never** where the row has no room for the full names (which VoiceOver
    reads). It applies only to worktrees the app created, for
    [worktree sessions](#projects) and isolated delegated children (which
    follow their top-level parent), and only while that whole tree is idle.
    A worktree with uncommitted changes, a detached checkout or one another
    session works in is kept, shown as kept and retried an hour later; an
    unmerged branch is kept
    ([runtime contract](backend-runtime.md#delegation)).
  - Archived lists manual and auto-archived sessions by project; archived
    attention and unread results keep their dots. A search query covers every
    top-level session, titles and conversations, archived ones marked with
    the archive box and snoozed ones with the moon.
  - **Snooze** (`snoozedUntil`) hides a top-level session until a time: 1 hour,
    3 hours, Tomorrow (9:00) or Next week (Monday 9:00) on the user's calendar
    (`Calendar.app`); **Until limit resets**, only while the session's harness
    reports a reached [usage](#usage) window whose reset is known and still
    ahead (the latest such reset when several are reached; any reached window
    without a reset time hides it); or **Custom…**, an inline date-and-time
    picker in the same row area (`Calendar.app`, `Locale.app`) that accepts
    future times only and starts at the first whole hour at least an hour away.
    The right-click menu's Custom… opens that row's picker. It is not offered on archived or auto-archived sessions
    or while a question waits for an answer; archiving clears it. The Snoozed
    page lists snoozed sessions by project, each counting down to its wake
    (`45m`, `3h`, `2d`, rounded to the nearest unit) in place of the age; a
    running turn keeps its timer. A snoozed row offers **Wake now**.
  - A session wakes when its time passes (a timer while running, and at
    launch for anything already due), or early when a new question, approval
    or failure arrives, including one that launch restores (an unconfirmed
    send, unverified native work); a completion does not wake it. Waking clears
    `snoozedUntil` and the read receipt, so it returns unread and needs a read
    before it can auto-archive again, unless its conversation is on screen;
    a session without a result restarts its auto-archive clock instead.
    Sending, steering or queueing from its composer also ends the snooze, and New session never
    reuses a snoozed draft. While snoozed, its completion makes no sound or announcement, its
    unread result stays out of the dots, glance and unread counts, and it
    never auto-archives. Its work, busy tracking, quit protection, receipts,
    queued messages and delegated children are unchanged.
  - Rows are about 34 points: status glyph (spinning arc, pulsing
    question, green check or red mark while unread; a quiet mark for a read
    failure; Instrument uses its lamps), title (dimmed once read), the runtime
    (notch only; a quiet **Plan ready** instead while a plan waits unread) and
    a compact age, or the ticking turn timer while working.
    Every row keeps one line, in the notch and the full-session sidebar, so
    rows share a height; a long title truncates at its end.
    The title and latest message are the tooltip and part of the accessibility label.
    Hover, focus or open swaps the age for the ellipsis, which expands Rename,
    Pin or Unpin, Mark as unread, Snooze or Wake now, Archive or Restore (which
    also recreates a removed [worktree](#projects), showing Git's error if it
    cannot), and Continue in Hermes… (legacy only) inline, wrapping onto further rows in the
    sidebar rather than truncating; the right-click menu has the same actions.
    Snooze swaps those actions for its choices and Cancel (wrapping the same
    way); the right-click menu shows them as a submenu.
  - **Pin** (`isPinned`) is offered on top-level sessions that are not archived
    or auto-archived. The default list (no search) shows pinned sessions in a
    **Pinned** group (pin glyph, count, no **+**) above the project groups, in
    the stable order; search, Snoozed and Archived group them by project. A
    pinned session never auto-archives; its dot, unread state and attention are
    unchanged. Archiving unpins; snoozing hides it until it wakes, still pinned.
  - **Mark as unread** is offered on a read, idle, unsnoozed top-level session
    whose last turn has a result (finished or failed); waking already returns a
    snoozed one unread. It clears the read receipt, so the
    row, dots, glance and counts show it unread and it cannot auto-archive;
    opening it reads it again, by the usual read-receipt rules.
  - **Undo.** Archive, Snooze and Unpin from either browser show one quiet
    toast at the bottom of the list (“Archived <title> · Undo”) for 5 seconds;
    a newer one replaces it. Undo, or ⌘Z while it shows, puts back exactly the
    archive, pin and snooze state that action changed (Restore, clear the
    snooze, pin again), and does nothing if the session has moved since (woken,
    restored, sent to). It fades without its offset under Reduce Motion.
    Automatic changes (auto-archive, waking) and Pin, Wake now, Restore and
    Mark as unread show no toast.
  - Order keeps the stable order used by the dots. Archiving keeps history,
    drafts, selection and receipts; active work cannot be archived. Sending
    restores an archived session.
- **Questions.** A pending question replaces the composer. Choices stay unsent
  until Reply. Free-text alternatives, progress, per-question state and
  duplicate protection are shared across windows; failed submissions keep the
  answer. Refined and Tahoe size the card to its question up to a cap;
  Instrument keeps a fixed card. While its question area has more below the
  edge, **More ⌄** at the end of the action row scrolls to the rest (no edge
  fade, which would dim a whole visible choice), and the scroller flashes when
  the card appears, so a choice past the edge is never hidden without a cue.
- **Failed delegated work** gives its parent red attention and a Review action.
  Child turn ownership keeps old failures from changing a later turn's outcome.
- **Quit and Reconnect** check all app-owned work, including submissions,
  children, and [scheduled runs](#scheduled-tasks) and PR watch messages
  waiting to be sent. When busy, a dialog offers When Work Finishes, Stop and
  Quit/Reconnect, or Cancel. Deferred operations can be cancelled in the panel
  or menu; an interruption acknowledgement is not completion.

## Projects

A project is a working folder. Both session browsers group visible sessions
under a header with a folder glyph, the folder's name (full path on hover) and
its row count, keeping stable order for groups and rows. A draft without its
own folder belongs to the default folder. Search, Archived, archive and
indicators are unchanged; a group shows only while it has visible rows, so a
folder whose sessions are all archived leaves the default list.

- Each project header's **+** starts a draft there. **New project** (the
  sessions title row in the notch; beside **+** in the full-session sidebar)
  picks a folder and starts its first draft.
- There is no project store: a project exists while it has visible sessions.
  Moving a draft to another folder moves it to that project.
- The global **+** uses the default folder. OpenClaw drafts group under their
  agent's workspace.
- A **worktree session** (New worktree in a draft) runs in a new
  `notch/<name>` worktree under the app's Worktrees folder, in the subfolder
  matching the chosen one, and stays grouped under the folder it branched
  from. Its folder chip in the composer's bar shows a branch mark and the
  branch name, and its tooltip names the branch, project and checkout path,
  plus cleanup's outcome: **Removed** (sending or Restore recreates it from
  its branch) or **Kept** and why (uncommitted changes, retried later). A
  started worktree session's folder cannot change. A session with a pull
  request (see [Git actions](#change-summaries)) adds its link to the folder
  chip's tooltip. Cleanup:
  [runtime contract](backend-runtime.md#delegation).

## Agent questions and delivered files

- **Blocking questions** (Hermes `clarify`, Claude Code `AskUserQuestion`,
  Codex `requestUserInput`, Pi `notch_ask_user`/extension dialogs, OpenCode
  questions/forms, Antigravity `ask_question`) use the card that replaces the
  composer. A native question header joins the runtime name in the title; option
  descriptions sit under their options. Pi's written-answer choice opens an input
  dialog in the same card. OpenCode replies keep native option values and
  multiple selections. Antigravity questions offer one choice from their options
  and no written answer.
- **Non-blocking questions** (Codex `request_user_input_async`) arrive with the
  answer that asked them and do not hold the turn. They render as a card under
  that message (options plus an always-allowed written answer). Reply sends one
  ordinary message (one answer alone; several as question/answer pairs) without
  touching the composer's draft or files, and waits while the session works or a
  send is unconfirmed. The card stays answerable while the agent writes or runs
  more in that turn, and its turn's work stays unfolded while it is open; once
  a later message of yours follows, it is read-only. A delegation result, a
  delegated question or a message from another session does not close it. The
  composer and Stop stay available. Question-only messages survive restart with
  their card.
- **Approvals** describe a Claude Code tool in its own terms (command and
  description, file, URL, search, or plan); other tools show readable JSON.
  Where the harness's native deny reply carries a message to the agent (Claude
  Code tool permissions, OpenCode permissions; the adapter marks the request
  `deny_reason`), the card adds a one-line **Reason (optional)** field above its
  buttons. Deny sends the trimmed reason inside that native reply, never as a
  chat message; Return in the field denies once it has text. An empty reason
  sends exactly the plain deny. Other approvals (Codex, ACP, Hermes, OpenClaw)
  have no such channel and keep the card unchanged, and the glance's quick Deny
  never carries a reason.
- **Delivered files.** `MEDIA:/absolute/path` (also quoted, emphasized,
  home-relative or with spaces, resolved against disk) and Markdown images of
  local files leave the text and appear below it: images as off-main-thread
  previews (at most 220 points tall, click to open), other files as cards with
  Open and Show in Finder, or “File not found.” Examples in code blocks stay
  text. Remote images become links; the transcript never loads remote content.
  Codex-generated images appear the same way. Links to local files, including
  Codex `path:line` and session-relative paths, open the file.

## Composer model controls

The composer is **one field in every design**: a ready plan's row,
attachments and the editor on top, and one bar along its bottom edge:
`[+] [SnapShot] [harness · folder (started sessions) · session (secondary
pages)] … [mic] [Send/Stop]`; a draft typed while the session works brings a
separate Stop before the microphone. A new draft's harness and folder choosers sit in its
empty conversation instead (see [controls](#controls-and-window-behavior)). A
started session keeps a plain harness label in Refined and Instrument, whose
placeholder hides behind a draft or the busy hint; Tahoe drops it (the
placeholder “Ask Codex…” and the editor's spoken label name the harness), and
Legacy Hermes keeps its label everywhere. The folder chip stops at 150 points
on one line. When the bar is tight the session name truncates first, then the
harness label, **Continue in Hermes…** and the folder chip share what is left,
truncating rather than pushing the field past the panel's margins, and
**Restore archived session** keeps only its icon. Send keeps its size.

Session settings sit in a quiet 22-point row **under the field**, as plain
secondary-color text buttons: the permission mode at the left, then the model
with its reasoning effort and the context gauge at the right. The row shows on
the session page (compact) or always (full window) when at least one of them
is on; each is optional (model and context on by default, permission modes
off). It takes its height from the transcript, not the panel. When the row is
tight the model's effort drops first, then a model name longer than a dozen
characters truncates, down to about a dozen (a shorter name and **Runtime
default** stay whole); the permission mode shows only its glyph when even that
is not enough (its name stays in help and VoiceOver). The gauge keeps its size.

The model label shows the runtime's display name for the selected, reported or
default model (the ID only when unnamed; **Runtime default** when none is
known), no “Next:” prefix, then the effort when the model has efforts (`xhigh`
reads **Extra high**) one step quieter than the name, no chevron. Claude Code's
Ultracode, chosen or the profile's own, follows as **· Ultracode** in lavender
and drops with the effort. A long name truncates within the row; it
never collapses to a lone “…”.

The model picker is a bounded overlay rising from the row with an inset **Search
models…** field, refresh and Close. Search filters by name, ID or provider
without changing selection. A catalog with several providers lists each one's
models under its name, and the list opens at the model in use. Choosing a model with efforts keeps the picker open for
**Reasoning effort**; the section is omitted when unsupported. Below the effort
chips, a model that offers Ultracode adds a lavender **Ultracode** row with a
switch; it keeps its state across efforts and models that offer it, and **Use
runtime default** returns to the profile's own. No footer hints.
Loading, errors and empty results stay visible. Choices apply on Send and are
disabled during parent/child work or unresolved sends. Changing session or
runtime, or collapsing, dismisses it. Model, permission and context overlays
open upward from their control in the row under the field, over the field and
the editor (the model picker and context bubble from its trailing edge, the
permission chooser from its leading edge). The context gauge stays as it is (a ring, Instrument's
segment meter). Its bubble has a fixed 264-point width, so it never jumps
between states: a **Context** section label with Close, the percentage
(unclamped, `≈` for estimates) with `42k / 200k` at the right and a
[usage bar](#usage); a report without a window heads with what is known
(`42k used`) and has no bar, and `—` stands only before the first report. A
caption follows (**Estimate**, **Window not
reported**, **Over the reported window**, then **Updated** and the report time;
**No report yet** before the first report). A row of quiet text buttons ends the
section:

- **Compact** (only for harnesses whose native compaction the app drives:
  Codex, Claude Code, Pi, shared Hermes; [runtime contract](backend-runtime.md#models-and-context-usage))
  runs the harness's own compaction, reading **Compacting…** with a spinner
  until it returns, then adds a [Context compacted](#compact-panel) row. The gauge
  refreshes from the harness's next report.
- **Start fresh** (every harness except Legacy Hermes; not for delegated
  children) asks first, then closes the bubble: the next message opens a new
  native session for this conversation with the same harness, profile, folder,
  model and permission choices and an empty context, under a **New session**
  row. Earlier delegated children stay in the team.

Both are disabled (help says why) before the first message, while the session,
a child, a question or approval, a compaction or an unconfirmed send is in
flight. A send during a compaction is refused with “Wait for compaction to
finish, then send.” Hover, accessibility and dismissal
are unchanged. Opening one chooser closes the other; neither shifts the
composer or transcript.

**Goal** sits after the permission mode in the same row for a top-level
session of a supported harness (not Legacy Hermes, delegated children or side
chats), so the row shows on the session page whenever Goal is offered. It reads
**Goal**, **Goal · 3 of 10** (turns sent of those allowed) while
one is active, and **Goal · Paused**; only a scope glyph stays when the row
is tight. No harness's native goal is driven
([runtime contract](backend-runtime.md#goals)). It opens a
bounded overlay from the row's leading edge, like the permission chooser.
Without a goal it is **Set a goal**, one line saying what a goal does, a field
(three to six lines, with an example) that takes the keyboard, **Stop after**
with a minus, the turns (default 10, 1–50) and a plus, and **Start**, which
closes it and sends the first Goal message (after the
current turn when one is running). With a goal it shows the goal, a thin bar of
the turns used over “Turn 3 of 10” and, when paused, why (amber at the limit or
a usage limit), then **Pause** or
**Resume** (**Continue for 10 more** at the limit), **Edit** (the same form with
Save and Cancel; the next follow-up states the new goal) and a quiet
**Remove**. Opening it closes the other overlays, and it dismisses like them.

Clicking outside the runtime picker, model picker or context bubble dismisses
it in both surfaces, including clicks in another window or app, and the click
still reaches its target. Inside clicks act normally: choosing a runtime closes
its picker; model search, selection and effort keep theirs open. Triggers
toggle on click. Closing removes the click monitoring.

## An agent's page

Settings → an agent, **Set up** in the agent chooser and the offline banner open
one page per agent, titled with its name and the same in all three designs:

- **State.** A card with its logo, one line of state, one line on what to do and
  one or two buttons: **Connected**, **Ready** (starts when you send a message),
  **Reconnect to use your changes**, **Found on this Mac** (sign in with the agent itself,
  then **Connect**), **Not installed** (**How to install** opens its own guide) or
  **Could not connect** with the reason in amber.
- **New sessions start with** (agents with a model chooser, once set up):
  **Model**, a menu with the agent's own default first and each provider's models
  in a submenu when there are several, and **Reasoning effort** when the model
  offers efforts (**Automatic** leaves it to the agent). Opening the page reads the models,
  which starts the agent's connection. The choice applies to new
  sessions, scheduled ones and children delegated to this agent by another one.
  Drafts nothing was sent in follow a later change, unless you picked a model in
  them, the same one or **Use runtime default** included. Each session can
  still switch. It is kept per profile in the app's preferences and never written to the
  agent's configuration. A model the agent no longer offers is named in amber.
  Whether a session gets it depends on that session's own project: where the
  project does not offer it, the session uses the agent's own default, and an effort it
  lacks becomes **Automatic**.
- **Agent** (OpenClaw only): its configured agents.
- **Installation and profile** is folded: the installation and profile folder
  with **Choose…** and **Automatic**, the reason when nothing was found, the
  agent's notes and its setup guide. It opens by itself when a location you chose
  no longer works.

## Permission modes

An optional control (the mode's name, or only its glyph in a tight row) at the left of the row under the
composer's field sets how much the agent may do unasked in this conversation: **Default
permissions** (the harness's own settings), **Ask**, **Auto-edit**, **Auto**
(Claude Code only), **Plan**, **Full access**. Off by default behind **Show permission modes**; shown only
for harnesses that map at least one mode, listing only those
([runtime mappings](backend-runtime.md#permission-modes)).

- The chooser is a bounded overlay like the model picker, one row per mode with
  its name, a short description and a checkmark, and no glyphs; only **Full
  access** is tinted (amber). Choosing one closes it. Opening it closes the model picker and
  context bubble; outside clicks, a session change, the session getting busy
  or collapse dismiss it.
- The choice is saved with the conversation and applies to the next message.
  It is disabled while the session, a child or an unresolved send is busy.
  Default permissions removes the override.
- When the harness reports its own mode (`profile_permission_mode`; Claude Code
  only for now: the mode the process opened in, or the one Default last
  restored), Default permissions names it: the control reads
  **Default · Full access**, and the chooser's **Default** row reads
  “Uses Claude Code's own settings: Full access”. Otherwise it stays
  **Default permissions**, “Uses … own settings”.
- **Auto** is Claude Code's own mode: Claude, instead of you, checks actions
  before they run and blocks the ones it judges risky
  ([Claude Code docs](https://code.claude.com/docs/en/permission-modes)). It
  appears once Claude's catalog says the conversation's model has it and its
  settings do not turn it off; opening the chooser reads that catalog. It asks
  for no confirmation and shows no shield. If Claude refuses it on send, the
  message returns to the composer with Claude's reason.
- Selecting **Full access** asks for confirmation the first time in a session;
  the harness's own Full access never counts as that confirmation. While on,
  chosen or as the harness's own default, an amber shield sits beside the
  session title in the notch header and full-session window, whether or not the
  control is shown; the control's label is amber too.
- Approval cards are unchanged; a mode only changes how often they appear.

## Usage

**Show usage** (off by default) adds a chart button to the Your sessions title
row, opening **Usage**, a scrolling page within the panel bounds; Back returns.

- **Account limits**: each set-up harness that reports limits (Codex, Claude
  Code), headed by **Updated** and the report time (the date instead when not
  today). One row per window, shortest window first, a plain window before its
  per-model or per-bucket variants, **Extra usage** last. A row is the window
  name with the percentage used (or **Limit reached** in amber) at the right, a
  bar, and the reset: **Resets in 1 h 40 min** within a day, then weekday and
  time, a date beyond six days, all in one time style. Usage and context
  dates use the app's language with the system region and 12- or 24-hour
  clock (`Locale.app`), so an English interface never shows German weekdays.
  A reset already past reads **Reset since last report** and shows the window
  as unknown. Opening or refreshing asks Codex again; Claude Code reports only
  during a turn. Errors show under their harness.
- **Bars** fill with the share used and take the warning color (amber, in
  every design) when reached or from 90 %. Unknown is a dim track with
  no fill and `—`, never 0 %. Refined draws a thin capsule, Tahoe an
  accent-colored capsule, Instrument a segment meter across the width.
- **Sessions started here**: tokens per day and harness for messages sent from
  the companion, newest first (30 rows). An unreported day shows `—`; a partly
  reported day adds “N unreported”. Under each reported day's tokens a caption
  reads **Estimated $1.24**, the API-equivalent cost at the providers' standard
  list prices ([price table](backend-runtime.md#usage)), adding “N tokens
  unpriced” for tokens no confirmed price covers; with none priced it reads
  **Estimated —**. A last **Estimated total** row sums the rows shown (`—` when
  none is priced) with the period's unpriced tokens, and a note says
  subscriptions aren't billed this way.
- **In a session** (with Show usage and **Show context usage** on), the context
  bubble adds a **<Harness> usage** section below the context for a harness that
  reports limits: Updated time (Instrument's rule label shows the bare time)
  and a refresh button in its header, then the
  same rows as the page. Past four windows the rows scroll inside the bubble.
  Opening it asks Codex again; Claude Code's rows come from its last turn.
- **Limit stops.** A turn that ends at the account limit takes its reset from
  these reports and offers Resume at reset
  ([Compact panel](#compact-panel), [Queue](#conversation-usability-and-session-management)).

## Scheduled tasks

A calendar-clock button in the Your sessions title row (always shown, before
Usage's) opens **Scheduled**, a scrolling page in the panel bounds like
[Usage](#usage); Back returns. The full-session sidebar has a **Scheduled**
row. Tasks run only while the app is open; there are no webhooks.

- **List.** One group of rows: the name, its status at the right (**Next**
  and the time in [snooze's](#conversation-usability-and-session-management)
  style, **Paused**, **Running** while its last run is queued, sending or
  working, **Due now**, or **Done** for a one-time task that ran), then
  “Weekdays at 09:00 · Codex · Website · New session each run”, a quiet “Ran
  late at …” or “Skipped the run missed at …” note, the reason a run could not
  be sent in amber, and text actions **Pause**/**Resume**, **Run now**,
  **Edit** and **Delete** (which asks inline; the sessions stay). A footnote
  says tasks run only while the app is open. The **+** beside the heading
  opens a new task's form above the list; Edit opens it in the task's row.
- **Form.** Name; the prompt (three to six lines); **Harness** as chips of the
  ready harnesses; **Folder** (the default folder, changed with the folder
  picker); **Repeat**: **Once** (date and time), **Hourly** (every 1 to 168
  hours from a time of day), **Daily** (a time) or **Weekly** (day chips in the
  calendar's week order, at least one, and a time); **Sends to**: **New
  session each run**, titled “<name> · <date and time>”, or **One session**
  that each run continues (created by the first run, titled with the name; a
  new one when the harness or folder changes or it was deleted); and **Skip
  missed runs**. Save explains what is missing. Times are wall-clock on the
  user's calendar and time zone (`Calendar.app`, `Locale.app`).
- **Runs.** A run is queued in its destination session and sent through the
  normal send path with its staging, duplicate and receipt protections,
  labelled **Scheduled · <name>** (“· ran late” for a catch-up). A busy
  session, or one whose delegated children still work, keeps it in its queue;
  it never interrupts or steers. An occurrence is used up only once its run is
  saved in the queue; a failed save leaves it due. A form saved after a run
  started keeps that run (and its session) as the task's last. A run never
  starts while the task's previous run is still queued, sending or working
  (a steer joins that run's turn; the user's own next prompt does not);
  the due occurrence waits for it. Run now does the same once, leaving the
  schedule alone, and is disabled while the previous run is active.
- **Timing.** The app checks on a timer (at the next run, at most a minute
  apart), on wake from sleep and when the clock or time zone changes. Daily
  and weekly times follow the current time zone and DST (a time skipped by
  DST runs at the next valid minute; a repeated hour runs at its first
  occurrence), and a day that already ran never runs again, whatever the clock
  does: the task remembers the latest calendar day a run or catch-up covered,
  not an absolute time, so crossing time zones (even the date line) cannot repeat it. Hourly
  counts real hours from its anchor. Every occurrence missed
  while the app was closed, the Mac slept or the previous run worked (over 5
  minutes late) collapses into one catch-up run marked late, or with **Skip
  missed runs** is skipped and noted. Paused tasks skip their occurrences.

## SnapShot

**Show SnapShot** (off by default) adds a camera button beside the notch
composer's attach button for harnesses that accept images. It attaches a
picture of the window that was in front when the notch opened and never sends
by itself, like a [file drop](#file-drops).

- **Which window.** As the panel opens, before it can take focus, record the
  frontmost app and its frontmost normal on-screen window (layer 0, at least
  40 points). The companion's own windows never qualify; if the companion is
  frontmost, the button is disabled. Its help names the window. The
  full-session window has no button.
- **Capture.** ScreenCaptureKit captures that window at pixel scale without the
  cursor. First use asks for Screen Recording permission; while missing, a hint
  above the composer asks to allow it and reopen the app, and links to that
  System Settings pane. An ad-hoc signed grant covers only the build it was made
  for, so after a rebuild or update System Settings can show the toggle on while
  capture is refused. Only the user can tell that from a denial, so the hint's
  Reset button, never an automatic step, clears the app's own Screen Recording
  entry with `tccutil` and requests access again. macOS may prompt at once or
  only from System Settings; if the reset fails, an error says to remove the
  entry there. No other route.
- **Staging.** The PNG, named after app and window title, goes in the private
  `SnapShots` folder beside the session registry and is staged as an ordinary
  attachment, its chip springing in like a dropped file's. Removing it before sending deletes the
  file; a sent picture stays for the agent. [Pasted](#conversation-usability-and-session-management)
  pictures and long text use the same folder and rules.

## Dictation

**Show dictation** (on by default, Settings → Composer) adds a microphone
button beside Send in both surfaces' composer bar. Speech becomes text on
this Mac: no audio leaves it, no model ships with the app, and nothing is sent
until the user sends (releasing Hold to ask is that send).

- **Engine.** Settings → **Dictation engine** (`notch.dictationEngine`), on
  Apple silicon: **macOS** (default, `system`) uses `SpeechTranscriber`
  (SpeechAnalyzer); **Parakeet** (`parakeet`) runs NVIDIA's Parakeet TDT 0.6B v3
  through FluidAudio on the Neural Engine. A hint under the switch says
  Parakeet is more accurate for technical terms, detects the language spoken
  (25 European languages), downloads about 480 MB once from Hugging Face and
  keeps speech on the Mac. Choosing Parakeet starts its download; the row under
  the hint shows progress, then **Downloaded**, or a failure with **Try again**
  (which fetches what is missing or loads what is there). **Delete** shows
  whenever any of its files are on disk and nothing is downloading or loading
  them, including after a failure and after switching back to macOS, and is
  disabled while any dictation run uses Parakeet (from the Microphone prompt on).
  A failed Delete says why and keeps **Delete** as its retry. A missing model downloads on the first dictation
  too, shown as “Downloading Parakeet… 42%”. The model lives in
  `~/Library/Application Support/NotchCompanion/Speech Models` and leaves
  memory after five idle minutes.
- **Language.** With macOS chosen, Settings → **Dictation language**:
  **System** (default) or any language macOS can transcribe, each by its own
  name (`notch.dictationLanguage`, BCP 47). The first use of a language
  downloads its model through the system, shown as “Downloading the English
  (United States) speech model…”. Parakeet needs no language and hides the row.
- **Button.** Clicking listens into the current session's draft; while
  dictation runs anywhere, every other composer's button shows the red waveform
  (animated, static under Reduce Motion) and stops it. In the session being
  dictated into, preparing shows a spinner and listening the waveform.
- **Status.** Under the field, for the session being dictated into: a dot and
  “Listening…”, which becomes “Listening:” followed by the words not yet final,
  head-truncated on one line
  (Parakeet previews the whole clip every 1.5 s of new audio for its first
  minute, then delivers its full text when listening stops; it stops by itself
  after 15 minutes and says so);
  final words join the end of the draft with one space, never replacing typed
  text; words that arrive while an input method is composing join once it
  commits. A failure (no microphone, unsupported language, denied access with
  **Open Settings**) stays there until dismissed; one that ends a run keeps the
  words heard so far, those not yet final included.
- **Dictate a new session.** The shortcut opens a ready draft the way the
  glance's New session does (reusing an untouched one), opens the panel for
  input and starts listening; pressing it again stops. The words stay in the
  draft for review.
- **Hold to ask.** Holding its shortcut opens a listening island instead of
  the panel, for a quick question from any app. Releasing sends what was heard
  as a new session and the island closes; the panel never opens.
  - *Island.* As wide as the glance, top-anchored, on the glance's tier
    (`peek`): it opens and grows on the island spring and closes over 200 ms.
    It takes no focus. Under the band, five bars rise with the microphone's
    level (a murmur in a pause; faint while the microphone starts; static
    under Reduce Motion), then the words in 13-point medium: final words in
    full colour, those still being heard lighter. Before any word it says
    “Starting microphone…”, a model download's progress or “Listening…”. The
    band names the harness the words go to (“Ask Hermes”, or the name alone
    where that does not fit), and the eyes look down at the words.
  - *Growing.* One line tall at first, it grows a line at a time up to six;
    a longer prompt keeps its newest lines in view and fades the oldest.
  - *Release.* Listening stops and the bars become an arrow while the last
    words are finalized (“Finishing…” if none are shown yet). The island then
    closes with its words, and they go to a new session with the harness a New
    session would use and the default folder. It becomes the selection, plays
    the send cue and runs in the background; its live glyph, dot and
    announcement follow as for any session. Nothing heard (a tap) sends nothing.
  - *Words that cannot be sent* stay in the new session's draft, which
    becomes the selection again if it changed meanwhile, and the panel opens on
    it: after a dictation failure (beside the failure, with the words that
    were not yet final), with no harness set up, in an untrusted project, or
    when the send is refused or unconfirmed (with its error). A send the
    runtime accepted without acknowledging stays in the background. A failure
    before any word opens a ready draft that shows it.
  - *Other tiers.* An open panel or hover glance closes into the island, and
    hovering opens nothing until the hold has ended and the pointer has left
    the notch; a popup update only
    lights the edge. A panel opened during the hold takes over, and the words
    still go on release. While another dictation runs the shortcut does
    nothing; a composer's red waveform, the dictate shortcut or changing a
    shortcut in Settings ends a hold like a release. Quitting drops it unsent.
- **Sending while dictating.** Return or Send in the session being dictated
  into stops listening, shows “Adding your last words…” until the engine has
  delivered them (Parakeet writes only at the end, and words held by an open
  input-method composition wait for its commit), then sends the draft with
  them. If the run ends in a failure, nothing is sent and the draft stays for
  review beside the failure. Send is enabled meanwhile even with an empty draft.
- **Stopping.** The button, the shortcut,
  collapsing the notch (for dictation started there) or closing the
  full-session window (for dictation started there) stops listening; words
  still being finalized land in the draft afterwards. A microphone that is
  unplugged or switched stops it with “The microphone changed, so dictation
  stopped.” Quitting drops unfinished words.
- **Permission.** First use asks for Microphone access
  (`NSMicrophoneUsageDescription`). Answering the system prompt does not count
  as a click outside the notch, so it neither closes the panel nor cancels the
  dictation that asked.

## Delegation

An agent can hand a task to another harness set up here
([runtime contract](backend-runtime.md#delegation)). The child is a companion
session inside its parent; notch silhouette and bounds are unchanged.

- **Team.** The parent's Team button and summary count native and app-owned
  children together. An app-owned row shows a branch icon and harness and role
  under its title (“Codex · review”); selecting it opens the child's
  conversation, where the user may reply. A native row opens its activity. The
  full-session Team tab adds **Open conversation** to app-owned rows.
- **Child conversation.** A back chevron, “Back to the parent session”, returns
  to the parent's team. The child's composer, approvals and questions work as in
  any session; only the user grants a child's approvals.
- **Ownership.** Children never appear in Your sessions, its search or
  filters, the glance, live activity or dots. Their state reaches the notch
  through the parent: a working child keeps it Working; a child's question or
  approval makes it need you and is announced under the child, opening to that
  card. A child's finish or failure is not announced; its result wakes the
  parent.
- **Agent messages.** Messages the companion sends for an agent show a branch
  icon and a label instead of “You”, rendered as Markdown: **Delegated
  question** (relayed to the parent) and **From another session**
  (`notch_session_send`). A wake is one compact activity row,
  `Delegated task "Title" finished` (or `failed`), that opens the child.
- **Sessions an agent creates.** `create_sessions` adds ordinary sessions in the
  caller's project that list, search and notify normally.
- **Tools.** Companion tools read the same under any harness prefix
  (`mcp__notch__`, `notch.`, OpenCode's per-session `notch-<16 hex>_`, Codex's
  bare name): “Delegate / Delegating /
  Delegated a child task”, “Get / Getting / Got delegated task status”, and so
  on. While a turn waits on a delegation `wait`, the header's status dot reads
  **Waiting on a child** (tooltip and spoken title).
- **Settings.** **Let agents work together** (default on) lets sessions of every
  harness (OpenCode from 2.0) opened afterwards delegate.
- **Let other apps use your sessions** (Settings → Work; default off)
  lets MCP clients on this Mac read sessions and send to them
  ([runtime contract](backend-runtime.md#outside-mcp-clients)). While on, a
  caption block under the switch shows the endpoint URL with **Copy URL**; when
  the port differs from the one the user last saw, an amber line says clients
  set up earlier need the new URL, with **OK**. **New client token** asks for a
  name, then shows the token once (“Copy it now: it is not shown again.”) with
  **Copy token**, its snippets and **Done**. Each client row shows its name,
  creation date and last use, **Setup** (the snippets with `<token>` in place
  of the token) and **Revoke**. Snippets: a generic MCP Streamable HTTP JSON
  entry, a `claude mcp add --transport http` command, a Codex `config.toml`
  entry (`codex mcp add` takes no header) and a stdio entry that runs the
  app's own bridge for clients that start only stdio servers (Claude Desktop).
  Below the panel's width, row controls move under their text. Nothing is
  written to another app's configuration. A message such a client sent reads
  **From <client name>**. Fixture: `--outside-clients-only`.
- **Delete.** Deleting a parent removes its children from the companion; native
  histories stay.
- **Changes.** The delegating parent turn folds each child's changed files into
  its summary once the child's turn settles: a branch-icon heading in the accent
  colour, “Title · Harness” (“· worktree” for an isolated child) with line
  counts, then file rows that open diffs and files as usual (a worktree child's
  in its worktree). The collapsed row counts parent and children together. A
  file a shared child made is listed once, under the child. Without a parent
  snapshot the turn shows a card for its children alone. The footer adds “Files
  under a delegated child are its own edits.” Fixture: `changes-delegated`.

## Forks and side chats

Both use the harness's own native fork, never a transcript pasted into a new
session; harnesses without one offer neither, and the controls are hidden
([runtime matrix](backend-runtime.md#forks-and-side-chats)). Both are disabled,
with the reason as help, while the source session or any of its children is
busy or a send is unconfirmed. The source session and its native history are
never changed.

- **Fork from here.** A finished answer's hover controls, context menu and
  accessibility actions offer it where the harness can fork there: every
  finished answer in Codex that ends its native turn (not one a later steer
  continued), and in Claude Code every answer this app recorded
  the native message for, else only the latest. It creates a new top-level
  session with the same harness, profile, folder, title, model and permission
  mode, forked through that answer, and opens it with the composer focused. It
  is an ordinary session in lists, search and its project group. Its transcript
  is the source's saved history up to that answer, under a quiet **Forked from
  <title>** line that opens the source.
- **Side chat.** A quiet bubble icon in a top-level session's composer bar, or
  **Open a side chat** in the title's context menu, forks the session through
  its latest finished answer into a session named **Side chat** that lives
  under the parent like an app-owned child: in its team as “Codex · side chat”,
  never in Your sessions, its search, the glance or dots. Its conversation shows
  like a delegated child's, with **Side chat of <title>** over the copied
  history. It keeps the parent's harness, folder, model and permission mode.
  The parent keeps working; while the side chat works, the parent's busy
  state, queue, Quit/Reconnect and read receipts count it like any child, and
  an unread result there makes the parent's result unread again, but it never
  wakes the parent or joins its turn, and its questions stay in the side chat
  instead of being relayed to the parent.
- **Bring back and Close.** A side chat's composer field opens with a row like
  Plan ready: **Side chat**, then **Close** and **Bring back**. Bring back sends
  the side chat's own latest answer to the parent as one message, “From side
  chat:” and the answer, labelled **From side chat** like other relayed
  messages, through the parent's queue and normal send path (it waits while the
  parent's own turn runs) and opens the parent. One answer is brought back once
  (the button then reads **Brought back**). Close archives the side chat with
  its history and opens the parent; it stays reachable from the team.
  Fixtures: `fork-answer`, `fork-session`, `side-chat`, `side-chat-relayed`,
  `side-chat-team`.

## Edit from here

Your own message in the current native session (after the latest **New
session** divider) offers **Edit from here** where its harness can rewind the
conversation to before it ([runtime matrix](backend-runtime.md#edit-from-here)):
a pencil beside Copy on hover (next to the bubble in Refined and Tahoe, in the
log header in Instrument), the context menu and an accessibility action. It is
hidden for relayed and agent messages, steers, delegated children and side chats,
where the harness has no native rewind, and in Claude Code for messages whose
preceding answer is from before the last compaction; it is disabled, with the reason as
help, while the session, a child or an unconfirmed send is busy, a question or
approval is open, a message (yours, a goal's or a scheduled one) is queued or a
Git action runs. Rewinding past goal turns uncounts them and pauses the goal.

Choosing it asks “Edit from here?”, saying how many later turns go with the
message: **Rewind**, **Rewind and Restore Files** where the harness reverts
files natively (refused, with the reason, while another session works in the
same folder; sends in that folder wait until it finishes), and **Cancel**. On success the message and everything after it
leave the conversation, and its text and files return to the composer ahead of
any draft, separated by a blank line, with the composer focused; nothing is
sent. On failure nothing changes and the harness's error shows. Fixtures:
`edit-from-here`, `edit-from-here-blocked`, `edit-from-here-rewound`.
