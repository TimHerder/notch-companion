# Native app build and sound palette

The native app is a Swift Package targeting macOS 26 or newer (Liquid Glass). Build on a Mac
with Xcode command line tools installed. The executable and app display name
are `NotchCompanion` and **Notch Companion**, respectively. Hosted CI is described
in [releasing](releasing.md).

From the repository root:

```sh
./scripts/build-app.sh
open "build/Notch Companion.app"
```

Or build and launch in one command:

```sh
./scripts/run-app.sh
```

While iterating, add `--fast` to either script. It makes an optimized debug build
in `.build/fast` that recompiles only what an edit touches: about 5 seconds for a
view and 25 for a widely used type, against 60 to 90 for the full build on an M4.
It differs from a release (no whole-module optimization, `DEBUG` code paths), so
finish with the plain script; packaging and CI always use that.

The build script compiles the release executable, copies its SwiftPM resource
bundles and the root [MIT license](../LICENSE) into `Contents/Resources`, validates
the app's property list, and ad-hoc signs the local bundle. The license is stored
as `Contents/Resources/LICENSE` before signing and must match the root file
byte for byte during package verification. Version metadata is stamped from
the JSON file selected by `NOTCH_VERSION_FILE`, falling back to `app/version.json`
for local builds. Hosted workflows generate `build/ci-version.json` without
committing it. `Info.plist` is a template, not the version source. Debug symbols
are stripped from the staged executable before signing. `CompanionResources.bundle`
resolves resources relative to the app or standalone executable; only debug
builds retain SwiftPM's absolute-path fallback. Release verification rejects an
executable containing the checkout's absolute path.
It stages the complete bundle before replacing a previous generated build.
It does not install into `/Applications`, terminate any running process, or
change the Hermes installation. A rebuild doesn't update the running copy:
quitting stops owned runtimes, so first verify every app-owned session and
delegated child is idle.

The package's one dependency, [FluidAudio](https://github.com/FluidInference/FluidAudio)
(Apache-2.0), is pinned to an exact version in `Package.swift` and
`Package.resolved` and runs Parakeet dictation. It is included with no package
traits, so its text-to-speech, diarization and prebuilt NeMo text-normalization
binary stay out of the app; SwiftPM still fetches that binary's archive while
resolving. Traits need tools 6.2, so the manifest declares it and keeps the
app's targets in the Swift 5 language mode. `Resources/ThirdPartyNotices.txt`
carries FluidAudio's license and the Parakeet model's CC BY 4.0 attribution;
the model itself is never bundled. The UI fixture renderer links FluidAudio
from the package build's products.

`LSUIElement` keeps the companion out of the Dock. Bundled resources include
the original interaction sounds, app icon, the app's bridge resources and the
agents' unmodified SVG marks (`Resources/AgentLogos/<runtime>.svg`, flattened
into the bundle; Antigravity's is `antigravity.png`, its official SVG rasterized
unmodified because AppKit ignores SVG filters; see
[third-party marks](third-party-marks.md)). macOS draws them with `NSImage`
directly; release verification checks each byte for byte like every other
resource.
No sound is downloaded at runtime. The original icon is a native vector drawing
of the existing left-side cream eyes within one matte black notch silhouette,
on a soft cream tile. It includes standard and Retina icon sizes.

Regenerate the checked-in `app/AppIcon.icns` with:

```sh
xcrun swift scripts/generate-icon.swift
```

The script uses AppKit and the macOS `iconutil` command. Intermediate PNGs are
written into the ignored `build/AppIcon.iconset` directory. No generated image
service or external art is needed.

## Mascot assets

