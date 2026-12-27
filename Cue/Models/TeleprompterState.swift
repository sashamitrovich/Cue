import Foundation
import Speech
import UIKit

struct ScriptWord: Identifiable {
    let id: Int
    let raw: String
    let norm: String
    /// The normalized pieces of a hyphenated word ("15-Minuten-Stadt" →
    /// "15", "minuten", "stadt"), empty for any other word. The reader is
    /// shown one word, but the recogniser hears several (#36).
    var parts: [String] = []
}

/// One entry on a script line as drawn: a spoken word, or a speaker hint word
/// (text in [square brackets] that the speaker sees but the matcher never
/// does).
struct ScriptToken: Identifiable {
    enum Kind {
        case word(ScriptWord)
        case hint(String)
    }

    /// Position in the line — the token's identity for layout. Deliberately
    /// separate from `ScriptWord.id`, which is the word's index in the flat
    /// `words` list and the key the measured word frames are published under.
    let id: Int
    let kind: Kind
}

/// One line of the script as typed. Blank lines are kept as empty entries so
/// the prompter can reproduce the spacing from the editor — deliberate gaps
/// are useful as ad-lib room.
struct ScriptLine: Identifiable {
    let id: Int
    /// The spoken words on this line, in reading order — a subset of `tokens`.
    let words: [ScriptWord]
    /// Everything drawn on the line, in display order: spoken words and
    /// speaker hints alike.
    let tokens: [ScriptToken]

    /// Empty for layout: a whitespace-only line becomes ad-lib space and
    /// trailing blanks are trimmed. A hint-only line is not blank — it is
    /// drawn, just with no words in it to match or move the cursor onto.
    var isBlank: Bool { tokens.isEmpty }
}

enum WordState {
    case upcoming, active, spoken
}

/// Which camera records the take. The back camera films whatever is in front
/// of the phone while the script stays on the screen facing the reader.
enum CameraPosition: String, CaseIterable, Identifiable, Equatable {
    case front, back

    var id: String { rawValue }

    /// Only the front camera's preview is a mirror image (a selfie view). The
    /// back camera preview is shown as-is; recorded files are unmirrored for
    /// both, so the flip is preview-only and decided here.
    var previewIsMirrored: Bool { self == .front }

    /// The camera a flip switches to. Pure, so the dock button's target and
    /// the preference it saves are one testable rule.
    var other: CameraPosition { self == .front ? .back : .front }

    /// A saved "back" is honoured only on a device that actually has a back
    /// camera; anything else falls back to the front camera. Pure so the rule
    /// can be unit tested without hardware.
    static func resolvedPosition(requested: CameraPosition, hasBackCamera: Bool) -> CameraPosition {
        requested == .back && !hasBackCamera ? .front : requested
    }
}

/// How script lines are laid out horizontally. `justified` spreads a
/// wrapped row's words to fill the width, matching print convention (the
/// last row of a paragraph is left as-is rather than stretched).
enum ScriptAlignment: String, CaseIterable, Identifiable {
    case leading, center, trailing, justified

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .leading: "text.alignleft"
        case .center: "text.aligncenter"
        case .trailing: "text.alignright"
        case .justified: "text.justify"
        }
    }
}

