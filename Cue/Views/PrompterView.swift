import SwiftUI
import Combine

/// The prompter.
///
/// Design brief: behave like a first-party capture app. The content is the
/// script and the speaker's face, so the chrome defers to it — translucent
/// materials rather than opaque slabs, one accent colour used only where it
/// carries meaning. Nothing in the chrome fades or hides: the status readout
/// and the take controls stay where they are for the whole take.
struct PrompterView: View {
    @ObservedObject var state: TeleprompterState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// A leader that sweeps is exactly what this setting exists to suppress.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Drives the leader's sweeping hand. Set once on appear; the animation
    /// runs on the render server, deliberately not from `tick()` — driving it
    /// there would pin the display link at full rate and undo the work that
    /// stopped the prompter animating when nothing moves.
    @State private var leaderSweeping = false

    @StateObject private var speech = SpeechTracker()
    @ObservedObject private var downloads = SpeechModelDownloads.shared
    @StateObject private var camera = CameraController()

    @State private var wordFrames: [Int: CGRect] = [:]
    /// Per-frame scroll state, held by reference so writing it does not
    /// invalidate this view. See `ScrollState` — `@State` stores without
    /// subscribing, which is the whole point.
    @State private var scroll = ScrollState()
    /// The live reading-line position, for the ticker — see the `onChange`
    /// that maintains it.
    @State private var errorMessage: String?
    @State private var errorWorkItem: DispatchWorkItem?
    /// A neutral confirmation — currently only "take saved" — kept separate
    /// from `errorMessage` so success never renders in the failure colour.
    @State private var noticeMessage: String?
    @State private var noticeWorkItem: DispatchWorkItem?
    @State private var showingDownload = false
    /// The icon for `noticeMessage`: a tick for something done, an arrow
    /// while a language downloads.
    @State private var noticeIcon = "checkmark.circle.fill"
    @State private var showSettings = false
    /// Speaking time only — paused stretches are excluded so the measured pace
    /// reflects time actually spent talking.
    @State private var clock = SpeakingClock()
    /// Re-read once a second to refresh the timing readout. The 60 fps ticker
    /// already redraws this view, so this only exists to change at 1 Hz.
    @State private var displayNow = Date()
    /// When the pre-roll countdown ends, or nil when none is running.
    @State private var countdownDeadline: Date?
    /// Set when Record is tapped while listening hasn't started yet, so
    /// recording begins the moment listening actually does (after any
    /// pre-roll) instead of needing a second tap.
    @State private var pendingRecordOnListen = false
    /// Drives where the take controls live. Sizes still come from the
    /// `GeometryReader`; this is only used to decide *which* edge, which
    /// geometry can't tell us — both landscapes are the same shape.
    @State private var interfaceOrientation: UIInterfaceOrientation = .portrait
    /// Landscape vs portrait, read from the layout itself. The scene's
    /// `interfaceOrientation` is authoritative for *which* landscape but not
    /// for *when*: `UIDevice.orientationDidChangeNotification` fires before
    /// the scene has rotated, so reading it there could latch a stale value
    /// with nothing scheduled to correct it — the chrome then kept its
    /// landscape rail after a rotation back to portrait, leaving the take
    /// controls off the screen entirely.
    @State private var isLandscapeLayout = false
    /// Chrome hides itself during a take and returns on a tap.
    /// Grows the handle while it's being dragged, so it's obvious what moved.
    @State private var isDraggingLine = false
    /// True only while a finger is actively dragging the script. Scrolling
    /// works at any time — listening or not — rather than needing a mode, so
    /// this just suppresses the auto-follow logic for the moment of the drag
    /// itself instead of gating the gesture.
    @State private var isDraggingScript = false
    /// Intercepts spoken commands before the matcher sees the words.
    @State private var commandDetector = VoiceCommandDetector()
    /// Shown once, the first time a take starts: voice commands are otherwise
    /// invisible — nothing on screen suggests the prompter takes instructions.
    @State private var showVoiceTip = false
    @State private var voiceTipWorkItem: DispatchWorkItem?
    private let tips = FirstRunTips()

    /// The take controls' circles in portrait, and the width each one claims
    /// in the shared control row — wide enough for the caption beneath it.
    static let takeButtonSize: CGFloat = 52
    static let takeButtonSlot: CGFloat = 64
    /// The same circles in the landscape rail, which has less room.
    static let railButtonSize: CGFloat = 42
    /// Camera / settings / exit. 44pt because that is the smallest thing a
    /// finger reliably hits, and these are pressed with the phone at arm's
    /// length on a rig rather than held close. They were 34.
    static let glassButtonSize: CGFloat = 44
    /// Gap between those three. They sit next to the screen edge and next to
    /// each other, and "exit" beside "settings" is a bad pair to mis-hit.
    static let glassButtonGap: CGFloat = 10
    /// Spacing between the take buttons in the phone strip. Four circles share
    /// it now, so it has to fit the narrowest phone: portrait, 4 × 52 + 3 × 36
    /// = 316pt of a 393pt picture and of the 375pt screen the 16:9 fallback
    /// floats the same row over (29.5pt clear a side); landscape, 4 × 42 + 3 ×
    /// 16 = 216pt of the picture height, which is 393pt less the strips'
    /// insets. Neither needs tightening, so these are the original gaps.
    static let stripRowSpacing: CGFloat = 36
    static let stripColumnSpacing: CGFloat = 16

    static let railWidth: CGFloat = 56
    /// Breathing room for the rail on a screen edge with no cutout of its own.
    static let edgeGap: CGFloat = 16
    /// The single accent. Used for the current word, the primary action and
    /// live values — nothing decorative, so it always means something.
    static let accent = Color(red: 1.0, green: 0.72, blue: 0.23)
    /// The ground the whole app sits on. A barely-cool near-black rather than
    /// pure black, so the amber reads as light being emitted rather than as a
    /// brand colour laid on top of nothing.
    ///
    /// It is a real trade, not a free one. Pure black on OLED is *off pixels*:
    /// deeper contrast for reading in peripheral vision, and less light thrown
    /// onto the speaker's face in a dark room — which matters for an app you
    /// point a camera at yourself with. Judge any change here on a device in
    /// the dark, never on a screenshot.
    static let ground = Color(red: 0x07 / 255, green: 0x09 / 255, blue: 0x0C / 255)

    private var isLandscape: Bool { isLandscapeLayout }
    /// `landscapeLeft` puts the edge that was the bottom in portrait on the
    /// left of the screen, so the controls follow it there and stay under the
    /// same thumb.
    private var railOnLeading: Bool { interfaceOrientation == .landscapeLeft }
    /// A take is running, so the chrome is allowed to get out of the way.
    private var takeIsLive: Bool { state.isListening || camera.isRecording }

    /// Held in a `@StateObject` rather than built inline: a publisher created
    /// as a `let` on a `View` struct is re-allocated every time SwiftUI
    /// re-initialises that struct.
    @StateObject private var ticker = PrompterTicker()

    /// How close the offset has to get to its target before it stops being
    /// worth a state write. The smoothing below is exponential and therefore
    /// approaches its target without ever arriving; writing the result every
    /// frame regardless re-evaluated the whole prompter — every word view
    /// included — 60 times a second, forever, long after the movement had
    /// become invisible. Below this the offset snaps once and goes quiet.
    private static let settleThreshold: CGFloat = 0.05
    /// Exponential-smoothing time constant, in seconds: the scroll closes
    /// ~63% of its remaining distance every `smoothingTau`.
    ///
    /// The step used to be a flat `gap * 0.12` per *frame*, which made the
    /// speed a function of the refresh rate — the same scroll ran at one
    /// speed on a 60 Hz panel, twice that on a 120 Hz one, and half of it in
    /// Low Power Mode. It is now frame-rate independent on every device.
    ///
    /// It exists only to animate *jumps* — a restart, a rotation, the end of
    /// a drag. 0.05 takes the edge off a jump (~95% closed in 0.15s) without
    /// putting an eighth of a second between the reader and the script.
    private static let smoothingTau: CGFloat = 0.05
    /// Light output smoothing for the normal (following) path, in seconds.
    ///
    /// `smoothingTau` eases *jumps*; this is a much smaller filter that takes
    /// the edge off the reading position's own motion, so its velocity changes
    /// read as a glide rather than a lurch.
    private static let followTau: CGFloat = 0.03
    /// Past this many words the cursor did not advance — it re-anchored (an
    /// off-script recovery, a restart, a drag, a voice command). Walking there
    /// at speaking pace would take as long as reading it, so the reading
    /// position snaps. Normal recognition bursts (a handful of words) fall
    /// under this and are smoothed instead.
    private static let wordSnapDistance: Double = 16
    /// Exponential time constant for the reading position's glide toward the
    /// cursor, in seconds. Small enough that the active word stays within a
    /// word of the cursor, large enough to smooth recognition's jitter.
    private static let readingTau: Double = 0.25
    /// How far below the safe area the reading line may sit at its highest,
    /// as a multiple of the script's type size. A row is about 1.2x the type
    /// size and the active word is centred on the line, so a little over half
    /// of that keeps the word clear of the Dynamic Island rather than tucked
    /// behind it.
    private static let readingLineClearance: CGFloat = 0.75
    /// The side panel's width: min(340, half the picture) on a phone, and
    /// min(380, today's width) on iPad and Mac. The phone panel sits on the
    /// picture's strip side, so the camera-side half of the script — the
    /// reading line included — stays visible and live while a setting is
    /// changed. On iPad and Mac it keeps today's side, opposite the rail; in
    /// portrait it is also capped at 0.6 of the screen width (the old 62%
    /// rule was wider than a centred form sheet should be on an iPad).
    ///
    /// From live geometry, not `UIScreen`: the picture is not the screen any
    /// more. The result excludes the safe inset the panel adds on its outer
    /// edge.
    private func settingsPanelWidth(frame: PrompterFrame, insets: EdgeInsets) -> CGFloat {
        if usesPictureFrame {
            // Narrower on a no-strip phone, where it is inset past the
            // buttons and must still leave the script's column alone.
            return min(frame.isFallback ? 300 : 340, frame.picture.width * 0.5)
        }
        let picture = frame.picture
        let keep = picture.width * 0.38
        let today: CGFloat
        if railOnLeading {
            // Panel on the trailing edge.
            today = frame.fullSize.width - picture.minX - keep - insets.trailing
        } else {
            today = picture.maxX - keep - insets.leading
        }
        let cap = frame.isLandscape ? 380 : min(380, 0.6 * frame.fullSize.width)
        // Never narrower than a usable slider row, even in Slide Over.
        return max(min(cap, max(0, today)), min(280, frame.fullSize.width))
    }

    /// How tall the side panel is. On iPad and Mac in portrait it has to stop
    /// above the bottom control bar: a stated reserve, never a measurement,
    /// like the other chrome constants. The tallest bar — status, timing, the
    /// take captions and the home-indicator inset — is about 162pt. The
    /// safe-area top is also excluded so the panel's header clears it.
    private static let portraitBarReserve: CGFloat = 180

    /// Top padding of the panel: the safe-area top on iPad and Mac, so the
    /// header never sits under the window's title area. A phone in landscape
    /// has no top inset (the notch is on a side), so it is zero there.
    private func panelTopPadding(frame: PrompterFrame, insets: EdgeInsets) -> CGFloat {
        usesPictureFrame ? 0 : insets.top
    }

    private func settingsPanelHeight(frame: PrompterFrame, insets: EdgeInsets) -> CGFloat {
        let top = panelTopPadding(frame: frame, insets: insets)
        if usesPictureFrame || frame.isLandscape {
            return max(0, frame.fullSize.height - top)
        }
        return max(0, frame.fullSize.height - top - Self.portraitBarReserve)
    }

    /// Which edge the side panel sits on. A phone puts it on the strip side
    /// (the edge away from the camera), so the take buttons stay visible and
    /// usable; iPad and Mac keep today's side, opposite the rail
    /// (`railOnLeading ? .trailing : .leading`, which is leading in portrait
    /// because there is no rail there).
    private func panelOnLeading(frame: PrompterFrame) -> Bool {
        usesPictureFrame ? railOnLeading : !railOnLeading
    }

    /// How far the panel is inset from the screen edge on its outer side. On
    /// a phone it clears the strip, so the take buttons stay usable
    /// (amendment 6); on iPad and Mac it clears the safe area, so nothing on
    /// the panel's outer edge is clipped.
    private func panelOuterPadding(frame: PrompterFrame, insets: EdgeInsets, onLeading: Bool) -> CGFloat {
        let safe = onLeading ? insets.leading : insets.trailing
        if usesPictureFrame {
            let strip = onLeading
                ? frame.picture.minX
                : frame.fullSize.width - frame.picture.maxX
            // With no strip (16:9, such as the SE) the take buttons float
            // on this edge, so keep the room a strip would have given them.
            return frame.isFallback ? safe + PrompterFrame.landscapeMinStrip : max(strip, safe)
        }
        return safe
    }

    /// Whether this device gets the picture frame (iPhone only).
    private var usesPictureFrame: Bool {
        PrompterFrame.usesPictureFrame(idiom: UIDevice.current.userInterfaceIdiom)
    }

