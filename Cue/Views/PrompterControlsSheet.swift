import SwiftUI

/// Everything you can tune while the prompter is open.
///
/// Standard grouped sections with real headers and footers: the footer says
/// what the section is *for*, so no control needs an explanation bolted onto
/// it. Camera sections appear only when the camera is on, and each individual
/// row is conditional on what this iPhone's camera actually supports.
struct PrompterControlsSheet: View {
    @ObservedObject var camera: CameraController
    @ObservedObject var state: TeleprompterState
    /// Which orientation's values the reading line, margins and text position
    /// bind to. Chosen from live geometry by the prompter, never the latched
    /// `isLandscapeLayout`.
    var isLandscape: Bool = false
    /// Phones store the landscape text position camera-relative; iPad and Mac
    /// store it physically.
    var isPhone: Bool = true
    /// In phone landscape, which edge the take-button strip (and therefore
    /// the camera's opposite side) is on.
    var stripOnLeading: Bool = false
    #if DEBUG
    @AppStorage(SpeechTracker.classicEngineKey) private var classicSpeechEngine = false
    #endif
    /// Set when this is shown as the side panel rather than as a sheet.
    /// `@Environment(\.dismiss)` does nothing in an overlay, so without this
    /// the panel would have a Done button that cannot close it.
    var onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private var isPanel: Bool { onClose != nil }

    private var hasAdjustableCapture: Bool {
        camera.capabilities.supportsHDR
            || camera.capabilities.supportsStabilization
            || camera.capabilities.supportsLowLightBoost
    }

    /// Fraction of the screen the sheet is allowed. Deliberately under half:
    /// the reading line sits high on the screen by design, so what stays
    /// uncovered is the part being read. The sheet is phone portrait only
    /// now; iPad, Mac and phone landscape use the see-through side panel.
    static let sheetHeight: CGFloat = 0.45

    /// The translucent row background over the dark see-through backdrop.
    /// No material and no blur: the script has to stay readable through it.
    private static let rowBackground = Color.white.opacity(0.08)

    /// Behind the panel and the sheet. Dark enough that labels and sliders
    /// read over white script, clear enough that the script still shows. At
    /// 0.45 the two ran into each other on iPad.
    static let backdrop = Color.black.opacity(0.82)

    // MARK: - Orientation bindings

    private var sideMargin: Binding<CGFloat> {
        Binding(
            get: { isLandscape ? state.landscapeSideMargin : state.sideMargin },
            set: { value in
                if isLandscape { state.landscapeSideMargin = value } else { state.sideMargin = value }
            })
    }

    private var cueLineFraction: Binding<Double> {
        Binding(
            get: { isLandscape ? state.landscapeCueLineFraction : state.cueLineFraction },
            set: { value in
                if isLandscape { state.landscapeCueLineFraction = value } else { state.cueLineFraction = value }
            })
    }

    /// The text position the reader sees, physically: -1 is the left edge, +1
    /// the right. On a phone in landscape the stored value is camera-relative,
    /// so the binding converts through the Step A helper using the strip side.
    private var textPosition: Binding<CGFloat> {
        Binding(
            get: {
                if isLandscape {
                    return isPhone
                        ? LandscapeTextPosition.physical(stored: state.landscapeTextPosition,
                                                         stripOnLeading: stripOnLeading)
                        : state.landscapeTextPosition
                }
                return state.textPosition
            },
            set: { value in
                if isLandscape {
                    state.landscapeTextPosition = isPhone
                        ? LandscapeTextPosition.stored(physical: value, stripOnLeading: stripOnLeading)
                        : value
                } else {
                    state.textPosition = value
                }
            })
    }