/// Holds the script, playback settings, and the word-matching cursor.
/// The matching logic in `ingest(transcriptWords:)` is a direct port of the
/// sliding-window fuzzy matcher from the original web prototype.
final class TeleprompterState: ObservableObject {
    @Published var scriptText: String = TeleprompterState.defaultScript {
        didSet {
            if persistsSettings { scriptStore.save(scriptText) }
        }
    }
    /// Every word in reading order — what the matcher walks.
    @Published var words: [ScriptWord] = []
    /// The same words grouped as typed, so layout can honour line breaks.
    @Published var lines: [ScriptLine] = []
    /// Whether the built script reads right to left (Arabic, Hebrew…), so the
    /// prompter lays its words out from the right. Set by `buildWords` from
    /// the script's own letters, never from the listening locale (#20).
    @Published var isRightToLeft = false
    @Published var activeIndex: Int = 0
    /// The word the prompter shows as active. Chases `activeIndex` smoothly
    /// (driven by `ScrollState.readingPosition` in the prompter's tick), so the
    /// highlight walks word-by-word even when recognition advances the cursor
    /// in bursts.
    @Published var displayIndex: Int = 0
    @Published var fontSize: CGFloat = 32 {
        didSet { if persistsSettings { settings.set(.fontSize, Double(fontSize)) } }
    }
    @Published var mirror: Bool = false {
        didSet { if persistsSettings { settings.set(.mirror, mirror) } }
    }
    @Published var textAlignment: ScriptAlignment = .leading {
        didSet { if persistsSettings { settings.set(.textAlignment, textAlignment.rawValue) } }
    }
    /// Recording yourself is the common case, so the camera starts on and is
    /// turned off from the prompter, where you can see what it does.
    /// UI tests opt out: the simulator has no camera, and the permission
    /// prompt would block the run.
    @Published var cameraEnabled: Bool = !ProcessInfo.processInfo.arguments.contains("-uiTestingNoCamera") {
        didSet { if persistsSettings { settings.set(.cameraEnabled, cameraEnabled) } }
    }
    /// Which camera records the take, persisted with the other settings. The
    /// front camera is the default; a saved back position is honoured only
    /// where the device has a back camera (see `CameraController.setup`).
    @Published var cameraPosition: CameraPosition = .front {
        didSet { if persistsSettings { settings.set(.cameraPosition, cameraPosition.rawValue) } }
    }
    /// How opaque the scrolling script text is, so the camera feed behind it
    /// can show through more or less — 1.0 is fully opaque text, lower
    /// values let more of the live camera preview read through.
    @Published var textOpacity: Double = 1.0 {
        didSet { if persistsSettings { settings.set(.textOpacity, textOpacity) } }
    }
    /// Where the reading line sits, as a fraction of screen height. Kept high
    /// by default so the words are close to the lens and your eyes read near
    /// the camera rather than down the screen.
    /// How far down the *usable band* the reading line sits, 0 to 1 — not a
    /// fraction of the screen. See `PrompterView.cueY(fraction:...)`: the band
    /// runs from the highest the line can physically go on this device to the
    /// lowest, so every value moves the line and the percentage means the same
    /// thing on every phone. It was a fraction of screen height, which gave
    /// the slider dead travel at the top wherever the safe area was deeper
    /// than the number.
    @Published var cueLineFraction: Double = 0.12 {
        didSet { if persistsSettings { settings.set(.cueLineFraction, cueLineFraction) } }
    }
    /// How far the script sits from the sides of the screen. A floor, not an
    /// addition — see `ScriptMargins`.
    @Published var sideMargin: CGFloat = ScriptMargins.default {
        didSet { if persistsSettings { settings.set(.sideMargin, Double(sideMargin)) } }
    }
    /// The reading line's landscape position, separate from the portrait one
    /// so turning the phone does not rewrite the other orientation's choice.
    @Published var landscapeCueLineFraction: Double = 0.12 {
        didSet { if persistsSettings { settings.set(.landscapeCueLineFraction, landscapeCueLineFraction) } }
    }
    /// How far the script sits from the sides of the screen in landscape,
    /// separate from the portrait `sideMargin`.
    @Published var landscapeSideMargin: CGFloat = ScriptMargins.default {
        didSet { if persistsSettings { settings.set(.landscapeSideMargin, Double(landscapeSideMargin)) } }
    }
    /// Where the script column sits in portrait, physically: -1 is the left
    /// edge, +1 the right, 0 centred. See `ScriptMargins.shifted(...)`.
    @Published var textPosition: CGFloat = 0 {
        didSet { if persistsSettings { settings.set(.textPosition, Double(textPosition)) } }
    }
    /// Where the script column sits in landscape. On a phone this is stored
    /// camera-relative (+1 toward the camera, where the reader looks) so
    /// flipping to the other landscape keeps the text under the lens; on iPad
    /// and Mac it is physical. See `LandscapeTextPosition`.
    @Published var landscapeTextPosition: CGFloat = 0 {
        didSet { if persistsSettings { settings.set(.landscapeTextPosition, Double(landscapeTextPosition)) } }
    }
    /// How much the camera feed is darkened behind the script. Higher values
    /// buy text contrast at the cost of a dimmer preview.
    @Published var cameraDimming: Double = 0.34 {
        didSet { if persistsSettings { settings.set(.cameraDimming, cameraDimming) } }
    }
    @Published var isListening: Bool = false
    /// The delivery pace used to estimate how long the script runs, until
    /// enough of a take has been spoken to measure the real one.
    @Published var targetWPM: Double = ReadingPace.defaultWPM {
        didSet { if persistsSettings { settings.set(.targetWPM, targetWPM) } }
    }
    /// Seconds counted down before listening starts, so there's time to settle
    /// and look at the lens. Zero means start immediately.
    @Published var countdownSeconds: Int = 3 {
        didSet { if persistsSettings { settings.set(.countdownSeconds, countdownSeconds) } }
    }
    /// Whether the timing readout is shown over the prompter.
    @Published var showTiming: Bool = true {
        didSet { if persistsSettings { settings.set(.showTiming, showTiming) } }
    }
    /// Whether spoken instructions ("scroll up") steer the prompter.
    @Published var voiceCommandsEnabled: Bool = true {
        didSet { if persistsSettings { settings.set(.voiceCommandsEnabled, voiceCommandsEnabled) } }
    }
    /// The dimmest already-read text is drawn — see `ReadTextFade`.
    @Published var readTextFloor: Double = ReadTextFade.defaultFloor {
        didSet { if persistsSettings { settings.set(.readTextFloor, readTextFloor) } }
    }
    /// The language the prompter listens in. Defaults to the reader's own
    /// where this device can recognise it — see `SpeechLocales`.
    @Published var recognitionLocale: String = SpeechLocales.systemDefault() {
        didSet { if persistsSettings { settings.set(.recognitionLocale, recognitionLocale) } }
    }
    /// Detect the script's language and switch to the best locale the device
    /// can recognise for it, even over a language the reader picked by hand:
    /// the script on screen decides, until they pick again.
    /// A low-confidence or unrecognisable result, or a script already in the
    /// current locale's language, leaves the locale be.
    /// Runs from the editor as the script changes, not only at Start, so the
    /// "Listening in" line is right before it matters (#17).
    func applyAutoLocaleIfNeeded() {
        // Hints are notes to the speaker, not script: a long English [note]
        // must not swing the listening language away from what is spoken.
        let detected = SpeechLocales.detectLanguage(in: SpeakerHints.spokenText(of: scriptText))
        guard let chosen = SpeechLocales.autoLocale(
            detected: detected?.language,
            confidence: detected?.confidence ?? 0,
            available: SFSpeechRecognizer.supportedLocales().map(\.identifier),
            current: recognitionLocale,
            deviceRegion: Locale.current.region?.identifier
        ) else { return }
        recognitionLocale = chosen
    }

