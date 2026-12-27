import XCTest
@testable import Cue

/// Speaker hints in [square brackets]: the parser, and how a hint stays out of
/// everything the matcher, cursor and layout do.
final class SpeakerHintsTests: XCTestCase {

    private func makeState(_ script: String) -> TeleprompterState {
        let state = TeleprompterState()
        state.scriptText = script
        state.buildWords()
        return state
    }

    // MARK: - Parser

    func testOrdinaryLineIsAllSpoken() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "hello there world"),
                       [.spoken("hello"), .spoken("there"), .spoken("world")])
    }

    func testBracketedTextIsOneHintTokenPerWord() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "[scene 1 part 1]"),
                       [.hint("[scene"), .hint("1"), .hint("part"), .hint("1]")])
    }

    func testHintTouchingAWordSplitsWithoutASpace() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "hello[pause]"),
                       [.spoken("hello"), .hint("[pause]")])
    }

    func testHintBetweenWordsLeavesThemSpoken() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "hello [pause] world"),
                       [.spoken("hello"), .hint("[pause]"), .spoken("world")])
    }

    func testNestedBracketsCountAsOneHint() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "a [note [loudly] here] b"),
                       [.spoken("a"), .hint("[note"), .hint("[loudly]"), .hint("here]"), .spoken("b")])
    }

    func testUnclosedOpeningBracketIsOrdinarySpokenText() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "hello [world this is still spoken"),
                       [.spoken("hello"), .spoken("[world"), .spoken("this"), .spoken("is"),
                        .spoken("still"), .spoken("spoken")],
                       "A stray bracket must not silence the rest of the script")
    }

    func testStrayBracketDoesNotSwallowALaterClosedHint() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "hello [world [pause] again"),
                       [.spoken("hello"), .spoken("[world"), .hint("[pause]"), .spoken("again")])
    }

    func testStrayClosingBracketStaysSpoken() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "a ] b [c]"),
                       [.spoken("a"), .spoken("]"), .spoken("b"), .hint("[c]")])
    }

    func testLineOfHintAndPunctuationIsAllHint() {
        let tokens = SpeakerHints.tokens(inLine: "[Scene 1].")
        XCTAssertEqual(tokens, [.hint("[Scene"), .hint("1]"), .hint(".")])
        let hasSpoken = tokens.contains { token in
            if case .spoken = token { return true }
            return false
        }
        XCTAssertFalse(hasSpoken, "A line with a hint and no spoken fragment with a letter or digit is all hints")
    }

    func testLeadingDashOnAHintOnlyLineIsAHint() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "- [beat]"), [.hint("-"), .hint("[beat]")])
    }

    func testPunctuationAfterAHintIsNotSpeech() {
        // Amendment 2: the "." was created by splitting at the bracket.
        XCTAssertEqual(SpeakerHints.tokens(inLine: "Thank you [bow]."),
                       [.spoken("Thank"), .spoken("you"), .hint("[bow]"), .hint(".")])
    }

    func testFreeStandingDashWithoutAHintStaysASpokenWord() {
        let tokens = SpeakerHints.tokens(inLine: "First, then. I will say it — and that is all")
        XCTAssertTrue(tokens.contains(.spoken("—")))
    }

    func testEmptyLineHasNoTokens() {
        XCTAssertEqual(SpeakerHints.tokens(inLine: "   "), [])
    }

    // MARK: - spokenText

    func testSpokenTextRemovesHintsAndKeepsLineBreaks() {
        XCTAssertEqual(SpeakerHints.spokenText(of: "hello [pause] world\n[scene 1]\nbye"),
                       "hello world\n\nbye")
    }

    func testSpokenTextNormalisesCRLFAndCR() {
        XCTAssertEqual(SpeakerHints.spokenText(of: "a [x]\r\nb\rc [y]"), "a\nb\nc")
    }

    func testSpokenTextOfPlainTextKeepsLinesAndBlanks() {
        XCTAssertEqual(SpeakerHints.spokenText(of: "hello world\n\nagain"), "hello world\n\nagain")
    }

    // MARK: - TeleprompterState

    func testHintOnlyLineAddsNoWords() {
        let state = makeState("one [scene 1 part 1] two\n[pause]\nthree")
        XCTAssertEqual(state.words.map(\.raw), ["one", "two", "three"])
        XCTAssertEqual(state.words.map(\.id), [0, 1, 2])
        XCTAssertEqual(state.lines.count, 3)
        XCTAssertEqual(state.lines[0].words.map(\.raw), ["one", "two"])
        // A hint-only line is drawn, not blank — but holds no words.
        XCTAssertFalse(state.lines[1].isBlank)
        XCTAssertTrue(state.lines[1].words.isEmpty)
        XCTAssertEqual(state.lines[1].tokens.count, 1)
        if case .hint("[pause]") = state.lines[1].tokens[0].kind {} else {
            XCTFail("expected the line's only token to be the hint [pause]")
        }
        XCTAssertEqual(state.lines[2].words.map(\.raw), ["three"])
    }

    func testWhitespaceLineIsStillBlank() {
        let state = makeState("one\n   \ntwo")
        XCTAssertEqual(state.lines.count, 3)
        XCTAssertTrue(state.lines[1].isBlank)
        XCTAssertTrue(state.lines[1].tokens.isEmpty)
    }

    func testTrailingHintOnlyLineIsKept() {
        let state = makeState("one\n[beat]\n\n")
        XCTAssertEqual(state.lines.count, 2, "Trailing blank lines are trimmed; a hint-only line is not blank")
        XCTAssertEqual(state.lines[1].tokens.count, 1)
    }

    func testTokenIdsArePositionsInTheLineAndWordIdsStayFlat() {
        let state = makeState("one [two three] four")
        let line = state.lines[0]
        XCTAssertEqual(line.tokens.map(\.id), [0, 1, 2, 3])
        guard case .word(let one) = line.tokens[0].kind,
              case .word(let four) = line.tokens[3].kind else {
            return XCTFail("expected spoken words at both ends of the line")
        }
        // A word's own id is its index in the flat list, not its token position.
        XCTAssertEqual(one.id, 0)
        XCTAssertEqual(four.id, 1)
        XCTAssertEqual(state.words.map(\.raw), ["one", "four"])
        XCTAssertEqual(state.words.map(\.id), [0, 1])
    }

    func testWordIdsStayContiguousAcrossHintOnlyLines() {
        let state = makeState("one [a]\n[b]\ntwo three")
        XCTAssertEqual(state.words.map(\.raw), ["one", "two", "three"])
        XCTAssertEqual(state.words.map(\.id), [0, 1, 2])
        XCTAssertEqual(state.lines.flatMap { $0.words }.map(\.id), [0, 1, 2])
        XCTAssertTrue(state.lines[1].words.isEmpty)
    }

    func testWordCountIgnoresHints() {
        XCTAssertEqual(TeleprompterState.wordCount(in: "hello [pause] world"), 2)
        XCTAssertEqual(TeleprompterState.wordCount(in: "[scene 1]\nhello world"), 2)
        XCTAssertEqual(TeleprompterState.wordCount(in: "[Scene 1]."), 0)
        XCTAssertEqual(TeleprompterState.wordCount(in: "Thank you [bow]."), 2)
    }

    func testWordCountMatchesWordsOnCRLFWithAnUnclosedBracket() {
        // Amendment 3: spokenText normalises CRLF itself and shares the line
        // splitter with buildWords; an unclosed "[" is spoken text, not a hint.
        let script = "one two [three\r\nfour five\r\n[six seven"
        let state = makeState(script)
        XCTAssertEqual(state.words.map(\.raw), ["one", "two", "[three", "four", "five", "[six", "seven"])
        XCTAssertEqual(TeleprompterState.wordCount(in: script), state.words.count)
    }

    // MARK: - Matcher

    func testMatcherAdvancesAcrossAHintLine() {
        let state = makeState("first word here\n[pause now]\nnext sentence follows")
        XCTAssertEqual(state.words.map(\.raw), ["first", "word", "here", "next", "sentence", "follows"])
        state.ingest(transcriptWords: ["first"])
        state.ingest(transcriptWords: ["word"])
        state.ingest(transcriptWords: ["here"])
        XCTAssertEqual(state.words[state.activeIndex].raw, "next",
                       "The cursor must move from the last word before the hint line to the first word after it")
        state.ingest(transcriptWords: ["next"])
        state.ingest(transcriptWords: ["sentence"])
        state.ingest(transcriptWords: ["follows"])
        XCTAssertEqual(state.activeIndex, state.words.count - 1)
    }

    func testHearingTheHintWordsDoesNotMoveTheCursor() {
        // Amendment 8: the hint words appear nowhere else in the script, so a
        // match could only have come from the hint.
        let state = makeState("echo signal\n[banjo zebra]\nchorus line")
        XCTAssertEqual(state.words.map(\.raw), ["echo", "signal", "chorus", "line"])
        state.ingest(transcriptWords: ["banjo"])
        state.ingest(transcriptWords: ["zebra"])
        XCTAssertEqual(state.activeIndex, 0, "Hints are never spoken, so hearing them must not move the cursor")
        state.ingest(transcriptWords: ["echo"])
        state.ingest(transcriptWords: ["banjo"])
        state.ingest(transcriptWords: ["signal"])
        XCTAssertEqual(state.words[state.activeIndex].raw, "chorus",
                       "A hint word heard between spoken words must not change where the matcher is")
    }

    // MARK: - moveCursor

    func testMoveCursorSkipsHintOnlyLines() {
        let state = makeState("line one alpha\n[beat]\nline two beta\nline three gamma")
        XCTAssertEqual(state.words.map(\.raw),
                       ["line", "one", "alpha", "line", "two", "beta", "line", "three", "gamma"])
        state.moveCursor(lines: 1)
        XCTAssertEqual(state.activeIndex, 3, "Forward must land on the next line with words, not the hint line")
        state.moveCursor(lines: 1)
        XCTAssertEqual(state.activeIndex, 6)
        state.moveCursor(lines: -1)
        XCTAssertEqual(state.activeIndex, 3, "Back must skip the hint-only line too")
        state.moveCursor(lines: -1)
        XCTAssertEqual(state.activeIndex, 0)
    }

    func testMoveCursorDoesNotLandOnALeadingHintLine() {
        let state = makeState("[scene 1]\nfirst line\nsecond line")
        XCTAssertEqual(state.words.map(\.raw), ["first", "line", "second", "line"])
        state.moveCursor(lines: -1)
        XCTAssertEqual(state.activeIndex, 0)
        XCTAssertEqual(state.words[state.activeIndex].raw, "first")
    }

    // MARK: - Direction

    func testRTLScriptWithEnglishHintsStaysRightToLeft() {
        // The hint has more Latin letters than the script has Arabic ones, so
        // counting hints would tip the direction left to right.
        let state = makeState("مرحبا [and now look directly at the camera and smile] بكم")
        XCTAssertEqual(state.words.map(\.raw), ["مرحبا", "بكم"])
        XCTAssertTrue(state.isRightToLeft)
    }

    func testDirectionFallsBackToTheWholeTextWhenNothingIsSpoken() {
        let arabicOnly = makeState("[ملاحظة مهمة]")
        XCTAssertTrue(arabicOnly.words.isEmpty)
        XCTAssertTrue(arabicOnly.isRightToLeft, "Nothing spoken: direction falls back to the whole text")
        let englishOnly = makeState("[look at the camera]")
        XCTAssertTrue(englishOnly.words.isEmpty)
        XCTAssertFalse(englishOnly.isRightToLeft)
    }

    // MARK: - Hint-only line layout (amendment 5)

    func testEnglishHintOnlyLineInAnRTLScriptLaysOutLeftToRightOnTheRightEdge() {
        let state = makeState("مرحبا بكم\n[look at the camera]")
        XCTAssertTrue(state.isRightToLeft)
        let hintLine = state.lines[1]
        XCTAssertTrue(hintLine.words.isEmpty)
        let layout = PrompterView.lineLayout(
            for: hintLine, textAlignment: .leading, scriptIsRightToLeft: state.isRightToLeft)
        XCTAssertFalse(layout.rightToLeft)
        XCTAssertEqual(layout.alignment, .trailing,
                       "Leading in a right-to-left script is the right edge; an unmirrored row gets the physical trailing alignment")
    }

    func testOtherAlignmentsOfAnLTRHintOnlyLineInAnRTLScript() {
        let state = makeState("مرحبا بكم\n[look at the camera]")
        let line = state.lines[1]
        XCTAssertEqual(PrompterView.lineLayout(for: line, textAlignment: .center, scriptIsRightToLeft: true).alignment, .center)
        XCTAssertEqual(PrompterView.lineLayout(for: line, textAlignment: .trailing, scriptIsRightToLeft: true).alignment, .leading)
        XCTAssertEqual(PrompterView.lineLayout(for: line, textAlignment: .justified, scriptIsRightToLeft: true).alignment, .justified)
        XCTAssertFalse(PrompterView.lineLayout(for: line, textAlignment: .justified, scriptIsRightToLeft: true).rightToLeft)
    }

    func testSpokenLineInAnRTLScriptKeepsTheScriptDirectionAndAlignment() {
        let state = makeState("مرحبا بكم [look at the camera]")
        let line = state.lines[0]
        let layout = PrompterView.lineLayout(for: line, textAlignment: .leading, scriptIsRightToLeft: true)
        XCTAssertTrue(layout.rightToLeft)
        XCTAssertEqual(layout.alignment, .leading)
    }

    func testArabicHintOnlyLineInAnRTLScriptStaysRightToLeft() {
        let state = makeState("مرحبا بكم\n[ملاحظة مهمة]")
        let line = state.lines[1]
        let layout = PrompterView.lineLayout(for: line, textAlignment: .leading, scriptIsRightToLeft: true)
        XCTAssertTrue(layout.rightToLeft)
        XCTAssertEqual(layout.alignment, .leading)
    }

    func testHintOnlyLineInAnLTRScriptKeepsLeftToRight() {
        let state = makeState("hello world\n[look at the camera]")
        let line = state.lines[1]
        let layout = PrompterView.lineLayout(for: line, textAlignment: .leading, scriptIsRightToLeft: false)
        XCTAssertFalse(layout.rightToLeft)
        XCTAssertEqual(layout.alignment, .leading)
    }

    // MARK: - Language detection

    func testLanguageDetectionIgnoresHints() {
        let suite = "speaker-hints-\(UUID().uuidString)"
        let state = TeleprompterState(settings: PrompterSettingsStore(defaults: UserDefaults(suiteName: suite)!))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        state.recognitionLocale = "en-US"
        state.scriptText = "Oi, pessoal! Hoje eu trouxe três dicas simples para quem tem medo de falar em público. A primeira é respirar antes de começar. "
            + "[and now take a deep breath, smile at the camera and remember to speak slowly and clearly for everyone in the room]"
        state.applyAutoLocaleIfNeeded()
        XCTAssertTrue(state.recognitionLocale.hasPrefix("pt"), "got \(state.recognitionLocale)")
    }

    func testAMarkdownLinkAddressIsNotSpoken() {
        XCTAssertEqual(SpeakerHints.spokenText(of: "see [the docs](https://example.com) today"), "see today")
    }

    func testAnAsideAfterAHintIsStillSpoken() {
        XCTAssertEqual(SpeakerHints.spokenText(of: "[pause](really) yes"), "(really) yes")
    }
}
