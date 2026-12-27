import Foundation

/// Speaker hints in [square brackets].
///
/// Text in square brackets is a note to the speaker — `[pause]`, `[scene 1]`,
/// `[look at the camera]` — shown on the prompter in italics so the speaker
/// can see it, but never spoken, never matched against the voice, and never
/// counted as words. Hints stay out of `TeleprompterState.words` altogether,
/// so the matcher, cursor, highlight, reading line, VisualLines ("scroll up"),
/// progress and timing never see them.
///
/// This is the pure text layer: one typed line to ordered tokens, and a whole
/// script to its spoken text. No UI, no state.
enum SpeakerHints {

    /// One piece of a typed line, in display order: a word the speaker says,
    /// or a hint word (a note in brackets, or punctuation left beside a
    /// bracket that is not speech).
    enum Token: Equatable {
        case spoken(String)
        case hint(String)
    }

    /// Splits a script into lines, normalising CRLF and lone CR first.
    /// Splitting CRLF on a newline character set would treat each "\r\n" as
    /// two breaks and invent a blank line between every line of a
    /// Windows-authored or imported file. Shared with `buildWords` and
    /// `spokenText` so the two always agree on where the lines are.
    static func lines(of script: String) -> [String] {
        script
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    /// One typed line → its tokens, in display order, whitespace-split.
    ///
    /// - `[` … `]` closed on the same line is a hint; nesting is counted, so
    ///   `[note [loudly] here]` is one hint.
    /// - An unclosed `[` is ordinary spoken text: a stray bracket must not
    ///   silence the rest of the script.
    /// - A spoken fragment beside a bracket with no letter or digit in it
    ///   (`"Thank you [bow]."` → `"."`, `"- [beat]"` → `"-"`) is not speech
    ///   and becomes a hint token. So a line with a hint and no spoken
    ///   fragment containing a letter or digit (`"[Scene 1]."`) is all hints,
    ///   while a free-standing "—" on a line without hints stays a word.
    static func tokens(inLine line: String) -> [Token] {
        let parts = fragments(in: line)
        let hasHint = parts.contains { $0.isHint }
        var tokens: [Token] = []
        for part in parts {
            let words = part.text.split(whereSeparator: { $0.isWhitespace })
            let isHint = part.isHint
                || (hasHint && !part.text.contains(where: { $0.isLetter || $0.isNumber }))
            tokens.append(contentsOf: words.map { isHint ? .hint(String($0)) : .spoken(String($0)) })
        }
        return tokens
    }

    /// The script with its hints removed and its line breaks kept — one line
    /// per typed line, blank lines included. CRLF and lone CR are normalised
    /// here, through the same line splitter as `buildWords`.
    ///
    /// Spoken tokens are joined with single spaces, so splitting the result on
    /// whitespace gives back exactly those tokens — which is what keeps
    /// `TeleprompterState.wordCount` equal to `words.count`.
    static func spokenText(of script: String) -> String {
        lines(of: script).map { line in
            tokens(inLine: line).compactMap { token in
                guard case .spoken(let word) = token else { return nil }
                return word
            }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    // MARK: - Line scanning

    /// A stretch of the typed line: text between brackets (spoken) or a
    /// bracketed `[` … `]` hint, inclusive.
    private struct Fragment {
        let text: String
        let isHint: Bool
    }

    /// Splits a line into alternating spoken and hint fragments. A `[` with no
    /// matching `]` on the same line is ordinary text, and scanning carries on
    /// after it so a stray bracket cannot swallow a later, properly closed
    /// hint.
    private static func fragments(in line: String) -> [Fragment] {
        var fragments: [Fragment] = []
        var spoken = ""
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == "[", let close = closingBracket(in: line, from: index) {
                if !spoken.isEmpty {
                    fragments.append(Fragment(text: spoken, isHint: false))
                    spoken = ""
                }
                let end = linkAddressEnd(in: line, after: close) ?? close
                fragments.append(Fragment(text: String(line[index...end]), isHint: true))
                index = line.index(after: end)
                continue
            }
            spoken.append(character)
            index = line.index(after: index)
        }
        if !spoken.isEmpty {
            fragments.append(Fragment(text: spoken, isHint: false))
        }
        return fragments
    }

    /// The `)` ending a Markdown link address written straight after the `]`
    /// at `close`, or nil. Only something that reads as an address counts, so
    /// an aside in round brackets after a hint is still spoken.
    private static func linkAddressEnd(in line: String, after close: String.Index) -> String.Index? {
        let open = line.index(after: close)
        guard open < line.endIndex, line[open] == "(",
              let end = line[open...].firstIndex(of: ")") else { return nil }
        let address = line[line.index(after: open)..<end]
        let looksLikeAddress = address.contains("://") || address.hasPrefix("mailto:")
            || address.hasPrefix("www.") || address.hasPrefix("#")
        return looksLikeAddress && !address.contains(where: { $0.isWhitespace }) ? end : nil
    }

    /// The `]` that closes the `[` at `open`, counting nested brackets, or nil
    /// when the line ends first — an unclosed `[` is ordinary text.
    private static func closingBracket(in line: String, from open: String.Index) -> String.Index? {
        var depth = 0
        var index = open
        while index < line.endIndex {
            switch line[index] {
            case "[": depth += 1
            case "]":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index = line.index(after: index)
        }
        return nil
    }
}