    /// The text position slider's value as the reader sees it — physical,
    /// not the camera-relative value stored on a phone in landscape.
    private func textPositionLabel(_ position: CGFloat) -> String {
        let percent = Int((abs(position) * 100).rounded())
        if percent == 0 {
            return String(localized: "Centred", comment: "Text position slider value at the centre")
        }
        if position < 0 {
            return String(localized: "Left \(percent)%", comment: "Text position slider value, left of centre")
        }
        return String(localized: "Right \(percent)%", comment: "Text position slider value, right of centre")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                readingSection
                timingSection
                voiceSection
                if state.cameraEnabled {
                    legibilitySection
                    qualitySection
                    if hasAdjustableCapture { captureSection }
                }
            }
            // Named so a UI test can scroll *this* Form rather than guessing
            // which scrollable element it found. In landscape the Form is an
            // overlay panel occupying part of the width, and a drag aimed at
            // the screen instead lands on the script beside it and scrolls
            // nothing — which is how the margin-slider test failed twice.
            .accessibilityIdentifier("prompterSettingsForm")
            .tint(PrompterView.accent)
            // See-through: no Form background, no material, no blur. The
            // dark backdrop is the panel's own background below, or the
            // sheet's presentation background on iOS 16.4+.
            .scrollContentBackground(.hidden)
        }
        // Panel mode draws its own dark backdrop; sheet mode gets the same
        // backdrop from `presentationBackground` on iOS 16.4+ and otherwise
        // stays the system's opaque sheet (the accepted limit on 16.0–16.3).
        .background {
            if isPanel { Self.backdrop }
        }
        .modifier(PrompterSheetStyle(isPanel: isPanel))
        .modifier(PanelSwallowsMouseDrags(active: isPanel))
        .tint(PrompterView.accent)
        .preferredColorScheme(.dark)
    }

    /// Title and Done in BOTH modes. NavigationStack was removed: its bar is
    /// opaque in an overlay panel, and the header has to sit on the see-through
    /// backdrop instead.
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Prompter")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button("Done") {
                if let onClose { onClose() } else { dismiss() }
            }
            .fontWeight(.semibold)
            .accessibilityIdentifier("done")
        }
        .padding(.horizontal, 16)
        .padding(.top, isPanel ? 14 : 18)
        .padding(.bottom, 10)
        .background(Color.white.opacity(0.06))
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
        }
        // In the side panel a drag on the header must not reach the prompter
        // behind and scroll the script. In the sheet it stays free, so the
        // sheet can still be dragged down.
        .contentShape(Rectangle())
        .gesture(DragGesture(), including: isPanel ? .all : .subviews)
    }

    // MARK: - Reading

    private var readingSection: some View {
        Section {
            labelledSlider(
                "Reading line",
                id: "Reading line",
                value: cueLineFraction,
                range: 0...1,
                display: "\(Int(cueLineFraction.wrappedValue * 100))%",
                icons: ("arrow.up.to.line", "arrow.down.to.line")
            )
            labelledSlider(
                "Text size",
                id: "Text size",
                value: $state.fontSize,
                range: 20...64,
                step: 1,
                display: "\(Int(state.fontSize))",
                icons: ("textformat.size.smaller", "textformat.size.larger")
            )
            labelledSlider(
                "Already read text dimming",
                id: "Already read text dimming",
                value: $state.readTextFloor,
                range: ReadTextFade.floorRange,
                display: "\(Int(state.readTextFloor * 100))%",
                icons: ("circle.dotted", "circle.fill")
            )
            labelledSlider(
                "Side margins",
                id: "Side margins",
                value: sideMargin,
                range: ScriptMargins.range,
                step: 4,
                display: sideMargin.wrappedValue == 0
                    ? String(localized: "None", comment: "Side margins slider value at zero")
                    : "\(ScriptMargins.percent(sideMargin.wrappedValue))%",
                icons: ("arrow.right.and.line.vertical.and.arrow.left", "arrow.left.and.line.vertical.and.arrow.right")
            )
            // Right after Side margins: it moves the same column, and it is
            // disabled at margin 0 because the column has no spare room to
            // move into (amendment 2). The row carries its own hint so the
            // disabled state explains itself.
            VStack(alignment: .leading, spacing: 4) {
                labelledSlider(
                    "Text position",
                    id: "Text position",
                    value: textPosition,
                    range: -1...1,
                    step: 0.05,
                    display: textPositionLabel(textPosition.wrappedValue),
                    icons: ("arrow.left", "arrow.right")
                )
                .disabled(sideMargin.wrappedValue == 0)
                if sideMargin.wrappedValue == 0 {
                    Text("Widen the side margins to make room to move the text.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Picker("Text alignment", selection: $state.textAlignment) {
                ForEach(ScriptAlignment.allCases) { option in
                    Image(systemName: option.symbolName).tag(option)
                }
            }
            .pickerStyle(.segmented)
            Toggle("Mirror", isOn: $state.mirror)
        } header: {
            // No footer. These are the settings whose effect you can see on
            // the script while you change them, which is the whole reason the
            // panel leaves it visible — a paragraph explaining what you are
            // already watching happen is just something else to read.
            Text("Reading")
        }
        .listRowBackground(Self.rowBackground)
    }

    // MARK: - Timing

    private var timingSection: some View {
        Section {
            Toggle("Show timing", isOn: $state.showTiming)
            Picker("Countdown", selection: $state.countdownSeconds) {
                ForEach(TeleprompterState.countdownOptions, id: \.self) { seconds in
                    Text(seconds == 0 ? "Off" : "\(seconds)s").tag(seconds)
                }
            }
            .pickerStyle(.segmented)
            labelledSlider(
                "Pace",
                id: "Pace",
                value: $state.targetWPM,
                range: ReadingPace.wpmRange,
                step: 5,
                // The slider takes a plain String, so translate it here (#23).
                display: String(localized: "\(Int(state.targetWPM)) wpm"),
                icons: ("tortoise.fill", "hare.fill")
            )
        } header: {
            Text("Timing")
        } footer: {
            Text("Your target pace drives the estimate until you've read enough of a take for On Cue to measure your real one.")
        }
        .listRowBackground(Self.rowBackground)
    }

    // MARK: - Voice control

    private var voiceSection: some View {
        Section {
            LanguagePickerContent(selection: Binding(
                get: { state.recognitionLocale },
                set: { state.recognitionLocale = $0 }
            ))
            .pickerStyle(.menu)
            Toggle("Voice commands", isOn: $state.voiceCommandsEnabled)
            #if DEBUG
            // A/B for #25: the next take uses the engine picked here.
            Toggle(isOn: $classicSpeechEngine) {
                Text(verbatim: "DEBUG: classic speech engine")
            }
            Button {
                SpeechModelDownloads.shared.releaseAllForTesting()
            } label: {
                Text(verbatim: "DEBUG: release downloaded languages")
            }
            #endif
        } header: {
            Text("Voice control")
        } footer: {
            // The language row comes first because nothing else in this
            // section — or in the app — works until it is right: the
            // prompter simply does not move when it is listening for the
            // wrong one.
            Text("On Cue follows your script in the language set here; a new take uses it. Say \"scroll up\" to step back a line, or \"scroll down\" to step forward — repeat to go further. Command words are not read as script. If your script itself says one of these phrases at that point, it is read rather than obeyed; turn this off if it still gets in the way. Spoken commands are recognised in English only, whatever language the script is in.")
        }
        .listRowBackground(Self.rowBackground)
    }

    // MARK: - Legibility

    private var legibilitySection: some View {
        Section {
            labelledSlider(
                "Text",
                id: "Text",
                value: $state.textOpacity,
                range: 0.3...1.0,
                display: "\(Int(state.textOpacity * 100))%",
                icons: ("circle.lefthalf.filled", "circle.fill")
            )
            labelledSlider(
                "Dim",
                id: "Dim",
                value: $state.cameraDimming,
                range: 0.0...0.85,
                display: "\(Int(state.cameraDimming * 100))%",
                icons: ("sun.max.fill", "moon.fill")
            )
        } header: {
            Text("Over the camera")
        } footer: {
            Text("Raise Dim to darken the picture behind the words. Lower Text to see more of yourself through them.")
        }
        .listRowBackground(Self.rowBackground)
    }

    // MARK: - Camera

    @ViewBuilder
    private var qualitySection: some View {
        if let mode = camera.selectedMode, let tier = camera.selectedTier {
            Section {
                if camera.capabilities.qualityTiers.count > 1 {
                    Picker("Size", selection: Binding(
                        get: { tier },
                        set: { camera.selectTier($0) }
                    )) {
                        ForEach(camera.capabilities.qualityTiers) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                if tier.frameRates.count > 1 {
                    Picker("Frame rate", selection: Binding(
                        get: { mode.frameRate },
                        set: { camera.apply(VideoMode(height: tier.height, frameRate: $0)) }
                    )) {
                        ForEach(tier.frameRates, id: \.self) { rate in
                            Text("\(Int(rate))").tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            } header: {
                Text("Video quality")
            } footer: {
                // What this iPhone actually reports — ground truth behind the
                // controls above.
                Text(camera.isRecording
                     ? String(localized: "Stop recording to change quality.")
                     : qualitySummary)
            }
            .disabled(camera.isRecording)
            .listRowBackground(Self.rowBackground)
        }
    }

    /// Built from translated pieces: a concatenated `String` is never looked up.
    private var qualitySummary: String {
        let tiers = camera.capabilities.qualityTiers.map { tier in
            let rates = tier.frameRates.map { "\(Int($0))" }.joined(separator: "/")
            return String(localized: "\(tier.label) at \(rates) fps")
        }.joined(separator: ", ")
        return String(localized: "This camera offers \(tiers).")
    }

    private var captureSection: some View {
        Section("Capture") {
            if camera.capabilities.supportsHDR {
                Toggle("HDR video", isOn: Binding(
                    get: { camera.hdrEnabled },
                    set: { camera.setHDR($0) }
                ))
            }
            if camera.capabilities.supportsStabilization {
                Toggle("Stabilisation", isOn: Binding(
                    get: { camera.stabilizationEnabled },
                    set: { camera.setStabilization($0) }
                ))
            }
            if camera.capabilities.supportsLowLightBoost {
                Toggle("Low-light boost", isOn: Binding(
                    get: { camera.lowLightBoostEnabled },
                    set: { camera.setLowLightBoost($0) }
                ))
            }
        }
        .listRowBackground(Self.rowBackground)
    }

    // MARK: - Shared row

    /// A slider row in the shape iOS uses for these: title and current value
    /// on one line, the slider beneath it flanked by symbols showing which way
    /// is which.
    /// `title` is shown translated; `id` is the slider's stable identifier for
    /// the UI tests, kept as the English title so it never changes (#21).
    private func labelledSlider<V: BinaryFloatingPoint>(
        _ title: LocalizedStringKey,
        id: String,
        value: Binding<V>,
        range: ClosedRange<V>,
        step: V.Stride? = nil,
        display: String,
        icons: (String, String)
    ) -> some View where V.Stride: BinaryFloatingPoint {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(display)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            HStack(spacing: 10) {
                Image(systemName: icons.0)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Group {
                    if let step {
                        Slider(value: value, in: range, step: step)
                    } else {
                        Slider(value: value, in: range)
                    }
                }
                .accessibilityIdentifier(id)
                Image(systemName: icons.1)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// `presentationBackgroundInteraction` arrived in iOS 16.4 and the app still
/// supports 16.0, where the sheet keeps its dimming scrim — the script behind
/// is visible but dimmed rather than fully live.
private struct UncoveredPrompter: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackgroundInteraction(
                .enabled(upThrough: .fraction(PrompterControlsSheet.sheetHeight))
            )
        } else {
            content
        }
    }
}

/// Sheet presentation for phone portrait only. The side panel is an overlay
/// with its own Done button, so it needs none of this.
private struct PrompterSheetStyle: ViewModifier {
    let isPanel: Bool

    func body(content: Content) -> some View {
        if isPanel {
            content
        } else {
            content
                // One detent, not two. These are the settings whose effect you can
                // only judge by looking at the script, so the script has to stay on
                // screen while you change them — and with a `.large` detent in the
                // set, a drag anywhere in the Form expanded the sheet to full screen
                // and covered the very thing being adjusted. A single detent has
                // nothing to expand to, so that same drag scrolls the Form instead.
                .presentationDetents([.fraction(PrompterControlsSheet.sheetHeight)])
                .presentationDragIndicator(.visible)
                // Leaves the prompter behind undimmed and still interactive, so the
                // script reads normally rather than through the sheet's scrim.
                .modifier(UncoveredPrompter())
                .modifier(SeeThroughSheetBackground())
        }
    }
}

/// The dark see-through sheet backdrop on iOS 16.4+; below that the sheet
/// keeps the system's opaque background (the accepted limit on 16.0–16.3).
/// The system's sheet glass on iOS 26+ still blurs what is behind it; the
/// script above the sheet stays sharp.
private struct SeeThroughSheetBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(PrompterControlsSheet.backdrop)
        } else {
            content
        }
    }
}

/// On the Mac a click-drag does not scroll a Form, so it would fall through to
/// the prompter behind and drag the script. On iPhone and iPad the Form's own
/// scrolling already takes the drag.
private struct PanelSwallowsMouseDrags: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
            .contentShape(Rectangle())
            .gesture(DragGesture(), including: active ? .all : .subviews)
        #else
        content
        #endif
    }
}
