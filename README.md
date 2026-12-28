# On Cue

*(repo name: `Cue`; App Store listing: "On Cue Teleprompter")*

A voice-controlled teleprompter for iPhone, iPad and Mac. The script scrolls as you speak — stop talking and it waits for you — while the camera records your take.

Built with SwiftUI, Apple's Speech framework and AVFoundation. No subscription and no account. Speech recognition runs on the device wherever it can, so it is fast and works offline. On iOS 26 and later it uses Apple's `SpeechAnalyzer` and downloads the language's model itself the first time it is picked; otherwise `SFSpeechRecognizer` on-device. For a language with no on-device model on the phone (Catalan, Czech…) it falls back to Apple's server-based speech recognition — the same service iOS uses for Dictation — and says so. Scripts and recordings never leave the device.

## What it does

- **Follows your voice.** On-device speech recognition matches what you say against the script and moves the reading line to keep your place. Skip a word, paraphrase, or pause and it stays with you.
- **Reads your language.** Any language your iPhone can recognise, picked on the setup screen and in Prompter settings. It starts on the one your phone is set to (falling back to English only when the device has no model for it), then follows each script you load: open a Portuguese script and it listens in Portuguese. Your script is kept between launches, and the language follows it. You can pick a language by hand. It holds until the script's language is detected as a different one, for example when you paste or open a script in another language, or when you press Start. Right-to-left scripts (Arabic, Hebrew, Persian, Urdu) are laid out right to left. The interface itself is in English, Portuguese, Italian, Spanish, German and French, following the phone's language. (Spoken *commands* are English-only whatever the script's language.)
- **Survives an interruption.** A call, Siri or an alarm mid-take pauses listening and picks it back up when the interruption ends, rather than quietly leaving you talking to a prompter that stopped following. Leaving the app stops a recording rather than losing it.
- **Confirms your take.** Finishing a recording says so on screen and in your hand, once the video is actually in Photos.
- **Records while you read.** Camera capture with the script overlaid, saved straight to Photos. Switch recording on or off before you start, on the first screen, or from the prompter itself. While you are rolling, the recording indicator sits in the status chip on the picture rather than down with the buttons, so you can see it without looking away from the lens.
- **Explains itself.** A "?" on the setup screen opens a plain-language guide to every option — including Mirror, which flips the script top-to-bottom for teleprompter rigs that bounce the screen off a sheet of glass in front of the lens. The controls never move and stay right-way-up, since you look at them directly rather than through the glass.
- **Times your read.** Word count and estimated run time as you write — pick a relaxed, natural or brisk pace right in the estimate — then elapsed time, time left and a thin progress line while you speak. The estimate starts from your target pace and switches to your *measured* pace once there's enough of the take to judge from.
- **Counts you in.** An optional 3, 5 or 10 second pre-roll before listening starts, shown as a film leader — a sweeping ring and the count — so you can settle and find the lens. If a recording is queued behind it, the indicator reads *armed* until the take actually starts. Tap anywhere to cancel it.
- **Adapts to the device.** HDR, stabilisation and low-light boost appear as controls only if the connected iPhone's camera actually supports them. Recording quality is a Camera.app-style pair of toggles — HD or 4K, and the frame rates that size offers (24/25/30/60, as far as the camera supports) — right on the prompter.
- **Stays out of your script's way.** On a phone the controls sit in the black around the picture, never over your words, and they stay on screen and tappable for the whole take, so you never have to guess where they went. Where you are, how long is left and the recording indicator never hide.
- **Set to your eyes.** Text size, side margins (up to a narrow column in the middle, under the lens), **Text position** (slide the column from centre toward either side — in landscape on a phone it can sit toward the camera, with the text under the lens in the black beside the picture), left/center/right/justified alignment and the reading line all adjust from the prompter, where you can see the script change as you drag. Landscape keeps its own margins, reading line and text position, so turning the phone does not rewrite your portrait choices; on a phone the landscape position stays under the camera when you flip to the other landscape.
- **Reads like an instrument, not a form.** The script is set in the face iOS draws for legibility at a glance; everything around it — labels, timings, readouts — is condensed and quiet so it stays out of the way. The whole app sits on a near-black ground, so the amber marks read as light rather than decoration.

- **Stays readable over video.** Adjustable text opacity and camera dimming, with a thin dark outline around the words so they survive against a bright background.
- **Keeps your formatting.** Line breaks and blank lines carry over from the editor, so you can leave deliberate gaps as ad-lib room.
- **Hints for the speaker.** Put a note to yourself in [square brackets] — `[pause]`, `[smile]`, `[look at the camera]` — and it shows on the prompter in italics without being read aloud: voice tracking skips it, it is left out of the word count and run-time estimate, and a line holding only a hint adds no words. Anything in [ ] is skipped, including Markdown link text, so write a link out in full if you want to say it.
- **Opens and edits scripts.** The setup screen's editor fills nearly the whole screen (and steps its controls aside entirely once the keyboard is up), and doubles as a real editor for anything opened from Files or iCloud Drive (`.txt`, `.md`, `.rtf`) — edits save back to the file automatically as you type. Scripts can also arrive by sharing text to On Cue from any app — Notes, Mail, Drive; shared scripts are offered on your next visit rather than overwriting what you were working on.
- **Drag to scroll, any time.** No mode to turn on — drag the script with your finger whether you're listening or not, and voice tracking picks up from wherever you let go, so pausing to scroll ahead to a later scene and resuming picks tracking back up from there instead of wherever it was left off.
- **Record starts the take.** Tapping Record begins listening (after any pre-roll) and starts the camera together — no separate tap needed. Already rehearsing without the camera? Record just adds the camera in without restarting your place; Stop ends both together.
- **Remembers your settings.** Text size, alignment, margins, text position, the reading line, dimming, pace, countdown and the other options in Prompter settings carry over to your next launch, with landscape and portrait keeping their own margins, reading line and text position. Prompter settings opens as a see-through partial sheet on a phone upright — and a see-through side panel on a phone in landscape and on iPad and Mac — so you can see the script change behind it as you adjust.

### Voice commands

Re-read a line without touching the phone. Say:

| Say | What happens |
| --- | --- |
| **"scroll up"** or **"go back"** | Steps back one line *as drawn on screen*, and moves the cursor with it so that line counts as unread again |
| **"scroll down"** or **"go on"** | Steps forward one line the same way |

Repeat a command to go further. The words are removed before the script is matched, so saying one never advances your place by accident — and if your script genuinely says the phrase at that point, it is read rather than obeyed. There's a **Voice commands** toggle in Prompter settings.

Repeat a command to go further. Short commands are harder for speech recognition than running speech is, because there's no surrounding sentence for context. On Cue tells the recogniser to expect these phrases and matches them loosely, but if one still gets missed, say it as a single unit at your normal volume. Commands are recognised in English regardless of the script's language.
- **Frames what you'll record.** On a phone the picture is exactly the frame being recorded — 16:9 sideways, 9:16 upright — whole and centred, with black around it, so you can see your framing rather than guess at it. Status, timing and quality sit in one small chip — bottom-leading in the same bottom row as the other chip when the phone is upright; in landscape, both chips sit in the picture's top row on the side away from the camera (the take-button strip's side), with camera, settings and exit horizontal at the top corner and the status chip beside it. The take controls stay in the black strip under the picture upright or beside it in landscape — on the edge they were already on, instead of a bottom bar eating the vertical space landscape can least afford (a phone with no room for a strip, such as a 16:9 SE, floats them over the picture and keeps the utility chip at the top-right). On a phone with both cameras a flip button sits beside those take controls, so you can switch front and back without opening settings. A mark at the picture's top and bottom centre shows the true middle, and turning the camera off keeps the frame and the script exactly where they were. iPad and Mac keep the full-screen picture with its bottom bar and side rail.

- **Follows you smoothly.** Speech recognition arrives in bursts of several words at a time, so the script travels at the pace you are actually speaking rather than snapping to each word as it is heard. It never runs ahead of you and never scrolls on its own: stop talking and the script stops, exactly where you left it.

- **Copes with you going off-script.** Skip a sentence, paraphrase a clause, or wander off for a moment, and the prompter widens its search until it finds where you've got to — rather than sitting on the word you abandoned. Say a distinctive phrase from further down and it re-anchors there.

## Requirements

- iOS 16.0 or later; on the Mac, a Mac Catalyst build of the same target (same bundle id, so one purchase covers all three)
- Xcode (developed against Xcode 26)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

Speech recognition and camera capture need a **physical device** — the simulator has no microphone or camera, so voice tracking and recording cannot be exercised there.

## Getting started

```sh
brew install xcodegen      # once
xcodegen generate          # writes Cue.xcodeproj from project.yml
open Cue.xcodeproj
```

The Xcode project is generated rather than committed, so `project.yml` is the source of truth for targets, build settings and Info.plist keys. Re-run `xcodegen generate` after changing it.

To run on your own device, give the project your Apple Developer Team ID:

```sh
cp Signing.xcconfig.example Signing.xcconfig   # then edit in your team ID
xcodegen generate
```

Set it there rather than in Xcode's **Signing & Capabilities** pane — the project file is regenerated, so a team picked in the UI is wiped on the next `xcodegen generate`. `Signing.xcconfig` is gitignored.

## Continuous integration

Pushing to `main` runs the test suite, archives, and delivers to TestFlight internal testers — that is the only route to a shipped build; `Tools/release.sh` archives locally but does not upload, so one counter issues build numbers.

Xcode Cloud generates the project itself: `ci_scripts/ci_post_clone.sh` installs XcodeGen and runs it after cloning, since `Cue.xcodeproj` is not committed. `ci_scripts/ci_pre_xcodebuild.sh` stamps the build number from `CI_BUILD_NUMBER`.

## Tests

```sh
xcodebuild -project Cue.xcodeproj -scheme Cue \
  -destination 'platform=iOS Simulator,name=iPhone 14' test
```

Unit tests cover the parts with real logic — script tokenisation, line grouping, transcript handling, the word matcher, pace/timing maths and the video-quality menu. UI tests are smoke tests that catch layout regressions such as controls being pushed off-screen. Hardware-coupled code (`CameraController`, `SpeechTracker`) is deliberately not unit tested: it needs a real camera and microphone.

## How the voice tracking works

`SFSpeechRecognizer` delivers a *cumulative* transcript — every partial result repeats everything said so far. `TranscriptDeltaTracker` reduces that to only the newly appended words, so the matcher never re-scans words it already consumed.

`TeleprompterState.ingest(transcriptWords:)` then walks those words against a look-ahead window of the script. Matching is fuzzy in both directions (a heard word may be a prefix of a script word or vice versa) so partial recognition still advances the cursor. Common filler words — "the", "and", "of" — are only allowed to match at or next to the cursor, because letting them match anywhere in the window is what makes a prompter lurch forward mid-sentence.

## Layout

```
Cue/
  Models/        script state, word matching, import decoding
  Speech/        on-device recognition and transcript delta handling
  Camera/        capture session, capability detection, orientation
  Views/         setup screen, prompter, controls
CueTests/        unit tests
CueUITests/      UI smoke tests and screenshot capture
Tools/           icon generation
```

## Icon

The icon is generated, not drawn by hand:

```sh
python3 Tools/make_icon.py
```

## Licence

MIT — see [LICENSE](LICENSE).