    private let settings: PrompterSettingsStore
    /// Off during UI tests (same flag that keeps the camera off for them) so
    /// a test run always sees compiled-in defaults, never whatever a
    /// previous run — test or real — left in this simulator's defaults.
    private let persistsSettings: Bool
    /// Where a copy of the script is kept between launches (#34). Untouched
    /// when `persistsSettings` is false.
    private let scriptStore: ScriptStore

    init(settings: PrompterSettingsStore = PrompterSettingsStore(),
         scriptStore: ScriptStore = ScriptStore(),
         isPhone: Bool = UIDevice.current.userInterfaceIdiom == .phone) {
        self.settings = settings
        self.scriptStore = scriptStore
        persistsSettings = !ProcessInfo.processInfo.arguments.contains("-uiTestingNoCamera")
        // Phone landscape defaults put the column under the lens, toward the
        // camera, with a margin and a mid-height reading line. Non-phones
        // carry their existing portrait values over below instead. Only for a
        // non-persisting launch: a saved value must not be overwritten here.
        if isPhone, !persistsSettings {
            landscapeCueLineFraction = 0.40
            landscapeSideMargin = 64
            landscapeTextPosition = 1
        }
        // Lets MarketingCaptures stage the localized App Store sets with a
        // script in the storefront's own language.
        if !persistsSettings, let script = ProcessInfo.processInfo.environment["UITEST_SCRIPT"] {
            scriptText = script
        }
        // Store captures of the narrow centre column (#24) need the margin set
        // without opening the settings sheet; saved settings are off here.
        // Both orientations take the override so a capture shows the same column.
        if !persistsSettings {
            if let raw = ProcessInfo.processInfo.arguments
                .drop(while: { $0 != "-uiTestingSideMargin" }).dropFirst().first,
               let value = Double(raw) {
                sideMargin = CGFloat(value)
                landscapeSideMargin = CGFloat(value)
            }
            if let raw = ProcessInfo.processInfo.arguments
                .drop(while: { $0 != "-uiTestingTextPosition" }).dropFirst().first,
               let value = Double(raw) {
                textPosition = CGFloat(value)
                landscapeTextPosition = CGFloat(value)
            }
        }
        guard persistsSettings else { return }
        fontSize = CGFloat(settings.double(.fontSize, default: Double(fontSize)))
        mirror = settings.bool(.mirror, default: mirror)
        textAlignment = ScriptAlignment(rawValue: settings.string(.textAlignment, default: textAlignment.rawValue)) ?? textAlignment
        cameraEnabled = settings.bool(.cameraEnabled, default: cameraEnabled)
        cameraPosition = CameraPosition(rawValue: settings.string(.cameraPosition, default: cameraPosition.rawValue)) ?? cameraPosition
        textOpacity = settings.double(.textOpacity, default: textOpacity)
        cueLineFraction = settings.double(.cueLineFraction, default: cueLineFraction)
        sideMargin = CGFloat(settings.double(.sideMargin, default: Double(sideMargin)))
        textPosition = CGFloat(settings.double(.textPosition, default: Double(textPosition)))
        if isPhone {
            landscapeCueLineFraction = settings.double(.landscapeCueLineFraction, default: 0.40)
            landscapeSideMargin = CGFloat(settings.double(.landscapeSideMargin, default: 64))
            if settings.contains(.landscapeTextPosition) {
                landscapeTextPosition = CGFloat(settings.double(.landscapeTextPosition, default: Double(landscapeTextPosition)))
            } else {
                // A glass rig's lens is behind the middle of the screen, so a
                // mirrored reader starts centred rather than pushed sideways.
                landscapeTextPosition = mirror ? 0 : 1
            }
        } else {
            // Existing iPad/Mac readers never chose a landscape value: carry
            // their portrait one over once rather than resetting it. Written
            // directly so the carry-over does not rely on the property
            // observer firing inside init.
            if settings.contains(.landscapeCueLineFraction) {
                landscapeCueLineFraction = settings.double(.landscapeCueLineFraction, default: landscapeCueLineFraction)
            } else {
                landscapeCueLineFraction = cueLineFraction
                settings.set(.landscapeCueLineFraction, landscapeCueLineFraction)
            }
            if settings.contains(.landscapeSideMargin) {
                landscapeSideMargin = CGFloat(settings.double(.landscapeSideMargin, default: Double(landscapeSideMargin)))
            } else {
                landscapeSideMargin = sideMargin
                settings.set(.landscapeSideMargin, Double(landscapeSideMargin))
            }
            landscapeTextPosition = CGFloat(settings.double(.landscapeTextPosition, default: landscapeTextPosition))
        }
        cameraDimming = settings.double(.cameraDimming, default: cameraDimming)
        targetWPM = settings.double(.targetWPM, default: targetWPM)
        countdownSeconds = settings.int(.countdownSeconds, default: countdownSeconds)
        showTiming = settings.bool(.showTiming, default: showTiming)
        voiceCommandsEnabled = settings.bool(.voiceCommandsEnabled, default: voiceCommandsEnabled)
        readTextFloor = settings.double(.readTextFloor, default: readTextFloor)
        recognitionLocale = settings.string(.recognitionLocale, default: recognitionLocale)
        // Restore the saved script last (#34), verbatim and empty included
        // (the editor was cleared on purpose). The saved language is restored
        // above; the editor then overrides it by detecting the language of
        // this script.
        if let saved = scriptStore.load() { scriptText = saved }
    }