    /// The one frame for this render, from live geometry: the full size is
    /// `geo.size` plus the safe-area insets, because the prompter's container
    /// ignores the safe area. Never from the latched `isLandscapeLayout`,
    /// which is written one pass late.
    private func makeFrame(geo: GeometryProxy, insets: EdgeInsets) -> PrompterFrame {
        let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                          height: geo.size.height + insets.top + insets.bottom)
        return usesPictureFrame
            ? PrompterFrame.make(fullSize: full, safeArea: insets, railOnLeading: railOnLeading)
            : PrompterFrame.fullScreen(fullSize: full, safeArea: insets, railOnLeading: railOnLeading)
    }

    /// Everything the script path needs, in the script's own coordinate
    /// space. On a phone that space spans the full screen width and the
    /// picture's height (x 0..full width, y and height = the picture), so a
    /// column moved toward the camera can use the black band beside the
    /// picture while the vertical layout stays in picture space. On iPad and
    /// Mac it is the full screen.
    private struct ScriptSpace {
        /// The script's frame and clip.
        let size: CGSize
        /// What the reading line has to clear at its highest and lowest.
        let topInset: CGFloat
        let bottomInset: CGFloat
        /// The column's insets, already including the picture's offset in the
        /// script space on a phone.
        let leadingInset: CGFloat
        let trailingInset: CGFloat
    }

    /// The physical text position in the current orientation: -1 left, +1
    /// right. On a phone in landscape the stored value is camera-relative, so
    /// it is converted with the strip side (the camera is opposite the
    /// strip); portrait and iPad/Mac store it physically.
    private func textPosition(forLandscape landscape: Bool, stripOnLeading: Bool) -> CGFloat {
        if landscape {
            return usesPictureFrame
                ? LandscapeTextPosition.physical(stored: state.landscapeTextPosition,
                                                 stripOnLeading: stripOnLeading)
                : state.landscapeTextPosition
        }
        return state.textPosition
    }

    private func sideMargin(forLandscape landscape: Bool) -> CGFloat {
        landscape ? state.landscapeSideMargin : state.sideMargin
    }

    private func cueLineFraction(forLandscape landscape: Bool) -> Double {
        landscape ? state.landscapeCueLineFraction : state.cueLineFraction
    }

    private func setCueLineFraction(_ value: Double, landscape: Bool) {
        if landscape {
            state.landscapeCueLineFraction = value
        } else {
            state.cueLineFraction = value
        }
    }

    /// Where the script column's leading and trailing insets are in the
    /// script's space, for the current orientation.
    ///
    /// A pure function of geometry and settings, so `ReadingLineTests` covers
    /// the bounds and the camera-side anchor without a simulator.
    static func scriptInsets(
        frame: PrompterFrame,
        safeArea: EdgeInsets,
        margin: CGFloat,
        position: CGFloat,
        fontSize: CGFloat,
        railOnLeading: Bool,
        usesPictureFrame: Bool
    ) -> (leading: CGFloat, trailing: CGFloat) {
        if usesPictureFrame {
            let picture = frame.picture
            let full = frame.fullSize
            // Today's base inset, in the picture's width: the safe area the
            // picture overlaps (zero wherever it is clear, as with a strip),
            // the reader's margin, and in the no-strip fallback the floating
            // take buttons' rail width. Landscape with a strip no longer
            // charges a vertical chip column — the chips share the top row on
            // the strip side now.
            let overlap = max(frame.safeOverlap.leading, frame.safeOverlap.trailing)
            let rail = frame.isFallback && frame.isLandscape ? railWidth : 0
            let base = ScriptMargins.inset(
                safeArea: overlap, margin: margin, rail: rail,
                width: picture.width, fontSize: fontSize)
            let leading = base + picture.minX
            let trailing = base + (full.width - picture.maxX)
            let minLeading: CGFloat
            let minTrailing: CGFloat
            if frame.isLandscape, let strip = frame.strip {
                // Landscape with a strip: the camera side may slide out to
                // that side's safe area (the Dynamic Island's black band), and
                // the strip side never reaches the take-button strip.
                let stripWidth = strip.width
                let stripMinimum = stripWidth + ScriptMargins.minimumGap
                let cameraMinimum = frame.stripOnLeading
                    ? max(safeArea.trailing, ScriptMargins.minimumGap)
                    : max(safeArea.leading, ScriptMargins.minimumGap)
                if frame.stripOnLeading {
                    minLeading = stripMinimum
                    minTrailing = cameraMinimum
                } else {
                    minLeading = cameraMinimum
                    minTrailing = stripMinimum
                }
            } else {
                // Portrait and the no-strip fallback: only the safe area (or
                // the 8pt gap) has to be respected on either side.
                minLeading = max(safeArea.leading, ScriptMargins.minimumGap)
                minTrailing = max(safeArea.trailing, ScriptMargins.minimumGap)
            }
            return ScriptMargins.shifted(
                leading: leading, trailing: trailing,
                minLeading: minLeading, minTrailing: minTrailing, position: position)
        }
        // iPad and Mac keep the full-bleed layout: today's two insets, plus
        // the rail in landscape, with the same minimums and the shared shift.
        let width = frame.picture.width
        let railLeading = frame.isLandscape && railOnLeading ? railWidth : 0
        let railTrailing = frame.isLandscape && !railOnLeading ? railWidth : 0
        let leading = ScriptMargins.inset(
            safeArea: safeArea.leading, margin: margin, rail: railLeading,
            width: width, fontSize: fontSize)
        let trailing = ScriptMargins.inset(
            safeArea: safeArea.trailing, margin: margin, rail: railTrailing,
            width: width, fontSize: fontSize)
        return ScriptMargins.shifted(
            leading: leading, trailing: trailing,
            minLeading: max(safeArea.leading, ScriptMargins.minimumGap) + railLeading,
            minTrailing: max(safeArea.trailing, ScriptMargins.minimumGap) + railTrailing,
            position: position)
    }

    private func scriptSpace(frame: PrompterFrame, insets: EdgeInsets) -> ScriptSpace {
        let landscape = frame.isLandscape
        let position = textPosition(forLandscape: landscape, stripOnLeading: frame.stripOnLeading)
        let sides = Self.scriptInsets(
            frame: frame, safeArea: insets, margin: sideMargin(forLandscape: landscape),
            position: position, fontSize: state.fontSize, railOnLeading: railOnLeading,
            usesPictureFrame: usesPictureFrame)
        if usesPictureFrame {
            return ScriptSpace(
                // Full screen width: the column can move into the black band
                // beside the picture without being clipped by it. y and height
                // stay the picture's, so the reading line and scroll offsets
                // are still in picture space vertically.
                size: CGSize(width: frame.fullSize.width, height: frame.picture.height),
                topInset: Self.pictureReadingLineTopInset(frame: frame, showsTiming: state.showTiming),
                bottomInset: Self.pictureReadingLineBottomInset(frame: frame, showsTiming: state.showTiming),
                leadingInset: sides.leading, trailingInset: sides.trailing)
        }
        // iPad and Mac keep the full-bleed layout: the "picture" is the whole
        // screen, and the script clears the safe areas and the rail itself.
        return ScriptSpace(
            size: frame.picture.size,
            topInset: Self.readingLineTopInset(
                safeAreaTop: insets.top, isLandscape: landscape, showsTiming: state.showTiming),
            bottomInset: Self.readingLineBottomInset(safeAreaBottom: insets.bottom),
            leadingInset: sides.leading, trailingInset: sides.trailing)
    }

    /// Where the reading line sits, from the setting.
    ///
    /// `cueLineFraction` is **how far down the usable band** the line sits,
    /// 0 to 1 — not a fraction of the screen. That distinction is the whole
    /// point. The line cannot go above the safe area plus room for the word
    /// itself, and when the setting was a fraction of the screen, every value
    /// below that floor produced the same position: the slider had dead
    /// travel at the top, and the number it displayed was not where the line
    /// went. It said 8% on a 17 Pro and meant 8.6%, and on a phone without a
    /// Dynamic Island it would have lied differently.
    ///
    /// Measured against the band instead, 0% is as high as the line can
    /// physically go on *this* device, 100% is the lowest, every step moves
    /// it, and the percentage means the same thing everywhere.
    ///
    /// Still a pure function of geometry and settings — never of a measured
    /// chrome height, which is what once left the line and the script 45pt
    /// apart in landscape.
    static func cueY(
        fraction: Double, fullHeight: CGFloat,
        topInset: CGFloat, bottomInset: CGFloat, fontSize: CGFloat
    ) -> CGFloat {
        let (highest, lowest) = readingLineBand(
            fullHeight: fullHeight, topInset: topInset, bottomInset: bottomInset, fontSize: fontSize)
        return highest + CGFloat(min(1, max(0, fraction))) * (lowest - highest)
    }

    /// The two ends of the band, so the position and its inverse cannot
    /// disagree about where they are.
    ///
    /// The bottom end was a flat `0.6 * fullHeight`, which had the same fault
    /// the top floor did: a fraction standing in for chrome. In landscape
    /// there is no bottom bar at all — the controls are in a side rail — so
    /// 60% stopped the line around the middle of an already short screen for
    /// no reason. Portrait genuinely must stop above its bar.
    ///
    /// At 100% there is very little script left below the line, and in
    /// portrait the line passes behind the control panel. Both are intended
    /// and were approved after being seen on a device: the ends of the slider
    /// are wherever the line can physically go, not an arbitrary number short
    /// of it, and script below the line has already been spoken.
    static func readingLineBand(
        fullHeight: CGFloat, topInset: CGFloat, bottomInset: CGFloat, fontSize: CGFloat
    ) -> (highest: CGFloat, lowest: CGFloat) {
        let clearance = fontSize * readingLineClearance
        let highest = topInset + clearance
        let lowest = max(highest, fullHeight - bottomInset - clearance)
        return (highest, lowest)
    }

    /// The inverse, for dragging the line directly: which setting puts the
    /// line under the finger.
    static func cueFraction(
        y: CGFloat, fullHeight: CGFloat,
        topInset: CGFloat, bottomInset: CGFloat, fontSize: CGFloat
    ) -> Double {
        let (highest, lowest) = readingLineBand(
            fullHeight: fullHeight, topInset: topInset, bottomInset: bottomInset, fontSize: fontSize)
        guard lowest > highest else { return 0 }
        return Double(min(1, max(0, (y - highest) / (lowest - highest))))
    }
    /// The gap between rows of script, shared by the layout that draws them
    /// and the reading-line drop. One constant deliberately: if the two drift
    /// apart the line sits at the wrong height and nothing on screen says so.
    static let scriptLineSpacing: CGFloat = 6

    /// How far below `cueY` the reading line is drawn: into the gap under the
    /// row being read. `cueY` is the middle of that row, so a line drawn there
    /// struck through the current word.
    static func readingLineDrop(fontSize: CGFloat) -> CGFloat {
        UIFont.systemFont(ofSize: fontSize, weight: .bold).lineHeight / 2 + scriptLineSpacing / 2
    }

    /// How one line is handed to `FlowLayout`: its reading direction and the
    /// physical alignment for its rows.
    ///
    /// A line with spoken words reads in the script's direction, as always. A
    /// hint-only line takes its direction from its own text: an English
    /// `[look at the camera]` line inside an Arabic script is still a
    /// left-to-right phrase, and the row mirroring that lays out the script
    /// would spell it backwards word by word (amendment 5). Its alignment
    /// stays the script's — `leading` in a right-to-left script is the right
    /// edge, and `FlowLayout` mirrors the row when `rightToLeft`, so an
    /// unmirrored row is given the mirrored physical alignment to stay on the
    /// same edge.
    static func lineLayout(
        for line: ScriptLine,
        textAlignment: ScriptAlignment,
        scriptIsRightToLeft: Bool
    ) -> (rightToLeft: Bool, alignment: ScriptAlignment) {
        let rightToLeft: Bool
        if line.words.isEmpty {
            let hints = line.tokens.compactMap { token -> String? in
                if case .hint(let text) = token.kind { return text }
                return nil
            }
            rightToLeft = ScriptDirection.isRightToLeft(hints.joined(separator: " "))
        } else {
            rightToLeft = scriptIsRightToLeft
        }
        guard rightToLeft != scriptIsRightToLeft else { return (rightToLeft, textAlignment) }
        switch textAlignment {
        case .leading: return (rightToLeft, .trailing)
        case .trailing: return (rightToLeft, .leading)
        case .center, .justified: return (rightToLeft, textAlignment)
        }
    }
    /// Past this, the cursor didn't advance — it was *moved* (a restart, a
    /// drag, a rotation, a voice command). Travelling that at speaking pace
    /// would take tens of seconds, so the target goes straight there and the
    /// smoothing animates it.
    private static let pursuitSnapDistance: CGFloat = 900
    /// Set when the cursor was moved deliberately rather than by recognition,
    /// so the next tick goes straight there instead of pacing.
    @State private var cursorJumped = false
    /// The cursor position the layout re-target handler last saw, so it can
    /// tell a relayout (same word, new frame) from a cursor move (new word).
    @State private var lastFrameKeyIndex = 0
    /// Timestamp of the previous tick, for the elapsed time the smoothing
    /// above needs. Nil before the first tick of a run.

    var body: some View {
        #if DEBUG
        let _ = RenderCost.prompterBody()
        #endif
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            // Still a pure function of geometry — deliberately not of the
            // measured chrome height. Deriving it from a measurement made the
            // line's position depend on when that measurement landed: the
            // script was scrolled against one value while the line was drawn
            // at another, which is what put them 45pt apart in landscape.
            //
            // The floor used to be a fraction too — 0.16 portrait, 0.34
            // landscape — sized for a top bar that no longer exists. It
            // outlived the bar and became a lie: the slider offered 8% and
            // anything under 16% did nothing at all, so the line could not be
            // put where it said it could. The floor is now the safe area plus
            // enough room for the word itself, which is what "as high as it
            // can go" actually means. `fontSize` is a setting rather than a
            // measurement, so this stays a pure function of geometry.
            //
            // In the script's space: on a phone it spans the full screen
            // width and the picture's height, so a column moved toward the
            // camera can use the black band beside the picture; vertically it
            // is still picture space, so the reading line and scroll offsets
            // are measured from the picture's top.
            let frame = makeFrame(geo: geo, insets: insets)
            let space = scriptSpace(frame: frame, insets: insets)
            // Live geometry chooses which orientation's values apply — not
            // the latched `isLandscapeLayout`, which is written one pass late.
            let landscape = frame.isLandscape
            let currentCueLineFraction = cueLineFraction(forLandscape: landscape)
            let currentSideMargin = sideMargin(forLandscape: landscape)
            let currentTextPosition = textPosition(
                forLandscape: landscape, stripOnLeading: frame.stripOnLeading)
            let settingsOnLeading = panelOnLeading(frame: frame)
            let showsSettingsPanel = showSettings && (!usesPictureFrame || frame.isLandscape)
            let cueY = Self.cueY(
                fraction: currentCueLineFraction,
                fullHeight: space.size.height,
                topInset: space.topInset,
                bottomInset: space.bottomInset,
                fontSize: state.fontSize
            )

            ZStack {
                Self.ground
                // At the BOTTOM of the stack so it can never shadow a button
                // for `isHittable`. A leaf, so the script's words stay their
                // own accessibility elements.
                if usesPictureFrame { pictureFrameElement(frame: frame) }
                cameraLayer(frame: frame)
                scriptLayer(frame: frame, space: space, cueY: cueY, landscape: landscape)

                if usesPictureFrame {
                    pictureTicks(frame: frame)
                    // The status chip is information — where you are, how
                    // long is left, whether it's recording — and stays put
                    // through a take, as the old status bar did.
                    pictureChrome(frame: frame)
                } else {
                    // iPad and Mac keep the full-bleed bar and rail.
                    chrome(geo: geo, insets: insets)
                }

                if showVoiceTip {
                    voiceCommandTip(frame: frame, insets: insets)
                }

                if let remaining = countdownRemaining {
                    countdownOverlay(remaining, frame: frame)
                }
            }
            // The side panel is attached INSIDE `.ignoresSafeArea()`, so it is
            // placed in the same full-screen coordinates as its paddings.
            // Attached after it, the overlay started at the safe-area origin
            // while keeping the full screen's size: pushed inwards on one side
            // and onto the take buttons on the other.
            .overlay(alignment: settingsOnLeading ? .topLeading : .topTrailing) {
                if showsSettingsPanel {
                    PrompterControlsSheet(
                        camera: camera, state: state,
                        isLandscape: frame.isLandscape,
                        isPhone: usesPictureFrame,
                        stripOnLeading: frame.stripOnLeading
                    ) {
                        showSettings = false
                    }
                    // Both dimensions, explicitly, so the panel is sized by
                    // live geometry rather than by whatever the Form inside it
                    // would otherwise negotiate with an overlay.
                    .frame(
                        width: settingsPanelWidth(frame: frame, insets: insets),
                        height: settingsPanelHeight(frame: frame, insets: insets),
                        alignment: .top)
                    // Padded clear of the strip on a phone (amendment 6) and of
                    // the safe area on iPad/Mac, so nothing on the panel's outer
                    // edge is clipped and the take strip stays usable. The
                    // panel is see-through itself; no material behind it.
                    .padding(
                        settingsOnLeading ? .leading : .trailing,
                        panelOuterPadding(frame: frame, insets: insets, onLeading: settingsOnLeading))
                    .padding(.top, panelTopPadding(frame: frame, insets: insets))
                    // iPad and Mac used a modal sheet in portrait before, so
                    // VoiceOver must still go to the panel rather than read the
                    // whole script first. Not on a phone, where the take
                    // buttons beside the panel stay in reach.
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(usesPictureFrame ? [] : .isModal)
                    .transition(.move(edge: settingsOnLeading ? .leading : .trailing))
                }
            }
            // Empty space has to take the script drag. Declared before
            // `ignoresSafeArea`, so the shape is the whole screen: declared
            // after it, everything left of the safe area stopped taking taps,
            // and with the camera on the right that was every take button.
            .contentShape(Rectangle())
            // The whole prompter bleeds to the edges — a camera app shows the
            // feed under the Dynamic Island and home indicator, and chrome is
            // padded by the insets instead.
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.28), value: isLandscape)
            .animation(.easeInOut(duration: 0.3), value: showVoiceTip)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        isDraggingScript = true
                        scroll.easing = false
                        scroll.target = scroll.dragStart + value.translation.height
                    }
                    .onEnded { _ in
                        scroll.dragStart = scroll.target
                        // Wherever the drag stopped becomes the reading
                        // position, so pausing to record a later scene and
                        // scrolling ahead to it picks tracking back up there
                        // instead of where it was left off — whether or not
                        // listening was running while the drag happened.
                        if let target = VisualLines.nearestRowStart(toFlowY: cueY - scroll.target, frames: wordFrames) {
                            state.activeIndex = target
                            // Placed by hand, not reached by reading it.
                            cursorJumped = true
                            state.resyncMatcher()
                        }
                        isDraggingScript = false
                    }
            )
            .onAppear {
                // A take is minutes of talking to the lens without touching
                // the screen, so iOS would dim and lock mid-recording. Held
                // for the whole prompter, not just while recording — the
                // screen going dark mid-read is just as bad.
                UIApplication.shared.isIdleTimerDisabled = true
                // One owner for the audio session, for as long as the
                // prompter is on screen. The camera starts here too, and a
                // capture session started against an unconfigured audio
                // session froze the preview on a cold launch.
                PrompterAudioSession.activate()
                isLandscapeLayout = geo.size.width > geo.size.height
                syncInterfaceOrientation()
                // Screenshot hook: the simulator has no microphone, so the
                // cursor can only be placed for App Store captures by asking.
                if let index = ProcessInfo.processInfo.arguments
                    .drop(while: { $0 != "-uiTestingCursorAt" }).dropFirst().first,
                   let value = Int(index) {
                    state.activeIndex = min(max(0, value), max(0, state.words.count - 1))
                    cursorJumped = true
                }
                // Same idea, for Mirror: driving the Toggle itself through
                // XCUITest is unreliable inside a scrolled Form, and the
                // effect is trivial to set directly.
                if ProcessInfo.processInfo.arguments.contains("-uiTestingMirrorOn") {
                    state.mirror = true
                }
                // Same idea, for the Record badge: the simulator has no
                // camera, so a capture can't actually be running to
                // photograph. Faked only for the capture, never a real state
                // reachable in the shipped app.
                // The pre-roll lasts seconds and cannot be paused, so it
                // cannot be photographed by driving the UI. Faked for capture
                // only, like the recording state above it.
                if ProcessInfo.processInfo.arguments.contains("-uiTestingShowCountdown") {
                    // Deliberately not enabling the camera: the armed state
                    // needs only a queued recording, and turning the camera on
                    // puts a permission dialog over the shot.
                    pendingRecordOnListen = true
                    countdownDeadline = Date().addingTimeInterval(3.4)
                }
                if ProcessInfo.processInfo.arguments.contains("-uiTestingShowRecording") {
                    state.cameraEnabled = true
                    camera.isRecording = true
                    camera.recordingSeconds = 14
                    // Listening too, because recording without it is not a
                    // state a real take reaches — `beginRecordingTake` starts
                    // both. Faking only the recording half produced a
                    // marketing screenshot that contradicted itself: a red
                    // tally counting up, next to a play button inviting you
                    // to start listening.
                    state.isListening = true
                }
                syncInterfaceOrientation()
                scroll.cueY = cueY
                ticker.start { tick(now: $0) }
                scroll.dragStart = scroll.target
                recomputeTarget(cueY: cueY)
                speech.onTranscript = { words in
                    guard state.voiceCommandsEnabled else {
                        state.ingest(transcriptWords: words)
                        return
                    }
                    // Commands are pulled out first and their words swallowed:
                    // matching "scroll up" against the script would drag the
                    // cursor forward, fighting the jump the command just made.
                    let heard = commandDetector.process(
                        words, scriptAhead: state.upcomingWords(4)
                    )
                    for command in heard.commands {
                        // Rows as drawn, not lines as typed: a paragraph wraps
                        // into many rows on screen, and stepping by typed line
                        // jumped the whole paragraph.
                        if let target = VisualLines.wordStepping(
                            command.lineOffset, from: state.activeIndex,
                            frames: wordFrames, tolerance: state.fontSize * 0.5
                        ) {
                            state.activeIndex = target
                            cursorJumped = true
                            state.resyncMatcher()
                        } else {
                            state.moveCursor(lines: command.lineOffset)
                            cursorJumped = true
                            state.resyncMatcher()
                        }
                    }
                    if !heard.passthrough.isEmpty {
                        state.ingest(transcriptWords: heard.passthrough)
                    }
                }
                if state.cameraEnabled && !ProcessInfo.processInfo.arguments.contains("-uiTestingShowRecording") {
                    camera.configureAndStart(position: state.cameraPosition)
                }
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                ticker.stop()
                errorWorkItem?.cancel()
                noticeWorkItem?.cancel()
                voiceTipWorkItem?.cancel()
                countdownDeadline = nil
                clock.pause(at: Date())
                speech.end()
                camera.stop()
                // Leaving is what finishing means.
                PrompterAudioSession.deactivate()
            }
            .onChange(of: state.activeIndex) { _ in
                // Deliberately does *not* re-target. Setting the target to
                // the new word here is what produced the stall-then-jump —
                // the paced pursuit in `tick` walks it there at speaking
                // pace instead. All this has to do is make sure there are
                // frames to walk in.
                ticker.setActive(true)
            }
            // Keyed on the active word's measured position, not on the word
            // *count*: rotating rewraps every line and moves every frame while
            // the count stays identical, which left the script scrolled to
            // where the words used to be.
            //
            // Quantized deliberately. Measured geometry drives state here, and
            // that state moves the layout, which re-publishes the geometry —
            // at full precision the sub-pixel difference on each pass is
            // enough to keep that cycle running forever, pinning the CPU at
            // 100% and preventing layout from ever settling.
            .onChange(of: wordFrames[state.displayIndex].map { ($0.midY / 4).rounded() }) { _ in
                // This key also changes when the *display* advances, since it
                // then reads a different word's frame — and that case is the
                // reading position's business, not an immediate re-target.
                // Only act when the same word's frame moved underneath us,
                // which is what a relayout looks like.
                if state.displayIndex == lastFrameKeyIndex {
                    recomputeTarget(cueY: cueY, animated: false)
                }
                lastFrameKeyIndex = state.displayIndex
            }
            .onChange(of: currentCueLineFraction) { _ in
                // Same clamp as the layout above, or the script would scroll
                // to a line the chrome is covering.
                recomputeTarget(cueY: cueY)
            }
            .onChange(of: state.fontSize) { _ in
                // Word frames are re-measured after the relayout, so let that
                // land before repositioning against the reading line.
                DispatchQueue.main.async {
                    recomputeTarget(cueY: cueY)
                }
            }
            .onChange(of: currentTextPosition) { _ in
                // Moving the column re-measures (or at least re-lays out) the
                // words; let the new frames land before re-targeting, as for
                // a font size change.
                DispatchQueue.main.async {
                    recomputeTarget(cueY: cueY)
                }
            }
            .onChange(of: currentSideMargin) { _ in
                // Insets change the wrapping too, and a side margin can change
                // without the active word's row moving; re-target explicitly.
                DispatchQueue.main.async {
                    recomputeTarget(cueY: cueY)
                }
            }
            .onChange(of: isLandscape) { _ in
                // Rotation changes both the geometry and the chrome height;
                // re-measure after the new layout lands.
                DispatchQueue.main.async { recomputeTarget(cueY: cueY, animated: false) }
            }
            // The ticker's callback is registered once, so it must not close
            // over `cueY` — that local would freeze at whatever the reading
            // line was when the prompter appeared and never follow a rotation
            // or a drag of the handle. Mirrored into state instead, which the
            // callback reads live. Still a pure function of geometry, so this
            // is not the measurement-drives-layout cycle `cueY` is kept out of.
            .onChange(of: cueY) { scroll.cueY = $0 }
            .onChange(of: geo.size.width > geo.size.height) { landscape in
                isLandscapeLayout = landscape
                // The scene has rotated by the time the layout has, so this
                // is also the reliable moment to re-read which landscape it
                // is — the rail's edge depends on it.
                syncInterfaceOrientation()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                // Still needed for landscapeLeft <-> landscapeRight, where
                // the geometry above never changes. The notification can fire
                // before the scene has settled on the new side, so re-read it
                // again half a second later (amendment 5).
                DispatchQueue.main.async { syncInterfaceOrientation() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    syncInterfaceOrientation()
                }
            }
            .onReceive(speech.$errorMessage.compactMap { $0 }) { showError($0) }
            // A language model downloading for the on-device engine (#25):
            // shown for as long as it runs, so the reader knows why this take
            // may still be on the older engine and that the next one won't be.
            .onReceive(downloads.$current) { download in
                if let download {
                    noticeWorkItem?.cancel()
                    noticeIcon = "arrow.down.circle.fill"
                    let percent = download.fraction.formatted(.percent.precision(.fractionLength(0)))
                    noticeMessage = String(localized: "Downloading \(download.language) so On Cue can listen offline — \(percent)")
                    showingDownload = true
                } else if showingDownload {
                    showingDownload = false
                    noticeMessage = nil
                    noticeIcon = "checkmark.circle.fill"
                }
            }
            .task(id: state.recognitionLocale) {
                downloads.prepare(state.recognitionLocale)
            }
            .onReceive(speech.$noticeMessage.compactMap { $0 }) { msg in
                // Never over the download's own progress banner, which says
                // the same thing with a number in it.
                if !showingDownload { showNotice(msg, icon: "cloud.fill", seconds: 8) }
            }
            // dropFirst: a download that finished on the setup screen was already
            // announced there, and @Published replays it on subscribe.
            .onReceive(downloads.$finished.dropFirst().compactMap { $0 }) { language in
                showNotice(String(localized: "\(language) is on this device. From your next take, On Cue listens offline."))
            }
            .onReceive(camera.$errorMessage.compactMap { $0 }) { showError($0) }
            .onReceive(camera.$savedMessage.compactMap { $0 }) { msg in
                showNotice(msg)
                Haptics.success()
                camera.savedMessage = nil
            }
            // Leaving the app mid-take: iOS takes the microphone and the
            // capture session away regardless, so end the take deliberately
            // rather than coming back to a prompter that claims to be
            // listening and isn't. A recording is stopped rather than
            // abandoned, which saves what was captured instead of losing it
            // to an interrupted session.
            // A recording that ends by any route ends the take with it. The
            // two deliberate paths (the Stop button, leaving the app) already
            // paused, but a recording can also stop on its own — a capture
            // error, or the disk filling — and that left the microphone open
            // and the script still following a take the reader believed was
            // over.
            .onChange(of: camera.isRecording) { recording in
                guard !recording else { return }
                if state.isListening { pauseTake() }
            }
            .onChange(of: scenePhase) { phase in
                guard phase != .active else { return }
                if camera.isRecording { camera.stopRecording() }
                if state.isListening || countdownDeadline != nil { pauseTake() }
                // Leaving the app is when someone else's music should come
                // back, and pausing deliberately no longer does it.
                speech.releaseAudioSessionIfIdle()
            }
            // The tracker is the authority on whether the microphone is
            // actually running, so the prompter follows it in both
            // directions: down when it stops itself (a fatal recognition
            // error, or iOS taking the mic for a call), and back up when it
            // resumes on its own once the interruption ends. Following it
            // down alone left a take that recovered showing "Tap play to
            // begin" while it was in fact listening.
            .onReceive(speech.$isListening) { listening in
                guard listening != state.isListening else { return }
                state.isListening = listening
                // The speaking clock excludes anything that isn't talking, so
                // it tracks this exactly.
                if listening { clock.start(at: Date()) } else { clock.pause(at: Date()) }
            }
            #if DEBUG
            // A/B for #25. Driven by the engine itself: following
            // `isListening` missed it, because Play sets that before the
            // engine has started.
            .onReceive(speech.$engineDescription.compactMap { $0 }) { engine in
                showNotice("Engine: \(engine)", icon: "waveform")
            }
            #endif
            // Phone portrait keeps its partial sheet. Landscape on a phone,
            // and BOTH orientations on iPad and Mac, use a see-through side
            // panel instead: a form sheet is centred and covers the script —
            // and a setting you cannot see the effect of is not a setting you
            // can judge. The phone panel sits on the strip side (the edge away
            // from the camera), so the camera-side half of the script and the
            // take buttons stay visible and usable; iPad/Mac keep the side
            // opposite the rail.
            .sheet(isPresented: Binding(
                get: { showSettings && usesPictureFrame && !frame.isLandscape },
                set: { if !$0 { showSettings = false } }
            )) {
                PrompterControlsSheet(
                    camera: camera, state: state,
                    isLandscape: false,
                    isPhone: usesPictureFrame,
                    stripOnLeading: frame.stripOnLeading)
            }
            .animation(.easeInOut(duration: 0.25), value: showSettings)
        }
        .statusBarHidden()
        .preferredColorScheme(.dark)
    }

    // MARK: - Content layers

    @ViewBuilder
    private func cameraLayer(frame: PrompterFrame) -> some View {
        if state.cameraEnabled {
            // No pinch-to-zoom, deliberately. The camera stays at its widest
            // field of view: a digital zoom only crops the picture, and the
            // script is drawn over this, so a stray pinch while reaching for
            // the screen used to crop the shot with nothing on screen to say
            // it had happened.
            //
            // Framed to the picture and shown whole (aspect FIT): what is on
            // screen is what is recorded. The mirror and the dimming belong
            // to the picture, so they are applied before it is placed; the
            // flip then pivots on the picture's own centre. `Self.ground`
            // fills the rest of the screen.
            ZStack {
                CameraPreviewView(session: camera.session, aspectFit: usesPictureFrame, inputGeneration: camera.inputGeneration)
                    .scaleEffect(x: camera.position.previewIsMirrored ? -1 : 1, y: 1)
                Color.black.opacity(state.cameraDimming)
            }
            .frame(width: frame.picture.width, height: frame.picture.height)
            .clipped()
            .position(x: frame.picture.midX, y: frame.picture.midY)
            .frame(width: frame.fullSize.width, height: frame.fullSize.height)
        }
    }

    /// Where the rail starts, so it never stacks under the status bar. A
    /// stated constant rather than a measurement: the bar's contents are fixed
    /// and measuring it made the layout depend on the order measurements
    /// arrived in.
    /// Height of the chrome docked at the top in landscape, above the safe
    /// area. Constants rather than a measurement, deliberately — see
    /// `readingLineTopInset`.
    static let landscapeBarHeight: CGFloat = 48
    static let landscapeBarHeightWithTiming: CGFloat = 78

    private func chromeTopInset(insets: EdgeInsets) -> CGFloat {
        insets.top + (state.showTiming ? Self.landscapeBarHeightWithTiming : Self.landscapeBarHeight)
    }

    /// What the reading line has to clear at its highest.
    ///
    /// Portrait: the safe area. Landscape: the status bar too, which is
    /// docked at the true top there — so the line's highest position must
    /// start below it or the script scrolls behind it. That is what the old
    /// 0.34 landscape floor was really guarding, and removing the floor
    /// without replacing the guard put the line back under the bar.
    ///
    /// `chromeTopInset` is a pure function of geometry and a setting, never a
    /// measured height, which is the property this whole calculation depends
    /// on: measuring the chrome once made the line's position depend on when
    /// the measurement landed, and left the line and the script 45pt apart.
    ///
    /// The testable form. This is deliberately not a method on the view: the
    /// landscape-bar bug lived in exactly this decision, and a private view
    /// method cannot be reached from a test — the arithmetic below it was
    /// covered, and the choice of what to feed it was not.
    static func readingLineTopInset(safeAreaTop: CGFloat, isLandscape: Bool, showsTiming: Bool) -> CGFloat {
        guard isLandscape else { return safeAreaTop }
        return safeAreaTop + (showsTiming ? landscapeBarHeightWithTiming : landscapeBarHeight)
    }

    /// What the reading line has to clear at its lowest: the safe area, and
    /// nothing else — in both orientations.
    ///
    /// Deliberately **not** symmetric with the top. The top chrome sits
    /// between the reader and the script they have not read yet, so a line
    /// underneath it is a line they cannot use. The bottom chrome sits over
    /// script that has already been spoken, so a line that runs behind the
    /// control panel in portrait costs nothing — and the reader asked for the
    /// full range having seen exactly that happen.
    ///
    /// Which leaves this a thin wrapper, kept because the asymmetry is the
    /// kind of thing that gets "tidied" back into symmetry by someone reading
    /// only `readingLineTopInset`.
    static func readingLineBottomInset(safeAreaBottom: CGFloat) -> CGFloat {
        safeAreaBottom
    }

    // MARK: Reading line in picture space

    /// Where the chip row starts, from the top of the picture (or from the
    /// safe-area top when the picture is the whole screen).
    static let chipTopPadding: CGFloat = 8
    /// How far from the picture's top edge the chip row reaches, with and
    /// without the timing row in the status chip: its top padding plus the
    /// **status** chip's height. Two constants, as `landscapeBarHeight(WithTiming)`
    /// are for the legacy bar, and for the same reason: stated, never
    /// measured. Measured on the real chips (iPhone 15 Pro, simulator, status
    /// chip frames from the accessibility tree): see the report; if the chip
    /// layout changes, re-measure these. Since the status chip moved to the
    /// picture's bottom in portrait, they govern only the landscape and
    /// no-strip-fallback top row.
    static let chipClearance: CGFloat = 71
    static let chipClearanceWithTiming: CGFloat = 78

    /// The status chip's height, taken from that same measurement: the
    /// clearance its top and bottom spanned, less the padding it starts below.
    /// 63pt, 70pt with the timing row. Stated, never measured — the placement
    /// has to stay a pure function of geometry.
    static func statusChipHeight(showsTiming: Bool) -> CGFloat {
        (showsTiming ? chipClearanceWithTiming : chipClearance) - chipTopPadding
    }

    /// The bottom of the top chip row in picture space — landscape and the
    /// no-strip fallback only; portrait with a strip now has nothing in that
    /// row. In the fallback the picture is the whole screen, so the chips
    /// start below the safe-area top and this moves down by it.
    static func chipRowBottom(frame: PrompterFrame, showsTiming: Bool) -> CGFloat {
        (frame.isFallback ? frame.safeOverlap.top : 0)
            + (showsTiming ? chipClearanceWithTiming : chipClearance)
    }

    /// What the reading line has to clear at its highest, measured from the
    /// picture's top edge. Landscape and the fallback: the chip row — in the
    /// fallback the row starts below the safe-area top, so the script never
    /// scrolls under the Dynamic Island either. Portrait with a strip: nothing
    /// is in the top row, so the line may start at the picture's top edge;
    /// `cueY` still adds the clearance the centred word itself needs.
    static func pictureReadingLineTopInset(frame: PrompterFrame, showsTiming: Bool) -> CGFloat {
        guard frame.isFallback || frame.isLandscape else { return 0 }
        return chipRowBottom(frame: frame, showsTiming: showsTiming)
    }

    /// The height the two chips' shared bottom row takes in portrait: the
    /// taller of them, which is the status chip, plus its padding from the
    /// picture's bottom edge.
    static func pictureBottomChipRowHeight(showsTiming: Bool) -> CGFloat {
        max(statusChipHeight(showsTiming: showsTiming), utilityChipHeight) + chipBottomPadding
    }

    /// What it has to clear at its lowest. Landscape: the home indicator,
    /// where the picture reaches the bottom edge. Portrait with a strip: the
    /// whole bottom row, since the status chip is the taller of the two and
    /// shares the utility chip's bottom padding, which itself clears the tick.
    /// The home indicator is already outside the picture there.
    static func pictureReadingLineBottomInset(frame: PrompterFrame, showsTiming: Bool) -> CGFloat {
        var bottom = frame.safeOverlap.bottom
        if !frame.isFallback, !frame.isLandscape {
            bottom += pictureBottomChipRowHeight(showsTiming: showsTiming)
        }
        return bottom
    }

    /// Width of the dark outline around the script's words, in points.
    private var outlineWidth: CGFloat { max(1, state.fontSize * 0.022) }

    private func scriptLayer(frame: PrompterFrame, space: ScriptSpace, cueY: CGFloat, landscape: Bool) -> some View {
        // The flow reports a height far taller than the screen, and a ZStack
        // sizes itself to its largest child — without pinning this to the
        // script's frame the whole prompter lays out oversized.
        ScrollFlow(
            state: state,
            wordFrames: $wordFrames,
            topInset: cueY,
            bottomInset: space.size.height * 0.6,
            // The margins are in the script's space and already include
            // whatever the script has to clear (see `scriptSpace`). The
            // reader's margin is added on top.
            leadingInset: space.leadingInset,
            trailingInset: space.trailingInset
        )
        .coordinateSpace(name: "flow")
        // Dimmed while the pre-roll runs, so the leader can be read without a
        // scrim. The distinction matters: this fades the *text*, not the
        // picture — the whole point of a pre-roll is checking your framing and
        // eyeline, so the camera must stay fully legible underneath. At full
        // brightness the script ran straight through the numeral and both read
        // badly.
        .opacity((state.cameraEnabled ? state.textOpacity : 1.0) * (countdownRemaining != nil ? 0.30 : 1.0))
        .animation(.easeInOut(duration: 0.25), value: countdownRemaining != nil)
        // Not `.offset(y: scroll.offset)`: reading it here would put the
        // scroll back into this view's body, and rebuilding the prompter
        // sixty times a second is the whole defect. The modifier observes
        // the state; this view only stores it.
        .modifier(ScrollOffset(scroll: scroll))
        // Pinned to an explicit frame — the flow is 2-3x taller than the
        // screen and an unpinned ZStack sizes to it, pushing the controls off
        // screen entirely. The frame is the *picture*: in the legacy layout
        // that is the full screen, insets included (the container ignores the
        // safe area, so a child sized to the inset `geo` height gets centred
        // and lands ~(top+bottom)/2 below the origin the reading line measures
        // from — which is why the line sat a line and a half above the words
        // it marks). Everything below is laid out in the picture's own
        // coordinate space, origin at its top-left; it is moved to its place
        // on the screen only at the very end.
        .frame(width: space.size.width, height: space.size.height, alignment: .top)
        .clipped()
        // Words sit over live video, so they need a dark edge — a flat colour
        // alone disappears against faces, windows and anything bright behind
        // them. A thin outline of four HARD (radius 0) shadows, drawn ONCE for
        // the whole clipped script rather than on each word. Per word it was
        // ~430 x 4 shadow layers recomposited over every camera frame: the
        // blurred version of that was #11 (recording dropped frames), and even
        // the hard version made the Mac preview choppy on a large window (#24).
        // As one group it is a handful of screen-sized passes. A shadow adds no
        // accessibility element, so each word stays a single
        // `staticTexts[word]` for VoiceOver and the reading-line UI tests.
        .compositingGroup()
        .shadow(color: .black.opacity(0.9), radius: 0, x:  outlineWidth, y:  outlineWidth)
        .shadow(color: .black.opacity(0.9), radius: 0, x: -outlineWidth, y:  outlineWidth)
        .shadow(color: .black.opacity(0.9), radius: 0, x:  outlineWidth, y: -outlineWidth)
        .shadow(color: .black.opacity(0.9), radius: 0, x: -outlineWidth, y: -outlineWidth)
        // A full 180° turn, not just a left-right mirror: a rig applies its
        // own 180° flip to whatever the app renders, so the script needs to
        // pre-compensate with the same flip — the chrome stays untouched
        // and reachable wherever it normally sits, since it's read directly
        // rather than through the glass.
        //
        // Deliberately the *default* (center) anchor, applied last, to the
        // already fully-scrolled and clipped screen. Normal (unmirrored)
        // rendering always fills the whole screen already — the small
        // sliver above the cue line is "already read" text, which is why
        // there's never a gap in ordinary use. Transforming that always-full
        // screen around its own true center just repositions it; a
        // reflection about a box's own center maps the box onto itself
        // exactly, so a fully-covered screen stays fully covered, just
        // flipped. Anchoring anywhere off-center (the cue line's position,
        // say) does *not* have that property — it relocates the whole box
        // within its parent instead of just reorienting its content, which
        // is what opened a gap on one edge in an earlier version of this.
        //
        // A vertical flip, not a full 180° rotation: confirmed on the
        // user's actual rig that a 180° turn alone still didn't read
        // correctly and needed a further horizontal flip on top — the two
        // horizontal flips cancel out, netting a top-to-bottom flip only.
        .scaleEffect(x: 1, y: state.mirror ? -1 : 1)
        // Drawn inside the same pinned frame as the script, deliberately: the
        // offset that scrolls the script is measured from this frame's origin,
        // so anchoring the line anywhere else means reconciling two coordinate
        // systems by arithmetic — which is exactly how it ended up 45pt out of
        // register in landscape.
        //
        // Rotated the same way as the script and for the same reason: an
        // `.overlay` is a sibling view aligned to the script's (rotated)
        // bounds, not content carried along by that rotation — without its
        // own matching rotation the line stayed at the raw top of the
        // screen while the active word it's meant to mark moved to the
        // raw bottom, so the two only lined up before mirroring existed.
        .overlay(alignment: .top) {
            readingLine(cueY: cueY, space: space, landscape: landscape)
                .scaleEffect(x: 1, y: state.mirror ? -1 : 1)
        }
        .overlay(alignment: .top) {
            // A short scrim under the top chrome only. On iPad and Mac that is
            // still the full-width bar; on a phone the picture is the recorded
            // frame and there is nothing across its top to protect, where this
            // only darkened the top of the shot (visible with the camera on).
            // The old full-height bottom fade had nothing to protect once the
            // controls moved to a rail, and read as a stray veil across the
            // last line.
            if !usesPictureFrame {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: max(0, cueY * 0.7))
                    .allowsHitTesting(false)
            }
        }
        // Placed on the screen last, after the mirror flip above: the flip
        // pivots on the script space's own centre, and a reflection about a
        // box's own centre maps the box onto itself. Positioning first would
        // make the flip pivot on an offset frame and relocate it. The outer
        // frame is the full screen, so `position` is in screen coordinates
        // (origin at the screen's top-left). On a phone the script space is
        // the full screen width and the picture's height, centred on the
        // picture vertically; iPad and Mac are the full screen.
        .position(x: frame.fullSize.width / 2, y: frame.picture.midY)
        .frame(width: frame.fullSize.width, height: frame.fullSize.height)
    }

    /// The grab handle's height at rest (it grows while dragged).
    private static let readingLineHandleHeight: CGFloat = 4

    /// Name of the coordinate space the reading-line drag is measured in.
    private static let readingLineSpace = "readingLineSpace"

    /// A hairline with a grab handle at the leading edge — enough to find with
    /// your eye, not a rule drawn through the sentence, and draggable so the
    /// line can be moved mid-take without opening settings. This replaces the
    /// floating chevrons, which sat on top of the words they were meant to
    /// help you read.
    ///
    /// It sits just *under* the row being read, and the handle is a dimmed
    /// amber: drawn through the middle of the row at full amber, it read as a
    /// strike-through in the same colour as the word being read.
    private func readingLine(cueY: CGFloat, space: ScriptSpace, landscape: Bool) -> some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(Self.accent.opacity(isDraggingLine ? 1 : 0.55))
                .frame(width: 26, height: isDraggingLine ? 6 : Self.readingLineHandleHeight)
                .overlay {
                    Capsule().stroke(.black.opacity(0.25), lineWidth: 0.5)
                }
                .contentShape(Rectangle().inset(by: -22))
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.readingLineSpace))
                        .onChanged { value in
                            isDraggingLine = true
                            guard space.size.height > 0 else { return }
                            // The finger is on the handle, which is drawn below
                            // the row it marks, and its middle is half its
                            // height under the line's top. Without that half
                            // the handle came to rest 2 pt under the finger.
                            setCueLineFraction(Self.cueFraction(
                                y: value.location.y - Self.readingLineDrop(fontSize: state.fontSize)
                                    - Self.readingLineHandleHeight / 2,
                                fullHeight: space.size.height,
                                topInset: space.topInset,
                                bottomInset: space.bottomInset,
                                fontSize: state.fontSize
                            ), landscape: landscape)
                        }
                        .onEnded { _ in isDraggingLine = false }
                )
                .accessibilityLabel("Reading line position")
                .accessibilityValue("\(Int(cueLineFraction(forLandscape: landscape) * 100)) percent")
                .accessibilityAdjustableAction { direction in
                    let delta = direction == .increment ? 0.05 : -0.05
                    let current = cueLineFraction(forLandscape: landscape)
                    setCueLineFraction(min(1, max(0, current + delta)), landscape: landscape)
                }
            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(height: 1)
                .allowsHitTesting(false)
        }
        // The handle sits where the eye starts a line: the right edge for a
        // right-to-left script (#20). Scoped to the HStack only, so the
        // margin paddings below keep their physical sides.
        .environment(\.layoutDirection, state.isRightToLeft ? .rightToLeft : .leftToRight)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, cueY + Self.readingLineDrop(fontSize: state.fontSize))
        // Same rule as the script, so the line starts and ends with the words.
        .padding(.leading, space.leadingInset)
        .padding(.trailing, space.trailingInset)
        .frame(maxHeight: .infinity, alignment: .top)
        // The drag is measured in this space, which is declared HERE — inside
        // the mirror flip the caller applies to this view next. Local
        // coordinates run through that flip, so the finger and the line agree
        // in both mirror states, and the origin is the picture's top (the
        // same origin `cueY` is measured from). `.global` ignored both the
        // flip and the picture's offset on the screen.
        .coordinateSpace(name: Self.readingLineSpace)
        .accessibilityIdentifier("readingLine")
    }

    // MARK: - Chrome

    @ViewBuilder
    private func chrome(geo: GeometryProxy, insets: EdgeInsets) -> some View {
        ZStack {
            VStack(spacing: 0) {
                if isLandscape {
                    statusBar(insets: insets)
                    Spacer(minLength: 0)
                    banners
                } else {
                    // Everything reachable lives on one edge, in one bar:
                    // status, timing and the take controls used to be two
                    // abutting panels with two hairlines, and before that
                    // they were split between the top and bottom of the
                    // screen entirely. One panel is one place to look and
                    // one place to reach — and it leaves no vacated strip
                    // for the script to show through when the take controls
                    // dim. Landscape keeps its rail; it has no vertical
                    // space to spend on a bar this tall.
                    Spacer(minLength: 0)
                    banners
                    unifiedBar(insets: insets)
                }
            }

            recordingTally(insets: insets)

            if isLandscape {
                HStack(spacing: 0) {
                    if railOnLeading { controlRail(insets: insets) }
                    Spacer(minLength: 0)
                    if !railOnLeading { controlRail(insets: insets) }
                }
            }
        }
    }

    /// State, timing, and the two controls that aren't part of running a
    /// take. Everything is one type size and one weight so nothing shouts.
    /// Docked at the true top in landscape (needs the Dynamic Island
    /// clearance there); in portrait it sits directly above the take
    /// controls instead, so it's no longer touching a screen edge itself.
    private func statusBar(insets: EdgeInsets) -> some View {
        VStack(spacing: 6) {
            statusRow(showsUtilities: true)

            if state.showTiming { timingRow }
        }
        .padding(.horizontal, 16)
        .padding(.top, insets.top + 8)
        .padding(.bottom, 10)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .background {
            // Material, not black: the feed stays readable through the bar,
            // which is what keeps the chrome feeling like a layer over the
            // picture rather than a lid on it.
            Rectangle()
                .fill(.ultraThinMaterial)
                // Marks the boundary against the script below it.
                .overlay(alignment: .bottom) {
                    Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
                }
                .allowsHitTesting(false)
        }
    }

    /// Portrait's whole chrome: status, timing and the take controls in a
    /// single material panel with a single hairline, rather than two panels
    /// stacked against each other. Nothing here dims or leaves during a take,
    /// so the panel's height — and the amount of script above it — does not
    /// change mid-take.
    private func unifiedBar(insets: EdgeInsets) -> some View {
        VStack(spacing: 8) {
            statusRow(showsUtilities: false)

            if state.showTiming { timingRow }

            // Every button on one row: running the take on the left, the
            // controls that aren't part of it on the right. They used to be
            // split across two rows — the take controls here and camera,
            // settings and exit up in the status line — which meant the
            // buttons were in two places even after the panels were merged.
            //
            // Aligned on the circles rather than the row, since the take
            // buttons carry a caption underneath and the glass ones don't;
            // centring the row would float the small buttons high.
            HStack(alignment: .top, spacing: 0) {
                controlButtons(compact: true)
                Spacer(minLength: 8)
                HStack(spacing: Self.glassButtonGap) { utilityButtons }
                    .padding(.top, (Self.takeButtonSize - Self.glassButtonSize) / 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, insets.bottom > 0 ? insets.bottom : 14)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
                }
                .allowsHitTesting(false)
        }
    }

    /// State and the two controls that aren't part of running a take.
    /// Everything is one type size and one weight so nothing shouts.
    private func statusRow(showsUtilities: Bool) -> some View {
        HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(state.isListening ? Self.accent : Color.white.opacity(0.45))
                        .frame(width: 7, height: 7)
                    Text(statusText)
                        .font(ChromeType.body(13))
                        .foregroundStyle(.white.opacity(0.85))
                }

                Spacer(minLength: 8)

                // Landscape only. Its status bar already runs along the top
                // edge, so the badge is where it belongs; portrait floats it
                // at the top-left instead — see `recordingTally`.
                if isLandscape, camera.isRecording { recordingBadge }

                if state.cameraEnabled, let mode = camera.selectedMode, let tier = camera.selectedTier {
                    qualityControl(mode: mode, tier: tier)
                }

                if showsUtilities { HStack(spacing: Self.glassButtonGap) { utilityButtons } }
        }
    }

    /// Camera, settings and exit: the controls that aren't part of running a
    /// take. In landscape they ride in the status bar at the top; in portrait
    /// they sit in the one control row with everything else.
    @ViewBuilder
    private var utilityButtons: some View {
        glassButton(
            icon: state.cameraEnabled ? "video.fill" : "video.slash.fill",
            label: state.cameraEnabled ? "Turn camera off" : "Turn camera on",
            id: "camera",
            tinted: state.cameraEnabled
        ) { toggleCamera() }
        .disabled(camera.isRecording)

        glassButton(icon: "slider.horizontal.3", label: "Prompter settings", id: "prompterSettings") {
            showSettings = true
        }

        glassButton(icon: "xmark", label: "Exit", id: "exit") {
            pauseTake()
            camera.stop()
            dismiss()
        }
    }

    /// Elapsed, remaining and pace, plus progress as a hairline rather than a
    /// bar — it's ambient information, not a control.
    private var timingRow: some View {
        VStack(spacing: 5) {
            timingReadout(showsPace: true)
            progressHairline
        }
    }

    /// The text half of the timing row. `showsPace` is dropped by the status
    /// chip when the words do not fit its width.
    private func timingReadout(showsPace: Bool) -> some View {
        HStack(spacing: 8) {
            Text(ReadingPace.timeString(elapsed))
            Text("·").foregroundStyle(.white.opacity(0.3))
            // Marked "~" until there's enough of the take to measure the
            // speaker's real pace — before that it's only the target wpm.
            Text("\(isMeasuringPace ? "" : "~")\(ReadingPace.timeString(remainingSeconds)) left")
            if showsPace {
                Spacer(minLength: 0)
                Text("\(Int(effectiveWPM.rounded())) wpm")
                    .foregroundStyle(isMeasuringPace ? Self.accent.opacity(0.95) : .white.opacity(0.5))
            }
        }
        .lineLimit(1)
        .font(ChromeType.readout(12))
        .foregroundStyle(.white.opacity(0.62))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Elapsed \(ReadingPace.timeString(elapsed)), about \(ReadingPace.timeString(remainingSeconds)) remaining")
    }

    private var progressHairline: some View {
        GeometryReader { bar in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(Self.accent.opacity(0.9))
                    .frame(width: max(0, bar.size.width * state.progress))
            }
        }
        .frame(height: 2)
    }

    /// Recording, at the top-left of the frame.
    ///
    /// Portrait only: it used to ride in the bottom bar with everything else,
    /// but whether the camera is rolling is the one thing you want to catch
    /// while looking at the lens rather than the screen, and the bottom bar is
    /// where your hands are, not where your eye is. Landscape keeps it in the
    /// status bar, which already runs along the top edge.
    ///
    /// Outside the mirrored layer, so it stays upright on a rig.
    @ViewBuilder
    private func recordingTally(insets: EdgeInsets) -> some View {
        if !isLandscape, camera.isRecording || armedForRecording {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if camera.isRecording { recordingBadge } else { armedBadge }
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, insets.top + 10)
            .padding(.leading, max(insets.leading, 16))
            .allowsHitTesting(false)
        }
    }

    /// A recording take is queued behind the pre-roll but has not started.
    private var armedForRecording: Bool {
        countdownRemaining != nil && pendingRecordOnListen
    }

    /// The tally before it is live: a hollow ring, not a filled dot. Broadcast
    /// convention, and it answers the question the pre-roll otherwise leaves
    /// open — whether this take is being recorded or only prompted.
    private var armedBadge: some View {
        HStack(spacing: 8) {
            Circle()
                .strokeBorder(Color.red, lineWidth: 1)
                .frame(width: 7, height: 7)
            Text("Armed")
                .font(ChromeType.label(10))
                .tracking(ChromeType.labelTracking(10))
                .textCase(.uppercase)
                .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.38))
        }
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.13), in: Capsule())
        .overlay(Capsule().stroke(Color.red.opacity(0.35), lineWidth: 1))
    }

    private var recordingBadge: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.red).frame(width: 7, height: 7)
            Text(timeString(camera.recordingSeconds))
                .font(ChromeType.readout(12))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.5))
    }

    /// Quality as one compact control in the bar, rather than pills floating
    /// over the script with nothing to anchor them.
    private func qualityControl(mode: VideoMode, tier: QualityTier) -> some View {
        HStack(spacing: 0) {
            Button {
                if let next = CaptureQualityMenu.nextTier(after: tier, in: camera.capabilities.qualityTiers) {
                    camera.selectTier(next)
                }
            } label: {
                Text(mode.tierLabel)
                    .frame(minWidth: 30)
                    .padding(.vertical, 5)
            }
            .disabled(camera.capabilities.qualityTiers.count < 2 || camera.isRecording)

            Rectangle().fill(.white.opacity(0.14)).frame(width: 0.5, height: 16)

            Button {
                camera.cycleFrameRate()
            } label: {
                Text(mode.frameRateLabel)
                    .frame(minWidth: 28)
                    .padding(.vertical, 5)
            }
            .disabled(tier.frameRates.count < 2 || camera.isRecording)
        }
        .font(ChromeType.readout(12, weight: .semibold))
        .foregroundStyle(camera.isRecording ? .white.opacity(0.35) : .white.opacity(0.9))
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.5))
        .accessibilityLabel("Video quality \(mode.label)")
    }

    /// Transient messages, above whichever chrome is nearest to hand. A
    /// failure and a confirmation can both be pending — a take that saved
    /// while a recognition error was still on screen, say — so neither
    /// displaces the other.
    @ViewBuilder
    private var banners: some View {
        if let msg = errorMessage {
            banner(msg, tint: Color.red.opacity(0.75), icon: "exclamationmark.triangle.fill")
                .padding(.bottom, 12)
        }
        if let msg = noticeMessage {
            banner(msg, tint: Color.black.opacity(0.6), icon: noticeIcon)
                .padding(.bottom, 12)
        }
    }

    private func banner(_ msg: String, tint: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(msg)
        }
        .font(ChromeType.body(13))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        )
        .padding(.horizontal, 18)
        .transition(.opacity)
    }

    // MARK: - Picture-frame chrome (phones)

    /// The side padding of the chips, from the picture's edge.
    static let chipEdgePadding: CGFloat = 10
    /// The chips' padding from the picture's bottom edge in portrait, where
    /// they share the bottom row above the black strip. `tickLength + 4`, so
    /// the row sits clear of the tick at the picture's bottom centre — the
    /// mark showing the true middle of the shot must stay visible. Stated,
    /// like `chipTopPadding`; the home-indicator inset is already outside the
    /// picture there, so it is not charged a second time. Portrait only.
    static let chipBottomPadding: CGFloat = tickLength + 4
    /// The utility chip's width: three glass buttons, two gaps, and the
    /// chip's own 4pt padding either side.
    static let utilityChipWidth: CGFloat = glassButtonSize * 3 + glassButtonGap * 2 + 8
    /// The utility chip's height: one glass button and the chip's own 4pt
    /// padding above and below.
    static let utilityChipHeight: CGFloat = glassButtonSize + 8
    /// The widest the status chip gets. In landscape with a strip it is also
    /// capped at the strip-side half of the picture (see `statusChipRect`), so
    /// the two chips share the top row without crossing the centre tick.
    static let statusChipMaxWidth: CGFloat = 210
    /// Tick marks at the picture's top and bottom centre.
    static let tickLength: CGFloat = 14

    /// The utility chip's frame in picture space (origin at the picture's
    /// top-left), or nil where it keeps the legacy top-right placement (the
    /// no-strip fallback, and iPad/Mac which do not use the picture frame).
    ///
    /// Portrait with a strip: bottom-trailing, above the black band.
    /// Landscape with a strip: horizontal at the top corner on the strip side
    /// (away from the camera), sharing the top row with the status chip. The
    /// status chip sits beside it, nearer the centre. Pure geometry — never a
    /// measurement.
    static func utilityChipRect(frame: PrompterFrame) -> CGRect? {
        guard !frame.isFallback else { return nil }
        let width = frame.picture.width
        let height = frame.picture.height
        let size = CGSize(width: utilityChipWidth, height: utilityChipHeight)
        if frame.isLandscape {
            let x = frame.stripOnLeading
                ? chipEdgePadding
                : width - chipEdgePadding - size.width
            return CGRect(x: x, y: chipTopPadding, width: size.width, height: size.height)
        }
        return CGRect(x: width - chipEdgePadding - size.width,
                      y: height - chipBottomPadding - size.height,
                      width: size.width, height: size.height)
    }

    /// The status chip's frame in picture space (origin at the picture's
    /// top-left) — the "timer" the owner asked to move off the top of the
    /// picture when the phone is upright.
    ///
    /// Portrait with a strip: bottom-leading, sharing the utility chip's row
    /// and its bottom padding, so the two bottoms line up. Its width keeps the
    /// old top row's rule — `statusChipMaxWidth`, capped so it cannot reach the
    /// utility chip (205pt on a 393pt picture, 187pt on a 375pt one).
    /// Landscape with a strip: the same top row as the horizontal utility
    /// chip, on the strip side (away from the camera), beside it and capped
    /// at `picture.width / 2` so it never crosses the centre tick
    /// (amendment 3; mirrored for a leading strip). The no-strip fallback
    /// keeps the top-left placement with the room it leaves for the utility
    /// chip in the top-right corner. Pure geometry, like `utilityChipRect`.
    static func statusChipRect(frame: PrompterFrame, showsTiming: Bool) -> CGRect {
        let pic = frame.picture
        let height = statusChipHeight(showsTiming: showsTiming)
        if !frame.isFallback, !frame.isLandscape {
            let width = min(statusChipMaxWidth,
                            pic.width - chipEdgePadding - chipEdgePadding - utilityChipWidth - 8)
            return CGRect(x: chipEdgePadding,
                          y: pic.height - chipBottomPadding - height,
                          width: max(0, width), height: height)
        }
        if !frame.isFallback, frame.isLandscape {
            // On the strip-side half of the picture, beside the utility chip,
            // its far edge at the centre tick at most (amendment 3).
            let width = max(0, min(
                statusChipMaxWidth,
                pic.width / 2 - chipEdgePadding - utilityChipWidth - 8))
            let x = frame.stripOnLeading
                ? chipEdgePadding + utilityChipWidth + 8
                : pic.width - chipEdgePadding - utilityChipWidth - 8 - width
            return CGRect(x: x, y: chipTopPadding, width: width, height: height)
        }
        let fallback = frame.isFallback
        let lead = chipEdgePadding + (fallback ? frame.safeOverlap.leading : 0)
        let trail = chipEdgePadding + (fallback ? frame.safeOverlap.trailing : 0)
        let reserved = fallback ? utilityChipWidth + 8 : 0
        let top = chipTopPadding + (fallback ? frame.safeOverlap.top : 0)
        let room = pic.width - lead - trail - reserved
        return CGRect(x: lead, y: top,
                      width: max(0, min(statusChipMaxWidth, room)), height: height)
    }

    /// The recorded frame as its own element, for the accessibility tree.
    /// A leaf (nothing inside it), so the script's words keep their own
    /// elements, and the bottom layer of the stack so it can never be what
    /// a tap lands on.
    private func pictureFrameElement(frame: PrompterFrame) -> some View {
        Color.clear
            .frame(width: frame.picture.width, height: frame.picture.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recorded frame")
            .accessibilityIdentifier("pictureFrame")
            .position(x: frame.picture.midX, y: frame.picture.midY)
    }

    /// One tick at the top and one at the bottom of the picture, on its
    /// centre line: the middle of the frame you are being recorded in. The
    /// bottom one sits above the home-indicator inset, not under it. Outside
    /// the mirrored layer, and no hit testing.
    private func pictureTicks(frame: PrompterFrame) -> some View {
        let pic = frame.picture
        let top = pic.minY + frame.safeOverlap.top
        let bottom = pic.maxY - frame.safeOverlap.bottom
        let tick = Rectangle()
            .fill(.white.opacity(0.5))
            .frame(width: 1, height: Self.tickLength)
        return ZStack {
            tick.position(x: pic.midX, y: top + Self.tickLength / 2)
            tick.position(x: pic.midX, y: bottom - Self.tickLength / 2)
        }
        .frame(width: frame.fullSize.width, height: frame.fullSize.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Everything that is not the script or the picture, for phones: the
    /// chips on the picture, the take buttons in the black strip, and the
    /// banners. Nothing here is a full-width bar.
    private func pictureChrome(frame: PrompterFrame) -> some View {
        // While the phone landscape settings panel is open the two chips are
        // hidden (amendment 6): the panel sits on their side, and the take
        // buttons stay visible and usable in the strip beside it.
        let hideChips = showSettings && frame.isLandscape
        return ZStack {
            pictureBanners(frame: frame)
            if !hideChips {
                statusChipRow(frame: frame)
                utilityChip(frame: frame)
            }
            // The strip belongs to the buttons. iOS takes touches a little
            // outside a shape, so the reading line's handle, starting just
            // past the strip, would otherwise be dragged from inside it. A
            // drag here still scrolls the script, by way of the root gesture.
            if let strip = frame.strip {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .frame(width: strip.width, height: strip.height)
                    .position(x: strip.midX, y: strip.midY)
                    .accessibilityHidden(true)
            }
            controlStrip(frame: frame)
        }
        .frame(width: frame.fullSize.width, height: frame.fullSize.height)
    }

    /// The status chip: status line and recording mark in its first row,
    /// timing and the quality pill in its second. Placed by `statusChipRect`,
    /// which the tests pin — bottom-leading in the same row as the utility
    /// chip in portrait, and beside the horizontal utility chip in the top
    /// row on the strip side in landscape; the fallback keeps the top-left.
    private func statusChipRow(frame: PrompterFrame) -> some View {
        let pic = frame.picture
        let rect = Self.statusChipRect(frame: frame, showsTiming: state.showTiming)
        let atBottom = !frame.isFallback && !frame.isLandscape
        return HStack(alignment: atBottom ? .bottom : .top, spacing: 0) {
            statusChip(width: rect.width)
            Spacer(minLength: 0)
        }
        .padding(.leading, rect.minX)
        .padding(.trailing, pic.width - rect.maxX)
        .padding(atBottom ? Edge.Set.bottom : .top, atBottom ? pic.height - rect.maxY : rect.minY)
        .frame(width: pic.width, height: pic.height, alignment: atBottom ? .bottom : .top)
        .position(x: pic.midX, y: pic.midY)
    }

    /// The utility chip (camera, settings, exit) in the phone layout. With a
    /// strip it leaves the legacy top-right corner: portrait docks it
    /// bottom-trailing above the black band, and landscape puts it horizontal
    /// at the picture's top corner on the strip side, on the same top row as
    /// the status chip. Without a strip it keeps the legacy top-right corner,
    /// exactly as before.
    @ViewBuilder
    private func utilityChip(frame: PrompterFrame) -> some View {
        let pic = frame.picture
        if frame.isFallback {
            let trail = Self.chipEdgePadding + frame.safeOverlap.trailing
            let top = Self.chipTopPadding + frame.safeOverlap.top
            HStack(alignment: .top, spacing: 0) {
                Spacer(minLength: 0)
                utilityChipBacking()
            }
            .padding(.trailing, trail)
            .padding(.top, top)
            .frame(width: pic.width, height: pic.height, alignment: .top)
            .position(x: pic.midX, y: pic.midY)
        } else if frame.isLandscape {
            let onLeading = frame.stripOnLeading
            HStack(alignment: .top, spacing: 0) {
                if onLeading {
                    utilityChipBacking()
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    utilityChipBacking()
                }
            }
            .padding(.leading, onLeading ? Self.chipEdgePadding : 0)
            .padding(.trailing, onLeading ? 0 : Self.chipEdgePadding)
            .padding(.top, Self.chipTopPadding)
            .frame(width: pic.width, height: pic.height, alignment: .top)
            .position(x: pic.midX, y: pic.midY)
        } else {
            HStack(alignment: .bottom, spacing: 0) {
                Spacer(minLength: 0)
                utilityChipBacking()
            }
            .padding(.trailing, Self.chipEdgePadding)
            .padding(.bottom, Self.chipBottomPadding)
            .frame(width: pic.width, height: pic.height, alignment: .bottom)
            .position(x: pic.midX, y: pic.midY)
        }
    }

    /// The three buttons on one small backing. Always horizontal now: both
    /// landscape corners and portrait use the same row.
    private func utilityChipBacking() -> some View {
        HStack(spacing: Self.glassButtonGap) { utilityButtons }
            .padding(4)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.5))
    }

    /// The first thing in the status chip: the recording tally while a take
    /// is being recorded (or queued behind the pre-roll), otherwise the
    /// listening dot.
    @ViewBuilder
    private var statusChipMark: some View {
        if camera.isRecording {
            HStack(spacing: 5) {
                Circle().fill(Color.red).frame(width: 7, height: 7)
                Text(timeString(camera.recordingSeconds))
                    .font(ChromeType.readout(12))
                    .foregroundStyle(.white)
            }
        } else if armedForRecording {
            HStack(spacing: 5) {
                Circle().strokeBorder(Color.red, lineWidth: 1).frame(width: 7, height: 7)
                Text("Armed")
                    .font(ChromeType.label(10))
                    .tracking(ChromeType.labelTracking(10))
                    .textCase(.uppercase)
                    .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.38))
            }
        } else {
            Circle()
                .fill(state.isListening ? Self.accent : Color.white.opacity(0.45))
                .frame(width: 7, height: 7)
        }
    }

    /// Whether the status chip has a second row: the timing, or the quality
    /// pill (which sits with it), never a third.
    private var statusChipHasSecondRow: Bool {
        state.showTiming || qualityIsShown
    }

    private var qualityIsShown: Bool {
        state.cameraEnabled && camera.selectedMode != nil && camera.selectedTier != nil
    }

    /// Status line, with the recording badge in its first row; timing and
    /// the quality pill in the second. One line each: the text scales down
    /// before it wraps, because a chip that grows a row moves the reading
    /// line's clearance.
    private func statusChip(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                statusChipMark
                Text(statusText)
                    .font(ChromeType.body(13))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    // On the text, not a container: a container identifier
                    // would hide the words it contains. The UI tests use it
                    // to find which half of the picture the chip is in.
                    .accessibilityIdentifier("statusLine")
                Spacer(minLength: 0)
            }
            if statusChipHasSecondRow {
                VStack(spacing: 5) {
                    ViewThatFits(in: .horizontal) {
                        statusChipSecondRow(showsPace: true)
                        statusChipSecondRow(showsPace: false)
                    }
                    if state.showTiming { progressHairline }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private func statusChipSecondRow(showsPace: Bool) -> some View {
        HStack(spacing: 8) {
            if state.showTiming { timingReadout(showsPace: showsPace) }
            if let mode = camera.selectedMode, let tier = camera.selectedTier, state.cameraEnabled {
                qualityControl(mode: mode, tier: tier)
            }
        }
    }

    /// The take buttons. With a strip they are centred in it: portrait, one
    /// row in the area under the picture above the home-indicator inset;
    /// landscape, a column centred in the full spare width on the thumb edge,
    /// which ignores the side safe inset (that edge is the portrait-bottom
    /// one, never the Dynamic Island side). Without room for a strip they
    /// float over the picture's thumb edge instead, as translucent circles.
    /// Sizes and the orientation come from `frame`, never from the latched
    /// `isLandscape`.
    @ViewBuilder
    private func controlStrip(frame: PrompterFrame) -> some View {
        let landscape = frame.isLandscape
        let size = landscape ? Self.railButtonSize : Self.takeButtonSize
        if let strip = frame.strip {
            if landscape {
                VStack(spacing: Self.stripColumnSpacing) {
                    controlButtons(compact: true, size: size, showsCaptions: false)
                }
                .position(x: strip.midX, y: strip.midY)
            } else {
                HStack(spacing: Self.stripRowSpacing) {
                    controlButtons(compact: true, size: size, showsCaptions: false)
                }
                .position(x: strip.midX, y: strip.midY)
            }
        } else if landscape {
            // On the thumb edge of the picture, clear of a cutout there.
            let pic = frame.picture
            let half = Self.railWidth / 2
            let x = frame.stripOnLeading
                ? pic.minX + max(frame.safeOverlap.leading, Self.edgeGap / 2) + half
                : pic.maxX - max(frame.safeOverlap.trailing, Self.edgeGap / 2) - half
            VStack(spacing: Self.stripColumnSpacing) {
                controlButtons(compact: true, size: size, showsCaptions: false)
            }
            .position(x: x, y: pic.midY)
        } else {
            let pic = frame.picture
            let y = pic.maxY - max(frame.safeOverlap.bottom, 8) - size / 2 - 8
            HStack(spacing: Self.stripRowSpacing) {
                controlButtons(compact: true, size: size, showsCaptions: false)
            }
            .position(x: pic.midX, y: y)
        }
    }

    /// Transient messages along the picture's bottom edge, clear of the
    /// floating buttons when there is no strip for them, and clear of the
    /// whole chip row where the chips share the picture's bottom row in
    /// portrait. Landscape with a strip puts both chips in the top row now, so
    /// the banners no longer reserve a side column there.
    private func pictureBanners(frame: PrompterFrame) -> some View {
        let pic = frame.picture
        let clearsButtons = frame.isFallback
        let clearsBottomChip = !frame.isFallback && !frame.isLandscape
        let bottom = frame.safeOverlap.bottom
            + (clearsButtons && !frame.isLandscape ? Self.takeButtonSize + 24 : 0)
            + (clearsBottomChip
                ? Self.pictureBottomChipRowHeight(showsTiming: state.showTiming)
                : 0)
        let side = clearsButtons && frame.isLandscape ? Self.railWidth + Self.edgeGap : 0
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            banners
        }
        .padding(.bottom, bottom)
        .padding(.horizontal, side)
        .frame(width: pic.width, height: pic.height)
        .position(x: pic.midX, y: pic.midY)
    }

    // MARK: - Take controls

    /// The same controls in both orientations, in the same order, at the same
    /// weight — only the axis changes. The flip button joins them only where
    /// both cameras exist; it is the fourth in the phone strip, after Record.
    ///
    /// `size` and `showsCaptions` default to the legacy layout's choice,
    /// which reads the latched `isLandscape`: the old bar and rail are only
    /// drawn for iPad and Mac. The picture-frame chrome always passes both,
    /// from `PrompterFrame.isLandscape`.
    @ViewBuilder
    private func controlButtons(compact: Bool = false, size: CGFloat? = nil, showsCaptions: Bool? = nil) -> some View {
        let size = size ?? (isLandscape ? Self.railButtonSize : Self.takeButtonSize)
        let showsCaptions = showsCaptions ?? !isLandscape
        Group {
        takeButton(icon: "arrow.counterclockwise", label: "Restart", id: "restart",
                   size: size, showsCaptions: showsCaptions, compact: compact) {
            state.activeIndex = 0
            cursorJumped = true
            state.resyncMatcher()
            // A restart is a fresh take, so the timing starts over too.
            clock.reset()
            if state.isListening { clock.start(at: Date()) }
            displayNow = Date()
        }
        takeButton(
            icon: countdownRemaining != nil ? "xmark" : (state.isListening ? "pause.fill" : "play.fill"),
            label: countdownRemaining != nil ? "Cancel" : (state.isListening ? "Pause" : "Listen"),
            id: "listen",
            primary: true,
            size: size,
            showsCaptions: showsCaptions,
            compact: compact
        ) {
            if countdownRemaining != nil {
                countdownDeadline = nil
                pendingRecordOnListen = false
            } else if state.isListening {
                pauseTake()
            } else {
                beginTake()
            }
        }
        if state.cameraEnabled {
            takeButton(
                icon: camera.isRecording ? "stop.fill" : "circle.fill",
                label: camera.isRecording ? "Stop" : "Record",
                id: "record",
                recording: camera.isRecording,
                size: size,
                showsCaptions: showsCaptions,
                compact: compact
            ) {
                if camera.isRecording {
                    camera.stopRecording()
                    pauseTake()
                } else if countdownRemaining != nil {
                    countdownDeadline = nil
                    pendingRecordOnListen = false
                } else {
                    beginRecordingTake()
                }
            }
            // Only where a flip can actually happen: both cameras, camera on.
            // In the strip it sits beside Record, like Camera.app's own flip.
            if camera.capabilities.hasBothCameras {
                takeButton(
                    icon: "arrow.triangle.2.circlepath.camera",
                    label: "Flip camera",
                    id: "flipCamera",
                    size: size,
                    showsCaptions: showsCaptions,
                    compact: compact,
                    // The input cannot be swapped mid-file, so the button
                    // stays put and greys out for the take rather than
                    // disappearing.
                    disabled: camera.isRecording
                ) {
                    let target = camera.position.other
                    state.cameraPosition = target
                    if !camera.switchCamera(to: target) {
                        // Keep the old camera and put the saved preference back.
                        state.cameraPosition = camera.position
                    }
                }
            }
        }
        }
    }

    /// The landscape form: the same controls stacked against the edge they
    /// occupied in portrait, costing horizontal space instead of the vertical
    /// space landscape has none of.
    private func controlRail(insets: EdgeInsets) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            controlButtons()
            Spacer(minLength: 0)
        }
        .frame(width: Self.railWidth)
        // The real inset where there is one, a small floor where there
        // isn't: on a phone without a cutout the insets are zero, which put
        // the buttons ~7pt from the screen edge. Never both, or the rail
        // floats in a wide black band on notched devices.
        .padding(.leading, railOnLeading ? max(insets.leading, Self.edgeGap / 2) : 0)
        .padding(.trailing, railOnLeading ? 0 : max(insets.trailing, Self.edgeGap / 2))
        .padding(.vertical, 4)
        .padding(.top, chromeTopInset(insets: insets))
        .padding(.bottom, insets.bottom)
        .frame(maxHeight: .infinity)
        .background(alignment: .bottom) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: railOnLeading ? .trailing : .leading) {
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 0.5)
                }
                .padding(.top, chromeTopInset(insets: insets))
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    /// One control: a circular glass button with its label beneath. Uniform
    /// size and weight, so the accent fill on the primary action is the only
    /// thing that stands out.
    @ViewBuilder
    /// `label` is what's shown and read out, translated; `id` is the stable
    /// accessibility identifier the UI tests find it by in any language (#21).
    private func takeButton(
        icon: String,
        label: LocalizedStringKey,
        id: String,
        primary: Bool = false,
        on: Bool = false,
        recording: Bool = false,
        /// The circle's diameter. A parameter, not a reading of the latched
        /// `isLandscape`: the picture-frame chrome takes it from
        /// `PrompterFrame.isLandscape`.
        size: CGFloat,
        /// The caption under the circle. The portrait strip has ~60pt of
        /// black under the picture: a 52pt circle plus its caption (52 + 6 +
        /// 12) does not fit, so it carries none; the label stays as the
        /// accessibility label.
        showsCaptions: Bool,
        /// Sized to its content rather than spreading, so it can share a row
        /// with the utility buttons instead of pushing them off the edge.
        compact: Bool = false,
        /// Visible but inert: switching the camera input mid-recording would
        /// tear down the file, so the flip button is dimmed rather than hidden.
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(primary ? AnyShapeStyle(Self.accent) : AnyShapeStyle(.ultraThinMaterial))
                        .overlay(Circle().stroke(.white.opacity(primary ? 0 : 0.14), lineWidth: 0.5))
                    Image(systemName: icon)
                        .font(.system(size: primary ? 20 : 17, weight: .semibold))
                        .foregroundStyle(
                            primary ? Color.black
                                : (recording ? Color.red : (on ? Self.accent : Color.white))
                        )
                }
                .frame(width: size, height: size)

                if showsCaptions {
                    Text(label)
                        .font(ChromeType.label(10))
                        .tracking(ChromeType.labelTracking(10))
                        .textCase(.uppercase)
                        // "Flip camera" is longer than the other captions;
                        // without this it wraps inside the 64pt slot and the
                        // legacy bar grows a line taller. Shrink, never wrap.
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(on ? Self.accent : .white.opacity(0.65))
                }
            }
            .frame(maxWidth: compact ? (showsCaptions ? Self.takeButtonSlot : size) : .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        // The same 35% the disabled quality pills use, rather than a control
        // that vanishes — nothing in the prompter chrome hides.
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// A one-time hint that the prompter takes spoken instructions. Sits
    /// next to the status chip rather than over the script, and fades on its
    /// own. On a phone it hangs below whatever the top row is — the chip row
    /// in landscape and the fallback, the picture's top edge in portrait;
    /// on iPad and Mac it keeps its old places (under the top bar in
    /// landscape, above the bottom bar in portrait).
    @ViewBuilder
    private func voiceCommandTip(frame: PrompterFrame, insets: EdgeInsets) -> some View {
        let tip = HStack(spacing: 8) {
            Image(systemName: "waveform")
            Text("Say **\"scroll up\"** to go back a line")
        }
        .font(ChromeType.body(13))
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 0.5))
        if usesPictureFrame {
            let pic = frame.picture
            tip
                .padding(.top, Self.pictureReadingLineTopInset(frame: frame, showsTiming: state.showTiming) + 8)
                .frame(width: pic.width, height: pic.height, alignment: .top)
                .position(x: pic.midX, y: pic.midY)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityLabel("Tip: say scroll up to go back a line")
        } else {
            tip
                .padding(isLandscape ? .top : .bottom, isLandscape ? chromeTopInset(insets: insets) + 8 : 96 + insets.bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLandscape ? .top : .bottom)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityLabel("Tip: say scroll up to go back a line")
        }
    }

    /// Pre-roll before a take. Full screen and tap-anywhere-to-cancel, so a
    /// mistimed start doesn't send you hunting for a small button.
    @ViewBuilder
    private func countdownOverlay(_ remaining: Int, frame: PrompterFrame) -> some View {
        ZStack {
            // Deliberately not a blur or a scrim: the whole point of a
            // pre-roll is to check your framing, posture and eyeline before
            // you speak, so the picture has to stay legible underneath.
            // Full screen, so a tap anywhere still cancels.
            Color.clear

            // The crosshair and the numeral belong to the picture: its centre
            // is the centre of what is being recorded, which is what you line
            // yourself up against. On the whole screen they would sit off it
            // wherever there is a strip.
            ZStack {
            // Framing marks, to the frame edges. Not decoration: the centre
            // of frame is what you line yourself up against, and a pre-roll
            // is when you do it.
            crosshair

            VStack(spacing: 8) {
                ZStack {
                    leaderRings
                    Text("\(remaining)")
                        .font(ChromeType.leader(132))
                        .foregroundStyle(Self.accent)
                        .shadow(color: .black.opacity(0.9), radius: 20)
                        .shadow(color: Self.accent.opacity(0.25), radius: 30)
                        .contentTransition(.numericText(countsDown: true))
                }
                .frame(width: 200, height: 200)

                // What the pre-roll is *for*. It exists so you can settle and
                // find the lens, and nothing said so.
                Text("Find the lens")
                    .padding(.top, 6)
                    .font(ChromeType.label(11))
                    .tracking(ChromeType.labelTracking(11))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.55))
                    .shadow(color: .black.opacity(0.8), radius: 6)

                Text("Tap anywhere to cancel")
                    .font(ChromeType.label(10))
                    .tracking(ChromeType.labelTracking(10))
                    .textCase(.uppercase)
                    // The direction sets this at 0.32, which reads on a blank
                    // artboard and vanishes over a real script. Lifted until
                    // it survives the thing it actually sits on.
                    .foregroundStyle(.white.opacity(0.5))
                    .shadow(color: .black.opacity(0.9), radius: 8)
                    .padding(.top, 2)
            }
            }
            .frame(width: frame.picture.width, height: frame.picture.height)
            .position(x: frame.picture.midX, y: frame.picture.midY)
        }
        // Shape first, then bleed: see the root's `contentShape`.
        .contentShape(Rectangle())
        .ignoresSafeArea()
        .onTapGesture { countdownDeadline = nil }
        .accessibilityLabel("Starting in \(remaining) seconds")
        .transition(.opacity)
        .zIndex(10)
    }

    /// The Academy leader: two rings and a hand sweeping once a second.
    private var leaderRings: some View {
        ZStack {
            Circle()
                .stroke(Self.accent.opacity(0.28), lineWidth: 1)
                .frame(width: 192, height: 192)
            Circle()
                .stroke(Self.accent.opacity(0.16), lineWidth: 1)
                .frame(width: 160, height: 160)

            LeaderHand()
                .fill(Self.accent.opacity(0.10))
                .frame(width: 192, height: 192)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Self.accent)
                        .frame(width: 1.5, height: 96)
                }
                .rotationEffect(.degrees(leaderSweeping ? 360 : 0))
                .animation(
                    reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false),
                    value: leaderSweeping
                )

            Circle().fill(Self.accent).frame(width: 6, height: 6)
        }
        .onAppear { leaderSweeping = true }
        .onDisappear { leaderSweeping = false }
    }

    /// Faint amber hairlines running to the frame edges, fading out before
    /// they reach them so they read as marks rather than as a grid.
    private var crosshair: some View {
        let fade = Gradient(stops: [
            .init(color: Self.accent.opacity(0), location: 0),
            .init(color: Self.accent.opacity(0.30), location: 0.18),
            .init(color: Self.accent.opacity(0.30), location: 0.82),
            .init(color: Self.accent.opacity(0), location: 1)
        ])
        return ZStack {
            LinearGradient(gradient: fade, startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)
            LinearGradient(gradient: fade, startPoint: .top, endPoint: .bottom)
                .frame(width: 1)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Per-frame work

    /// One frame of the prompter's own animation, called by `PrompterTicker`.
    ///
    /// The rule throughout is that a frame which changes nothing must write
    /// nothing: every `@State` write here re-evaluates the whole prompter,
    /// which rebuilds every word view in the script. Reading state and
    /// deciding not to write it is nearly free; writing it 60 times a second
    /// for movement too small to see is what made a parked prompter as
    /// expensive as a scrolling one.
    /// The scroll offset that puts the current reading position on the reading
    /// line, interpolated between the two words the fractional position sits
    /// between. Interpolation is what makes the scroll glide *through* a line
    /// break instead of stepping over it: raw word frames are line-stepped
    /// (every word in a row shares a y), so a target taken straight from one
    /// frame jumps a whole line at each boundary.
    private func interpolatedWant(cueY: CGFloat) -> CGFloat? {
        let pos = scroll.readingPosition
        let i0 = max(0, min(state.words.count - 1, Int(pos)))
        guard let f0 = wordFrames[i0] else { return nil }
        let i1 = min(state.words.count - 1, i0 + 1)
        let f1 = wordFrames[i1] ?? f0
        let frac = CGFloat(pos - Double(i0))
        let y = f0.midY + (f1.midY - f0.midY) * frac
        return cueY - y
    }

    private func tick(now: Date) {
        let cueY = scroll.cueY

        // Clamped: a tick delayed by a stall, a backgrounding or a slow
        // frame must not be paid back as one enormous jump.
        let dt = min(max(now.timeIntervalSince(scroll.lastTick ?? now), 0), 0.1)
        scroll.lastTick = now

        // Follow the reading cursor in *word space*, then drive both the
        // highlight and the scroll from that smoothed position.
        //
        // Recognition does not arrive a word at a time — the iOS 26 analyzer
        // lands words in bursts a few wide, a second or so apart. Setting the
        // highlight straight to the cursor skips the words inside each burst,
        // and the scroll chases the same jumps. Advancing a continuous
        // `readingPosition` toward the cursor at the speaking pace turns those
        // bursts into a steady word-by-word walk: every word lights up in
        // turn, and the scroll glides instead of lurching. The lit word is
        // that position rounded up and capped at the cursor (see
        // `ScrollState.displayIndex`), so it is the word being spoken, not
        // the last one heard.
        let cursor = Double(state.activeIndex)
        let wordGap = cursor - scroll.readingPosition
        let jumped = cursorJumped || wordGap < 0 || abs(wordGap) > Self.wordSnapDistance
        scroll.readingPosition = ScrollState.advance(
            position: scroll.readingPosition,
            toward: cursor,
            dt: dt,
            tau: Self.readingTau,
            jumped: jumped,
            snapDistance: Self.wordSnapDistance
        )
        cursorJumped = false

        let displayIndex = ScrollState.displayIndex(
            position: scroll.readingPosition,
            cursor: state.activeIndex,
            count: state.words.count
        )
        if displayIndex != state.displayIndex {
            state.displayIndex = displayIndex
        }

        var targetJumped = jumped
        if !isDraggingScript, !isDraggingLine, let want = interpolatedWant(cueY: cueY) {
            // A relayout (rotation, type size) moves the target a long way in
            // one frame; that is a jump to ease, not to follow.
            targetJumped = targetJumped || abs(want - scroll.target) > Self.pursuitSnapDistance
            scroll.target = want
            scroll.dragStart = want
        }
        if targetJumped { scroll.easing = true }

        // Apply the offset. The reading position advances continuously but
        // not perfectly smoothly, so the target's speed changes a little as
        // each burst arrives; following passes it through a light low-pass
        // (`followTau`) so those speed changes read as a glide. A jump is
        // eased with the slower `smoothingTau`. Either way the final write is
        // what lets the view stop being invalidated.
        let gap = scroll.target - scroll.offset
        if scroll.easing {
            if abs(gap) > Self.settleThreshold {
                scroll.offset += gap * (1 - CGFloat(exp(-dt / Double(Self.smoothingTau))))
            } else {
                scroll.easing = false
                if scroll.offset != scroll.target {
                    scroll.offset = scroll.target
                }
            }
        } else if abs(gap) > Self.settleThreshold {
            scroll.offset += gap * (1 - CGFloat(exp(-dt / Double(Self.followTau))))
        } else if scroll.offset != scroll.target {
            scroll.offset = scroll.target
        }

        if let deadline = countdownDeadline, now >= deadline {
            startListeningNow()
        }
        // Only publish a new date when the displayed second changes, rather
        // than every frame for a readout that can't show it. During a
        // pre-roll that is the countdown's own second, counted from its
        // deadline (#26); the wall clock's second boundaries fall anywhere in
        // it, which showed each number for an uneven slice of time.
        let countdownSecondChanged = countdownDeadline.map {
            PreRoll.remaining(until: $0, at: now) != PreRoll.remaining(until: $0, at: displayNow)
        } ?? false
        if countdownSecondChanged
            || Int(now.timeIntervalSince1970) != Int(displayNow.timeIntervalSince1970) {
            displayNow = now
            #if DEBUG
            RenderCost.report()
            #endif
            // The pre-roll exists so you can settle and find the lens, which
            // is exactly when you are not looking at the number counting
            // down. Tapped out instead. `startListeningNow` above has already
            // cleared the deadline by the final tick, so this doesn't fire on
            // the beat the take actually starts — that gets its own.
            // Only on the countdown's own second, not the wall clock's too.
            if countdownSecondChanged { Haptics.countdownTick() }
        }

        // Full rate while the take is live or something is actually moving.
        // A live take idles only when the reader is silent — but recognition
        // arrives in bursts, so "moving" switches on and off every few hundred
        // milliseconds; dropping the link to idle in between is what reads as
        // a lower-frame-rate, dropping-frames animation. While listening or
        // recording the link stays up (a frame that changes nothing writes
        // nothing, so it is nearly free) and only idles when no take is live.
        ticker.setActive(
            takeIsLive
            || abs(scroll.target - scroll.offset) > Self.settleThreshold
            || isDraggingScript
            || isDraggingLine
            || countdownDeadline != nil
        )
    }

    // MARK: - Chrome visibility

    /// Read from the window scene rather than `UIDevice.orientation`, which
    /// also reports face-up and face-down — neither of which changes the
    /// layout, and both of which would otherwise throw the rail to a random
    /// side when the phone is set down on a table.
    private func syncInterfaceOrientation() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let orientation = scene?.interfaceOrientation, orientation != .unknown {
            interfaceOrientation = orientation
        }
    }

    // MARK: - Take control

    /// Whole seconds still to run on the pre-roll, or nil when none is running.
    private var countdownRemaining: Int? {
        guard let deadline = countdownDeadline else { return nil }
        return PreRoll.remaining(until: deadline, at: displayNow)
    }

    /// The status line doubles as the only instruction on screen, so it has to
    /// describe the way *out* of the state you are in — not the way into the
    /// one you have left.
    ///
    /// It keyed off `isListening` alone, which meant a take whose recognition
    /// had dropped out (a fatal speech error, iOS taking the microphone) went
    /// on recording while the status invited you to "tap play to begin"
    /// something that was demonstrably already running. `takeIsLive` covers
    /// recording as well, so a live take always reads as live.
    private var statusText: String {
        if countdownRemaining != nil { return String(localized: "Get ready…") }
        return takeIsLive ? String(localized: "Tap pause to stop listening") : String(localized: "Tap play to begin")
    }

    /// Starts a take, after the pre-roll if one is configured.
    private func beginTake() {
        if state.countdownSeconds > 0 {
            // One clock read for both (#26): two reads put the deadline a few
            // microseconds past `displayNow`, and 3 + ε rounded up showed 4.
            let start = Date()
            displayNow = start
            countdownDeadline = start.addingTimeInterval(Double(state.countdownSeconds))
        } else {
            startListeningNow()
        }
    }

    /// Record used to need its own separate tap at Listen — recording without
    /// the script tracking along was never actually useful, so Record now
    /// starts the take too. Already listening (rehearsing before deciding to
    /// record) just adds the camera in, without restarting the take.
    private func beginRecordingTake() {
        if state.isListening {
            camera.startRecording()
            Haptics.recordingStarted()
        } else {
            pendingRecordOnListen = true
            beginTake()
        }
    }

    private func startListeningNow() {
        countdownDeadline = nil
        if tips.shouldShowVoiceCommandTip(commandsEnabled: state.voiceCommandsEnabled) {
            showVoiceTip = true
            tips.markVoiceCommandTipSeen()
            // Cancellable, so leaving the prompter inside the six seconds
            // doesn't leave a timer holding the view alive to write state
            // into it afterwards.
            voiceTipWorkItem?.cancel()
            let item = DispatchWorkItem { showVoiceTip = false }
            voiceTipWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
        }
        state.isListening = true
        clock.start(at: Date())
        let startsRecording = pendingRecordOnListen
        pendingRecordOnListen = false
        speech.begin(localeIdentifier: state.recognitionLocale) {
            // Only once the shared audio session is actually live. This used
            // to run on the same turn as `begin`, which is asynchronous — so
            // the file output started against a session a previous pause had
            // deactivated, and recorded the whole take with no sound.
            guard startsRecording else { return }
            camera.startRecording()
            Haptics.recordingStarted()
        }
        if !startsRecording { Haptics.takeStarted() }
    }

    private func pauseTake() {
        commandDetector.reset()
        countdownDeadline = nil
        pendingRecordOnListen = false
        if state.isListening { Haptics.takeStopped() }
        state.isListening = false
        clock.pause(at: Date())
        // Pausing never hands the audio session back. 1.5.3 released it
        // whenever the camera was idle, which fixed pausing *during* a
        // recording and left the other half: pausing *before* one meant the
        // next recording started against a dead session and captured no sound
        // at all. Pausing is not finishing — the session belongs to the
        // prompter being on screen.
        speech.end(releasingAudioSession: false)
    }

    /// Starts or tears down the capture session live, so the button's effect
    /// is visible immediately behind the script.
    private func toggleCamera() {
        guard !camera.isRecording else { return }
        state.cameraEnabled.toggle()
        if state.cameraEnabled {
            camera.configureAndStart(position: state.cameraPosition)
        } else {
            camera.stop()
        }
    }

    // MARK: - Timing

    private var elapsed: TimeInterval { clock.elapsed(at: displayNow) }

    /// The pace estimates are built from: the speaker's own once enough of the
    /// take has been read to measure it, otherwise their configured target.
    private var effectiveWPM: Double {
        ReadingPace.effectiveWPM(
            baseline: state.targetWPM,
            wordsRead: state.wordsRead,
            elapsed: elapsed
        )
    }

    private var remainingSeconds: Double {
        ReadingPace.seconds(forWords: state.wordsRemaining, wpm: effectiveWPM)
    }

    private var isMeasuringPace: Bool {
        ReadingPace.measuredWPM(wordsRead: state.wordsRead, elapsed: elapsed) != nil
    }

    private func recomputeTarget(cueY: CGFloat, animated: Bool = true) {
        guard let newTarget = interpolatedWant(cueY: cueY) else { return }
        // A change too small to see is not worth a state write — writing one
        // re-enters layout, which is how the feedback loop starts.
        guard abs(newTarget - scroll.target) > 0.5 || scroll.offset == 0 else { return }
        // Whether the script was at rest *before* this new target arrived.
        let wasSettled = abs(scroll.target - scroll.offset) <= Self.settleThreshold
        scroll.target = newTarget
        scroll.dragStart = newTarget
        // Wake the ticker here rather than letting it discover the new target
        // on its own next frame. Parked on the reading line it idles at
        // `PrompterTicker.idleFrameRate`, so that discovery is up to 100ms
        // away — a delay on *every* word, which is what made following a
        // speaker feel laggy even though the cursor itself had already moved.
        ticker.setActive(true)
        // The first layout has nothing to animate from: snap, or the opening
        // line sits below the reading line until the cursor happens to move.
        //
        // Otherwise a re-measurement (`animated: false`) may only snap when
        // the script was already at rest. Doing it mid-scroll writes `scroll.offset`
        // out from under an animation in flight, which lands as a teleport —
        // the script stalls, then jumps. A re-measure during a scroll just
        // moves the target and lets the smoothing above absorb it.
        if scroll.offset == 0 || (!animated && wasSettled) {
            scroll.offset = newTarget
        } else {
            // A re-target mid-scroll must not teleport: mark it for easing so
            // the offset glides to the new position rather than jumping.
            scroll.easing = true
        }
    }

    private func showError(_ msg: String) {
        errorMessage = msg
        errorWorkItem?.cancel()
        let item = DispatchWorkItem { errorMessage = nil }
        errorWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
    }

    private func showNotice(_ msg: String, icon: String = "checkmark.circle.fill", seconds: Double = 4) {
        noticeMessage = msg
        noticeIcon = icon
        noticeWorkItem?.cancel()
        let item = DispatchWorkItem { noticeMessage = nil }
        noticeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// A small circular control for the things that aren't part of running a
    /// take: camera, settings, exit.
    @ViewBuilder
    private func glassButton(icon: String, label: LocalizedStringKey, id: String, tinted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tinted ? Self.accent : .white.opacity(0.9))
                .frame(width: Self.glassButtonSize, height: Self.glassButtonSize)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func timeString(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Fades a control out of the way during a take, and takes it out of the
/// hit-testing while hidden so an invisible button can't be tapped.
/// Recedes the take controls during a take without taking them away.
private struct ScrollFlow: View {
    @ObservedObject var state: TeleprompterState
    @Binding var wordFrames: [Int: CGRect]
    /// Lead-in space so the first word can sit on the reading line, and tail
    /// space so the last word can scroll up to it. Driven by the live geometry
    /// rather than `UIScreen`, which reports the wrong height in landscape.
    let topInset: CGFloat
    let bottomInset: CGFloat
    /// Extra side padding so the script clears the landscape control rail.
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0

    /// `VStack`/`.frame` only know leading/center/trailing; a justified
    /// block still reads left-to-right at the block level, since it's each
    /// wrapped row inside `FlowLayout` that does the stretching.
    /// In a right-to-left script "leading" is the right edge (#20).
    private var horizontalAlignment: HorizontalAlignment {
        switch (state.textAlignment, state.isRightToLeft) {
        case (.leading, false), (.justified, false), (.trailing, true): .leading
        case (.center, _): .center
        case (.trailing, false), (.leading, true), (.justified, true): .trailing
        }
    }

    private var frameAlignment: Alignment {
        switch (state.textAlignment, state.isRightToLeft) {
        case (.leading, false), (.justified, false), (.trailing, true): .leading
        case (.center, _): .center
        case (.trailing, false), (.leading, true), (.justified, true): .trailing
        }
    }

    var body: some View {
        #if DEBUG
        let _ = RenderCost.scriptBody()
        #endif
        VStack(alignment: horizontalAlignment, spacing: state.fontSize * 0.35) {
            ForEach(state.lines) { line in
                if line.isBlank {
                    // A blank line in the editor becomes real space here, so
                    // pauses and ad-lib room survive into the prompter.
                    Color.clear.frame(height: state.fontSize * 0.9)
                } else {
                    let layout = PrompterView.lineLayout(
                        for: line, textAlignment: state.textAlignment,
                        scriptIsRightToLeft: state.isRightToLeft)
                    FlowLayout(spacing: 8, lineSpacing: PrompterView.scriptLineSpacing, alignment: layout.alignment, fontSize: state.fontSize, rightToLeft: layout.rightToLeft) {
                        ForEach(line.tokens) { token in
                            tokenView(token)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .padding(.leading, leadingInset)
        .padding(.trailing, trailingInset)
        .padding(.top, topInset)
        .padding(.bottom, bottomInset)
        .onPreferenceChange(WordFramePreferenceKey.self) { frames in
            // Only when something actually moved.
            //
            // This wrote unconditionally, and the write is `@State` on the
            // prompter: layout publishes the preference, the write invalidates
            // the view, the view re-renders, which lays out, which publishes
            // again. Measured on a device, the prompter's body was rebuilding
            // 80-120 times a second while the script moved, and that — not the
            // per-word views — is what dropped capture frames.
            //
            // Nearly all of those writes carried **identical** values: these
            // frames are in the flow's own coordinate space, so scrolling does
            // not move them. Only a real relayout does — a type size change, a
            // rotation, an edit, rewrapping.
            //
            // Comparing a few hundred rects is trivially cheaper than
            // rebuilding the screen, and this leaves the frames themselves
            // exactly as they were: same source, same values, fewer writes.
            guard wordFrames != frames else { return }
            wordFrames = frames
        }
        // NOTE: each word is deliberately left as its own accessibility
        // element. Grouping the script into one element reads far better
        // under VoiceOver — currently it is one swipe per word — but the
        // reading-line geometry tests locate words through the accessibility
        // tree (`app.staticTexts["Welcome"]`), and those are the tests that
        // caught the line being 45pt out of register. Fixing the VoiceOver
        // experience means giving those assertions another way to find a
        // word first.
    }

    @ViewBuilder
    private func tokenView(_ token: ScriptToken) -> some View {
        switch token.kind {
        case .word(let word):
            wordView(word)
        case .hint(let text):
            hintView(text)
        }
    }

    /// A speaker hint: text in [square brackets] that the speaker sees and the
    /// recogniser never does. Italic and dimmer than the script, at the same
    /// type size. It carries no highlight and publishes no word frame, so the
    /// cursor, the reading line and VisualLines only ever know about spoken
    /// words.
    ///
    /// An opaque grey, never a translucent white: the dark edge around the
    /// script is a shadow under the whole layer, so a translucent fill would
    /// let the video show through the letters (amendment 6).
    private func hintView(_ text: String) -> some View {
        Text(text)
            .font(.system(size: state.fontSize, weight: .regular, design: .default).italic())
            .foregroundStyle(Color(white: 0.55))
    }

    @ViewBuilder
    private func wordView(_ word: ScriptWord) -> some View {
        let wordState = state.state(for: word.id)
        let wordsBehind = state.displayIndex - word.id
        // System type, not a serif: SF is drawn for screen legibility at a
        // glance, which is the whole job here — you read this in your
        // peripheral vision while looking at a lens.
        let wordWeight: Font.Weight = wordState == .spoken ? .semibold : .bold
        // The dark edge that keeps words readable over video is drawn once
        // for the whole script in `scriptLayer`, not here per word (#24).
        Text(word.raw)
            .font(.system(size: state.fontSize, weight: wordWeight, design: .default))
            .foregroundStyle(color(for: wordState, wordsBehind: wordsBehind))
            // Reserve the word's width at its widest (bold) rendering. Without
            // this, a word narrowing to semibold the moment it's marked spoken
            // frees up row space, and FlowLayout can pull the next — still
            // unread — word up onto the row above, mid-take.
            .frame(width: Self.boldWidth(word.raw, fontSize: state.fontSize), alignment: .leading)
            .background(
                GeometryReader { g in
                    Color.clear.preference(
                        key: WordFramePreferenceKey.self,
                        value: [word.id: g.frame(in: .named("flow"))]
                    )
                }
            )
    }

    private func color(for wordState: WordState, wordsBehind: Int) -> Color {
        switch wordState {
        // Read text fades with distance rather than dropping to one flat grey,
        // so the line just spoken can still be read from across a room; the
        // current word is picked out in the accent colour, and what's still to
        // read stays at full brightness because that's what's being read.
        case .spoken:
            return Color(white: ReadTextFade.brightness(
                wordsBehind: wordsBehind, floor: state.readTextFloor))
        case .active: return PrompterView.accent
        case .upcoming: return Color(white: 0.97)
        }
    }

    /// Per-type so it survives this struct being recreated every render;
    /// bounded in practice by (unique words) × (font sizes the slider offers).
    ///
    /// Nested by size rather than keyed by an interpolated `"\(size)_\(word)"`
    /// string: this is read once per word per body evaluation, and building a
    /// throwaway String each time to look up a cache made the cache cost about
    /// as much as the measurement it was avoiding.
    private static var boldWidthCache: [CGFloat: [String: CGFloat]] = [:]

    private static func boldWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        if let cached = boldWidthCache[fontSize]?[text] { return cached }
        let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        boldWidthCache[fontSize, default: [:]][text] = width
        return width
    }
}