The three [mascots](interaction-design.md#mascot-stage), Mote,
Fold and Soot, are each modeled, animated and rendered by their own script in
Blender (the render scripts target 5.2, using Cycles on Metal): `scripts/mascot/<id>.py`. They share
[`scripts/mascot/mascot_kit.py`](../scripts/mascot/mascot_kit.py), whose
docstring is the character contract: the camera and lights, per-frame keying,
rendering, sprite-sheet packing and face anchors. Reference art guided the
modeling, but every sprite is rendered from the Blender scene. Regenerate with:

```sh
scripts/render-mascot.sh mote                          # every clip of one character
scripts/render-mascot.sh all                           # Mote, Fold, then Soot
scripts/render-mascot.sh soot --preview stage-emerge,done --eyes   # review stills + contact.png
scripts/render-mascot.sh fold --turnaround --eyes --size 512        # front, 3/4, side, rear
scripts/render-mascot.sh mote --clips done             # re-render some clips into the manifest
scripts/render-mascot.sh mote --anchors-only           # rewrite <id>.json without rendering
```

Set `BLENDER=/path/to/Blender` if it is not in `/Applications`. Full renders
queue behind one lock (`build/mascot/.render-lock`) so two characters never
share the GPU; previews and turnarounds run at once into `build/mascot/<id>/`,
with `--eyes` adding flat preview eyes that production sprites never contain.
Every clip is a pure function of time keyed on each frame, so loops close
exactly; motion blur, denoising and a transparent film are on. Each character
writes transparent 288-pixel WebP sprite sheets (8 columns) to
`Sources/NotchCompanion/Resources/Mascot/` as `<id>-<clip>.webp` (the
resources are flattened into the bundle, hence the prefix), plus `<id>.json`:
frame size, fps, the ground line and, for every frame, the face's projected
centre, one eye unit along its x and y-down axes, and how squarely it faces the
camera. The app draws the live eyes with that transform. Clips named
`stage-<clip>` replace `<clip>` on the popup stage; a clip with a `ledge`
records where the island's bottom edge crosses the frame, so the body can hide
behind it. `build/mascot/<id>/<id>.blend` (open it to inspect the rig) and the
intermediate PNGs stay in the ignored `build/` directory; `--resume` skips
frames already rendered.

Blender 5.2 crashed while caching Cycles' background-specialized Metal
kernels, so the kit turns kernel optimization off.
Sharing the GPU between a full render and previews ran Metal out of memory,
so while the lock is held `render-mascot.sh` renders previews on the CPU
(`--cpu`).

Soot's fur is real Cycles hair: a geometry-nodes groom on separate Curves
objects parented to each body part (fur generated on a mesh object did not
render as hair in 5.2). `soot.py --fur 0.25` thins it for quick previews only.
Its stage clips scale Soot ×1.75 behind a holdout sill so the head and
shoulders fill the stage; the fur's soft alpha is why its sheets are larger.
Its fur follows through on a slow, well-damped spring (2 Hz, ζ 0.6, a fifth
of the crown's trailing distance). Higher-frequency springs can flicker at the sprite frame rate; review jumps
and landings when changing the fur simulation.

The app decodes a clip's sheet off the main thread when it is first needed and
keeps at most three decoded, dropping all but the emerge clip once the mascot
is hidden. Newly decoded sheets refresh the drawing even when Reduce Motion
pauses the animation clock, including after changing the companion's
appearance. `scripts/render-ui-fixtures.sh` renders `mascot-clips`, a contact
sheet of every clip with the eyes drawn on the face, to check anchors.

## Sounds

The seven cues are generated mathematically using
[`scripts/generate-sounds.py`](../scripts/generate-sounds.py). They contain no
third-party recordings. Most cues combine struck mallet-like tones (1.5–3 ms
attacks, upper partials that decay faster than the fundamental), tiny
band-passed noise transients for tactile snap, short pitch glides, and a small
generated room; Collapse is deliberately one soft pure tone. Endpoints are
silent. Timings follow the eye animations. Let a tone decay fully before its
duration ends: a tone cut off while audible makes the room's sparse echoes
flutter on alone, which sounds like a gated snare.

| Cue | When | Character | Duration | Peak before app volume |
| --- | --- | --- | --- | --- |
| Expand | Hover, click, or shortcut opens the notch | Soft tick, rising bloop, small glint | 0.420 s | -12.77 dBFS |
| Collapse | Pointer departure, click, Escape, or shortcut closes it | One pure tone falling a fifth (B4→E4) with a gentle 10 ms start, ringing out on its own; no impact | 0.650 s | -16.59 dBFS |
| Attach | File accepted (drop, picker or SnapShot) | A soft paper swish settling downward as the file glides into the composer, a muted tap as its chip lands (0.15 s), then a quiet rising C6→G6 glint with the eyes' smile | 0.620 s | -10.46 dBFS |
| Send | Prompt submitted; approval/question answered | Rising air sweep, bright pluck | 0.380 s | -12.77 dBFS |
| Complete | A session finishes | Struck rising fifth (E5→B5) with shimmer | 1.000 s | -11.06 dBFS |
| Attention | Approval or question arrives | Curious pair bending upward with the eyes' hop | 0.600 s | -13.15 dBFS |
| Failure | A session enters the failed state | Gentle falling minor third that wobbles with the worried shake | 0.700 s | -14.89 dBFS |

Levels are balanced by short-term (50 ms) loudness rather than peak: Complete
is the loudest reward, Attention just below, then Attach, Expand and Send,
with Collapse and Failure quietest.

`SoundPlayer.shared` exposes persisted `enabled` and `volume` settings for the
interface. Sound is initially enabled at volume **0.28**; turning it off also
fades any cue currently playing. The operating system's output volume applies
as usual. The opening cue plays once when hover dwell, click, or shortcut
starts an expansion. Clicking an already-open preview only pins it and does
not replay the cue. Closing after pointer departure plays the collapse cue
once, respecting Sounds and volume. Routine tool events, file-drag preview
opening, and pointer tracking stay silent. Failure plays once per transition,
whichever event caused it; user interruption is silent.

Playback never loops. Opposing expansion/collapse cues fade one another out.
The player caps concurrent cues, filters duplicates, and limits repeats:
Attention at most every four seconds, Failure every two.

Regenerate the WAVs and print their duration, peak, and RMS measurements with:

```sh
python3 scripts/generate-sounds.py
```

All files are stereo 16-bit PCM at 48 kHz. The generator asserts zero-valued
first/last frames and no clipping. A single cue can be auditioned from the
repository root using the macOS command below; it plays at the WAV's original
level, so `-v 0.28` matches the app's initial gain:

```sh
afplay -v 0.28 Sources/NotchCompanion/Resources/Sounds/expand.wav
```

## Validation

The shared local/CI entry point is:

```sh
./scripts/check.sh
```

It requires macOS 26+, an Xcode/Swift toolchain with the macOS 26 SDK, and
Python 3 and Node.js on PATH. `check.sh tests` runs only the Swift tests and
`check.sh app` everything else. It builds the test fixture executable,
runs Swift tests, discovers `test_*.py` in `Tests/Backend` and `Tests/Release`,
builds the release app and verifies its signature, version and bundled resources.
New tests in those suites are automatically discovered. No real agent account is
required. `NOTCH_RUN_*` opt-ins are cleared for this command, and installed-Hermes
checks are explicitly skipped; a skip is not a native compatibility pass.

Swift tests run in parallel, each in its own process, up to six at a time. So a
test must not share anything outside its process: use UUID names for files,
pasteboards and `UserDefaults` suites, and port 0 for servers. Name a suite by a
path in `NSTemporaryDirectory()`: a plain name leaves a file in
`~/Library/Preferences` for good, even after `removePersistentDomain`. The few classes that
write to `UserDefaults.standard` are listed in `check.sh` and run separately; add a
new one there. Leave deadlines at a second or more, because CI has three cores.

While developing, use targeted commands such as:

```sh
swift test --filter RuntimeTests
python3 -B -m unittest discover -s Tests/Release -p 'test_*.py'
```

Use meaningful regression scenarios, not tests that only restate implementation.
For changed app behavior, run the relevant checks and rebuild. Tests cannot
establish live glass, hover, notch alignment or animation smoothness.

What a change costs the main thread can be timed without a runtime:

```sh
NOTCH_RUN_PERF_TESTS=1 swift test --filter TranscriptPerformanceTests
```

It hosts the real panel offscreen over a 400-turn session and prints the
main-thread milliseconds per 60 Hz tick of a pointer sample, a frame of the
notch moving, a delta in another session and in the one shown, and scrolling,
plus a save of a 50 MB registry. `NOTCH_PERF_SOAK=<case>` repeats one case
(`scroll`, say) long enough to profile it with `sample`. The numbers depend on
the Mac and on the build, so compare them with a run of the commit before;
they are not a frame rate. `swift test` builds unoptimized. For an optimized
run add `-c release -Xswiftc -enable-testing -Xswiftc -DDEBUG`: the last flag
keeps the package's own resource lookup, which a release build otherwise
expects inside the app bundle.

Native acceptance runs separately on a trusted local Mac with existing agent
setup. These opt-ins can send real prompts and consume account quota:

```sh
NOTCH_RUN_LIVE_RUNTIME_TESTS=1 NOTCH_LIVE_RUNTIMES=codex,claude swift test --filter RuntimeLiveTests
NOTCH_RUN_BUSY_INPUT_TEST=1 NOTCH_LIVE_RUNTIMES=codex,claude swift test --filter RuntimeLiveTests/testBusyComposerSteeringAndQueue
NOTCH_RUN_LIVE_TITLE_TEST=1 NOTCH_LIVE_RUNTIMES=claude,opencode,antigravity swift test --filter RuntimeLiveTests/testRuntimeNamesAnUntitledSession
```

Read the chosen test before enabling it. Other opt-ins cover Hermes startup,
profile/catalog checks, questions, model selection and delegation;
`python3 Tests/Backend/verify_hermes_delegation.py` checks Hermes's delegation
tool hooks in a throwaway home without a prompt. Native Hermes
Python checks need the interpreter from its installed dependency environment;
no Hermes installation or credentials belong in GitHub CI. Preserve original
profiles and existing conversations. A temporary companion registry separates
verification sessions from the running app; it does not replace native storage.

Report checks in the PR; update [verification](verification.md) when support
or acceptance status changes. Rebuilding a tagged release is covered in
[releasing](releasing.md#versions).

## Reproducible native UI fixtures

Use `--settings-only` for full-height Settings captures at compact and narrow
widths, including the version footer. `settings-notifications-denied-560` shows macOS
notifications switched on but denied, with its System Settings button. The standalone fixture executable says
`Development build`; a fixture bundle with the release Info.plist shows the
stamped release label.

`scripts/render-ui-fixtures.sh --changes-only` renders the collapsed change
summary, expanded file diff, narrow workspace summary, and integrated compact
and full-session conversations using synthetic change metadata and no runtime;
`changes-history-*` adds an older turn (its card collapsed) before a latest
turn whose open card lists six of eight files and “2 more files” (three and
“5 more files” in the notch). `--delegation-only` gives the delegating turn a
card with the child's group, open while the child's result is handled.
`--worktree-only` builds a temporary Git repository and renders a draft's
workspace choice (`worktree-draft-local`, `-new`, `-new-full`), the open
base-branch picker (`worktree-picker`, `-narrow`), a refused creation
(`worktree-draft-error`) and a started worktree session's branch chip and
project grouping (`worktree-session`, `-full`, `worktree-sessions-list`).
`--git-actions-only` builds a temporary repository with a github.com remote and
renders the latest change card's Git actions (`git-actions`, `-full`), the
commit form (`-commit`, `-commit-full`), a hook failure (`-error`), push
confirmation for the default branch (`-push`), the pull request form (`-pr`,
`-pr-full`), the recorded link (`-linked`, `-linked-full`) and the busy caption
(`-busy`), a watched link (`-watching`, `-watching-full`) and Watch without a
signed-in GitHub CLI (`-watch-unavailable`).
`--automations-only` renders the Scheduled page empty (`compact-`/`full-scheduled-empty`),
with a late run, a refused send and a paused task (`-scheduled`), editing a
weekly task (`-scheduled-edit`), a new one-time task (`-scheduled-new`) and an
inline delete (`-scheduled-delete`), plus the sessions title row with its
button (`compact-sessions-scheduled`).
`--work-only` renders a finished turn whose commentary and tool calls fold above
its answer and changes (`compact-`/`full-worked-collapsed`, `-expanded`) and the
same turn live with its interleaved text and ticking footer (`-worked-live`);
the full render includes them.
`--completion-only` renders the composer's `/` command list
(`completion-commands`, `-full`) and `@` file list (`completion-files`, `-full`)
from a synthetic catalog and a temporary folder.
`--outside-clients-only` renders Settings → Let other apps use your sessions at 560 and 252
points: a new token with its snippets (`outside-clients-token-*`), the client
list with one client's setup and a moved port (`-setup-*`), naming a new client
(`-naming-*`), and a message an outside client sent (`-message`, `-message-full`).
`--transcript-only` renders an answer with a narrow and a wide Markdown table
(`compact-table`, `full-table`, `markdown-table-narrow`), the full-session
window's Find selecting a call inside a folded turn (`full-find-folded`) and
with no matches (`full-find-none`), and a Claude approval with its deny reason
field (`compact-`/`full-approval-reason`).
`--session-ops-only` renders the context bubble's Compact and Start fresh
(`session-ops-bubble`, `-compacting`, `-start-fresh-only` for a harness without
Compact), a transcript with an unfolded Context compacted summary
(`compact-context-compacted`), a New session row above a limit-stopped turn with
Resume at reset (`compact-`/`full-limit-reached`), the scheduled resume above
the composer (`compact-`/`full-resume-scheduled`) and a stopped turn with
Continue (`compact-`/`full-turn-stopped`).
`--setup-only` renders an agent's page ready with a chosen model
(`setup-ready`), connected, found, missing, failed, with a model that is gone and
unfolded (`setup-details`), and Settings with that agent's row at 560 and 252
points (`settings-agents-`).
`--controls-only` renders the permission chooser on Default, Auto-edit and Full
access (`permissions-`) and a settings row's explanation under its row and above
one near the page's end (`settings-info`, `settings-info-above`).
`--goals-only` renders the Goal overlay without a goal (`goal-overlay-new`),
active (`goal-overlay-active`) and paused at its cap (`goal-overlay-cap`), a
goal turn working with its footer line (`compact-`/`full-goal-working`) and the
Goal reached row (`compact-`/`full-goal-reached`).

Run `scripts/render-ui-fixtures.sh` to render the actual SwiftUI/AppKit views
with a mock transport and temporary session storage. It writes PNGs under
`build/ui-review/` for compact conversation, sessions, settings, the
welcome steps (`compact-welcome-0`…`4` on Apple silicon, whose dictation step is `3`, else `…3`;
`-1-mascot` with Soot chosen, `-3-parakeet` with Parakeet chosen; the agent step lists the harnesses installed on the rendering Mac), clarification,
failure, full conversation (also at 1440 × 900, `full-conversation-wide`), the
full-session window's empty Activity and Team tabs, Settings and Usage (with
priced, unpriced and unreported days and the estimated total), and
Markdown with a long code line. The renderer supports both native SwiftPM and Swift 6.3 swiftbuild resource
layouts and copies the resource bundle beside its standalone executable. The fixture
never starts Hermes or modifies saved user sessions. Offscreen fixture renders
verify layout endpoints, not live focus, physical hover/drag, or motion.

The expanded panel renders in the Refined design by default.
`--theme tahoe` or `--theme instrument` renders that design into
`build/ui-review-tahoe/` or `build/ui-review-instrument/`, and `--theme all`
compiles once and renders all three (Refined still into `build/ui-review/`).
The renderer registers the theme as a default, so no preference is persisted.
The compact tiers are identical in every design; comparing them across theme
directories is a quick check that a panel change has not reached them.

`scripts/render-ui-fixtures.sh --theme all --full-body-only` renders full-window
Conversation and Settings with Black, Glass and Smoked in each design. These
offscreen captures check layout and controls, not behind-window blur.
`--full-body-smoke` instead opens the production full-session window with a mock
transport and temporary storage, checks its transparent backing, then switches
Black → Glass → Smoked → Black on that same window and checks the native backdrop.
It registers fixture preferences without persisting them and closes its own
windows when done; it does not restart the user's running app.

`scripts/render-ui-fixtures.sh --theme all --busy-composer-only` renders the
running composer's empty steering hint, typed draft with a queued message,
full-window composer and queue-only harness hint in all three designs.

`scripts/render-ui-fixtures.sh --theme all --composer-only` renders a pasted
picture and long text staged as chips (`composer-paste-staged`, `-full`), a
picture refused for a harness without image input (`composer-paste-refused`),
and an answer's revealed hover controls with **Quote in reply** above a quoted
draft (`composer-quote`, `-full`).

The `island-*` fixtures place the glance, announcements, and aura over a
simulated desktop and menu bar for both an external display and a MacBook
camera, including fixed-time aura and morph contact sheets sampled from the
real timelines. `scripts/render-ui-fixtures.sh --island-only` renders just
those for faster iteration. Fixed-time stills are not a frame-rate recording.
They also cover the live activity (working,
waiting and alone, on both displays), the interactive glance (approval and
choices), Hold to ask's listening island (`island-ask-empty`, `-words`, `-long`
past its six lines, `-sent`), the first-run hello, the dozing eyes in `eyes-expressions`, and
live-shoulder and panel-spring morph sheets. `eyes-motion` samples nodding off,
the startled wake, finishing sparkles and the writing waveform, and
`island-working-rim` the rim comet at fixed lap positions. `--island-smoke` drives the real
host and windows, including the launch unfurl, the failure shake, the live shoulder
and the listening island (opened without a microphone).