    static let countdownOptions = [0, 3, 5, 10]

    /// Words still ahead of the cursor. The active word counts as unread —
    /// it's the one being said, not one that's been said.
    var wordsRemaining: Int { max(0, words.count - activeIndex) }
    var wordsRead: Int { min(activeIndex, words.count) }

    /// How far through the script the cursor is, 0...1.
    var progress: Double {
        guard words.count > 1 else { return 0 }
        return Double(activeIndex) / Double(words.count - 1)
    }

    /// Counts words in arbitrary script text, for estimating a run time before
    /// `buildWords` has been called (the setup screen, as you type). Hints are
    /// not words: the count comes from the spoken text, so it agrees with
    /// `words.count` once built.
    static func wordCount(in text: String) -> Int {
        SpeakerHints.spokenText(of: text).split(whereSeparator: { $0.isWhitespace }).count
    }

    /// Tokenizes the script into a flat word list for matching, and in parallel
    /// groups each typed line into the tokens the prompter draws — spoken words
    /// and speaker hints alike — so layout can reproduce the editor's line
    /// breaks and blank lines. Hints never enter the flat list.
    func buildWords() {
        var flat: [ScriptWord] = []
        var built: [ScriptLine] = []

        // The shared splitter normalises CRLF and lone CR first: splitting on
        // a newline character set would treat each "\r\n" as two breaks and
        // invent a blank line between every line of a Windows-authored or
        // imported file.
        for (lineIndex, rawLine) in SpeakerHints.lines(of: scriptText).enumerated() {
            var lineWords: [ScriptWord] = []
            var lineTokens: [ScriptToken] = []
            for token in SpeakerHints.tokens(inLine: rawLine) {
                // The token's own id is its position in the line; spoken words
                // keep their flat id for the matcher and the word frames.
                let tokenId = lineTokens.count
                switch token {
                case .spoken(let text):
                    let word = ScriptWord(
                        id: flat.count,
                        raw: text,
                        norm: Self.normalize(text),
                        parts: Self.hyphenParts(of: text)
                    )
                    flat.append(word)
                    lineWords.append(word)
                    lineTokens.append(ScriptToken(id: tokenId, kind: .word(word)))
                case .hint(let text):
                    // Shown in the prompter, but never a word: kept out of
                    // `flat`, so the matcher, cursor, highlight, reading line,
                    // VisualLines, progress and timing never see it.
                    lineTokens.append(ScriptToken(id: tokenId, kind: .hint(text)))
                }
            }
            built.append(ScriptLine(id: lineIndex, words: lineWords, tokens: lineTokens))
        }

        // Trailing blank lines would only add dead space at the end.
        while let last = built.last, last.isBlank {
            built.removeLast()
        }

        var freq: [String: Int] = [:]
        for w in flat where !w.norm.isEmpty {
            freq[w.norm, default: 0] += 1
        }
        scriptWordFrequency = freq

        words = flat
        lines = built
        // What is spoken decides the reading direction — a long English hint
        // inside an Arabic script must not turn the script left-to-right. A
        // script with nothing spoken (only hints) falls back to the whole text.
        let spoken = SpeakerHints.spokenText(of: scriptText)
        isRightToLeft = ScriptDirection.isRightToLeft(flat.isEmpty ? scriptText : spoken)
        activeIndex = 0
        displayIndex = 0
        unmatchedWords = 0
        pendingParts = nil

        applyAutoLocaleIfNeeded()
    }

    /// Moves the cursor by whole lines, for "scroll up" / "scroll down".
    ///
    /// Lines rather than words because that is what a reader means by going
    /// back: the unit you re-read is a line, and landing mid-sentence would be
    /// worse than not moving. Blank lines are skipped — they are ad-lib space,
    /// not something to land on.
    func moveCursor(lines delta: Int) {
        guard !words.isEmpty, delta != 0 else { return }
        // Lines with words, not non-blank lines: a hint-only line is drawn
        // (not blank) but has nowhere on it to put the cursor.
        let populated = lines.filter { !$0.words.isEmpty }
        guard !populated.isEmpty else { return }

        let current = populated.lastIndex { line in
            (line.words.first?.id ?? 0) <= activeIndex
        } ?? 0
        let target = min(max(current + delta, 0), populated.count - 1)
        activeIndex = populated[target].words.first?.id ?? 0
        // A deliberate move, not recognition: snap the display cursor too.
        displayIndex = activeIndex
    }

    /// The normalized words at and just after the cursor, so a spoken command
    /// can be checked against what the script actually says next.
    func upcomingWords(_ count: Int) -> [String] {
        guard !words.isEmpty else { return [] }
        let start = min(max(activeIndex, 0), words.count - 1)
        return words[start..<min(start + count, words.count)].map(\.norm)
    }

    /// Hyphens and dashes that join the pieces of one written word.
    private static let hyphenCharacters: Set<Character> = ["-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}"]

    /// The normalized pieces of a hyphenated word, or empty when there are not
    /// at least two ("Kultur-" and "—" have none). The display keeps the word
    /// whole; only matching looks at the pieces (#36).
    static func hyphenParts(of token: String) -> [String] {
        let pieces = token.split(whereSeparator: { hyphenCharacters.contains($0) })
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
        return pieces.count >= 2 ? pieces : []
    }

    /// Whether a heard word may stand for one piece of a hyphenated script
    /// word: not a function word, and either three letters or more or a number.
    /// "the" in "state-of-the-art" or "e" in "e-mail" must not anchor anything.
    private func isUsablePart(_ piece: String) -> Bool {
        guard piece.count >= 3 || piece.allSatisfy(\.isNumber) else { return false }
        return !FunctionWords.contains(piece, locale: recognitionLocale)
    }

    /// Where the cursor has just passed a hyphenated word that was matched on
    /// one of its pieces: the pieces still to come. Hearing one of them next
    /// is the same word being finished, not a miss.
    private var pendingParts: (token: Int, next: Int)?

    static func normalize(_ s: String) -> String {
        let kept = s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" }
        return foldLatinDiacritics(kept)
    }

    /// Strips diacritics from Latin-script letters so an accented word matches
    /// its unaccented form — Portuguese "não" → "nao", Italian "è" → "e" and
    /// "più" → "piu", Croatian "će" → "ce", Polish "są" → "sa". The
    /// `FunctionWords` lists are all written unaccented and assume this folding;
    /// without it the per-language guard silently misses every accented function
    /// word, which is the most common word a Romance-language reader utters.
    ///
    /// Cyrillic is deliberately left untouched: there "й" and "ё" are distinct
    /// letters, not decorated vowels, so folding would wrongly merge "мой"/"мои"
    /// and "все"/"всё". The matcher compares normalized script against normalized
    /// speech, so folding one side folds both — real-word matches stay equal and
    /// only accented↔unaccented pairs newly collide, which is the intent.
    private static func foldLatinDiacritics(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            if ch.unicodeScalars.contains(where: isCyrillicScalar) {
                out.append(ch)
            } else {
                out += String(ch).folding(options: .diacriticInsensitive, locale: nil)
            }
        }
        return out
    }

    /// Cyrillic and its Supplement block (covers ru/uk/bg/sr-Cyrl and friends).
    private static func isCyrillicScalar(_ u: Unicode.Scalar) -> Bool {
        (0x0400...0x04FF).contains(u.value) || (0x0500...0x052F).contains(u.value)
    }

    func state(for index: Int) -> WordState {
        if index < displayIndex { return .spoken }
        if index == displayIndex { return .active }
        return .upcoming
    }

    /// A word is "common" if letting it match far ahead of the cursor risks the
    /// prompter lurching forward — hearing "the" should never skip ten words to
    /// reach a later "the". Common words can still match at or next to the
    /// cursor, which is where they land during normal sequential reading.
    ///
    /// Two independent sources, OR'd (`isCommon`):
    /// - **Common in this script** (`scriptWordFrequency` ≥ this threshold):
    ///   language-agnostic, no list needed. Catches a word that recurs in *this*
    ///   script — including ones no English list would know ("slide" in a talk
    ///   about slides; Croatian "se", "je", "da").
    /// - **A function word of the recognition language** (`FunctionWords`):
    ///   catches the words a reader utters reflexively ("the", "their", "which")
    ///   even when they appear only once in a short script — which frequency
    ///   alone misses, and which readers say constantly while ad-libbing.
    ///
    /// Neither alone is enough: a fixed English list guarded only English and
    /// missed script-specific recurrences; frequency alone missed one-off
    /// function words. Together they cover both.
    private static let commonWordMinOccurrences = 3

    /// Occurrence count per normalized word for the current script, built in
    /// `buildWords`. Drives the frequency half of `isCommon`.
    private var scriptWordFrequency: [String: Int] = [:]

    /// Whether `word` is guarded from matching or anchoring far ahead of the
    /// cursor — common in this script, or a function word of the recognition
    /// language.
    private func isCommon(_ word: String) -> Bool {
        if (scriptWordFrequency[word] ?? 0) >= Self.commonWordMinOccurrences { return true }
        return FunctionWords.contains(word, locale: recognitionLocale)
    }

    /// How far ahead of the cursor a common word is allowed to match.
    private static let fillerReach = 1
    /// The ordinary look-ahead, for someone reading roughly what is written.
    private static let window = 12
    /// The look-ahead once the reader has clearly gone off-script.
    private static let wideWindow = 60
    /// Unmatched heard words before the search widens to `wideWindow`. At a
    /// normal speaking pace this is about two seconds of speech that the
    /// script cannot account for.
    private static let missesBeforeWidening = 4
    /// ...and before it gives up on locality entirely and searches the rest
    /// of the script.
    private static let missesBeforeGlobal = 12

    /// Secondary guard on a far re-anchor, alongside `isCommon`. Frequency alone
    /// leaves a hole: a short filler-ish word that happens to appear only twice
    /// in the script (below `commonWordMinOccurrences`) is not "common", yet
    /// anchoring a fifty-word jump on "so" or "the" is exactly the runaway we are
    /// preventing — and "so" recurs precisely when a reader is ad-libbing, which
    /// is when the search is widened. So a far anchor also requires a word of at
    /// least this many characters. Distinctive words (the matcher's recovery
    /// path) are longer than this; short words re-anchor only within the window.
    private static let minimumAnchorLength = 4

    /// How many heard words in a row must have found nothing before a common
    /// word may be taken at a distance (see `acceptsLostCommonWord`): a single
    /// miss is covered by `fillerReach`; past the upper bound the reader is
    /// off-script, not mis-heard, and common words stay guarded as before.
    private static let lostRunForCommonWord = 2...6

    /// Extra words of distance allowed beyond the count of misses: a mishearing
    /// does not replace script words one for one — "ran. ledger reconciliation
    /// checks" was heard as "legend wrecking", four script words for two heard.
    private static let lostRunSlack = 2

    /// Whether a *common* word found `found - cursor` words ahead may still be
    /// taken because the reader has demonstrably just lost their place — a few
    /// words in a row matched nothing — rather than wandered off (#29).
    ///
    /// The recogniser mishears a run of script words ("ledger reconciliation" →
    /// "legend wrecking"), so the next correct word is usually a common one
    /// ("whether") up to four words past the cursor, and `fillerReach`
    /// refused it until a distinctive word arrived: 3–9 s of a frozen script,
    /// then a lurch. A common word is accepted here only when it cannot be
    /// confused with another: an exact match, the only occurrence of that word
    /// in the ordinary window, and no further ahead than the misses account
    /// for (`lost + lostRunSlack` words). That last bound is what keeps ad-lib
    /// and double-backs guarded: a couple of off-script words open this rule
    /// too, but only to a word a few places ahead, never across the window.
    private func acceptsLostCommonWord(_ word: String, found: Int, cursor: Int, lost: Int) -> Bool {
        guard Self.lostRunForCommonWord.contains(lost),
              found - cursor <= lost + Self.lostRunSlack,
              found - cursor < Self.window,
              words[found].norm == word else { return false }
        let end = min(words.count, cursor + Self.window)
        var occurrences = 0
        for k in cursor..<end where words[k].norm == word { occurrences += 1 }
        return occurrences == 1
    }

    /// Heard words that have found nothing since the cursor last moved.
    ///
    /// Drives the widening above. Skipping a sentence, paraphrasing a clause
    /// or being misheard all look the same from here: words arrive and none
    /// of them are in the window. Without this the cursor simply stops and
    /// waits forever for words that are never going to be said — the script
    /// sits still while the reader keeps talking, which is the worst failure
    /// this app has.
    private var unmatchedWords = 0

    /// How far ahead to look, given how lost we currently are.
    private var searchReach: Int {
        if unmatchedWords >= Self.missesBeforeGlobal { return words.count }
        if unmatchedWords >= Self.missesBeforeWidening { return Self.wideWindow }
        return Self.window
    }

    /// Advances `activeIndex` by fuzzy-matching heard words against a window
    /// of upcoming script words, so partial/garbled recognition results still
    /// move the cursor forward correctly.
    ///
    /// Expects only newly heard words — see `TranscriptDeltaTracker`. Passing a
    /// cumulative transcript repeatedly would re-scan consumed words and drive
    /// the cursor too far forward.
    func ingest(transcriptWords heard: [String]) {
        guard !words.isEmpty else { return }
        var cursor = activeIndex
        var considered = 0
        // Heard words in a row that found nothing, counting those from earlier
        // calls (words arrive about one per call). Reset by any advance.
        var lost = unmatchedWords
        var pending = pendingParts
        defer { pendingParts = pending }
        for rawWord in heard {
            let word = Self.normalize(rawWord)
            guard !word.isEmpty else { continue }
            // The rest of a hyphenated word the cursor has just passed: the
            // reader is still saying it. Not a match, and not a miss (#36).
            if let open = pending, open.token == cursor - 1, open.token < words.count {
                let parts = words[open.token].parts
                if open.next < parts.count,
                   let k = parts[open.next...].firstIndex(of: word) {
                    pending = k + 1 < parts.count ? (open.token, k + 1) : nil
                    continue
                }
            }
            // The pieces of one word come back to back: anything else heard
            // means the compound is finished (or abandoned).
            pending = nil
            considered += 1
            let limit = min(words.count, cursor + searchReach)
            var found = -1
            var matchedPart: Int?
            var j = cursor
            while j < limit {
                let nw = words[j].norm
                if !nw.isEmpty {
                    if nw == word
                        || (word.count > 3 && nw.hasPrefix(word))
                        || (nw.count > 3 && word.hasPrefix(nw)) {
                        found = j
                        break
                    }
                }
                if let k = words[j].parts.firstIndex(of: word), isUsablePart(word) {
                    found = j
                    matchedPart = k
                    break
                }
                j += 1
            }
            // A first piece of four letters or more also matches the joined
            // token by the prefix rule above; it is still the first piece.
            if found >= 0, matchedPart == nil {
                matchedPart = words[found].parts.firstIndex(of: word)
            }
            guard found >= 0 else { lost += 1; continue }
            if found - cursor > Self.fillerReach && isCommon(word),
               !acceptsLostCommonWord(word, found: found, cursor: cursor, lost: lost) {
                lost += 1
                continue
            }
            // Past the ordinary window this is no longer sequential reading —
            // it is a re-anchor after a deviation, and it needs a word
            // distinctive enough to be worth trusting. Anchoring a fifty-word
            // jump on a word that recurs through the script ("slide" in a talk
            // about slides) or on a short filler-ish word ("so", "the") is how a
            // prompter runs away from its reader. A far re-anchor is only allowed
            // on a word that is neither common in this script nor too short.
            if found - cursor > Self.window,
               isCommon(word) || word.count < Self.minimumAnchorLength {
                lost += 1
                continue
            }
            cursor = found + 1
            lost = 0
            if let k = matchedPart, k + 1 < words[found].parts.count {
                pending = (found, k + 1)
            } else {
                pending = nil
            }
        }
        if cursor > activeIndex {
            activeIndex = min(cursor, words.count - 1)
            unmatchedWords = 0
        } else {
            unmatchedWords += considered
        }
    }

    /// Forgets how lost the matcher was. For anything that moves the cursor
    /// deliberately — a restart, a drag, a voice command — since the reader
    /// has just said where they are.
    func resyncMatcher() {
        unmatchedWords = 0
        pendingParts = nil
    }

    /// Mark Twain, "Advice to Youth" (1882) — a real speech, and one written
    /// to be *said* rather than read, which is what this app is for. Long
    /// enough to scroll properly, funny enough that testing it repeatedly is
    /// no hardship, and firmly in the public domain. It replaced a script
    /// that explained the app to itself, which demonstrated nothing about
    /// reading aloud; the "?" guide and the first-run voice-command tip carry
    /// the onboarding instead.
    static let defaultScript = """
    Being told I would be expected to talk here, I inquired what sort of a talk I ought to make. They said it should be something suitable to youth — something didactic, instructive, or something in the nature of good advice.

    Very well. I have a few things in my mind which I have often longed to say for the instruction of the young; for it is in one's tender early years that such things will best take root and be most enduring and most valuable.

    First, then. I will say to you, my young friends — and I say it beseechingly, urgingly —

    Always obey your parents, when they are present. This is the best policy in the long run, because if you don't they will make you. Most parents think they know better than you do, and you can generally make more by humoring that superstition than you can by acting on your own better judgment.

    Be respectful to your superiors, if you have any, also to strangers, and sometimes to others. If a person offend you, and you are in doubt as to whether it was intentional or not, do not resort to extreme measures; simply watch your chance and hit him with a brick.

    — Mark Twain, "Advice to Youth", 1882
    """
}
