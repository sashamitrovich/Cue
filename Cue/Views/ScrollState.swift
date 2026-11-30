import Combine
import CoreGraphics
import Foundation
import SwiftUI

/// The prompter's per-frame scroll state, deliberately kept out of `@State`.
///
/// Measured on a device: while the script was moving, `PrompterView.body` was
/// being re-evaluated **about a hundred times a second** — roughly twice per
/// display frame — and every one of those rebuilt and diffed the whole
/// prompter: ground, camera layer, script, chrome, tally, banners, overlays.
/// That, and not the per-word views, is what dropped capture frames. The proof
/// was that reducing the script's own rebuilds from ~50/s to ~2/s changed
/// nothing, while dragging the script with no speech at all still stuttered.
///
/// The cause was four `@State` values changing every tick — the offset, its
/// target, the last tick time and the cue position. A `@State` write
/// invalidates the view that owns it, so a prompter whose job is to move
/// something sixty times a second was rebuilding its entire interface at that
/// rate.
///
/// Holding them here fixes that in two ways:
///
/// - `PrompterView` keeps this in `@State`, which **stores** a reference
///   without subscribing to it. Only `@StateObject` and `@ObservedObject`
///   subscribe. So writing to any of this no longer invalidates the prompter.
/// - Only `offset` is `@Published`, because only `offset` changes what is
///   drawn. The rest are ordinary properties: the pursuit needs them every
///   frame but nothing renders from them, and publishing them would put the
///   invalidation straight back.
///
/// `ScrollingScript` is the one view that observes this, so a frame of
/// scrolling re-applies one `.offset` rather than rebuilding a screen.
final class ScrollState: ObservableObject {
    /// Where the script is drawn. The only value here that anything renders
    /// from, and so the only one that publishes.
    @Published var offset: CGFloat = 0

    /// Where the script is travelling to. Written every frame by the pursuit
    /// and read by it on the next one; nothing draws from it.
    var target: CGFloat = 0
    /// True while a deliberate jump (a restart, a re-anchor, a drag landing on
    /// a word, a cue-line or font change) is eased into. Normal following does
    /// not set it: the pursuit already moves the target continuously, so the
    /// offset tracks it directly. Only a jump gets the exponential easing,
    /// because that is what turns a snap into a short glide.
    var easing: Bool = false
    /// Where the offset was when the current drag began.
    var dragStart: CGFloat = 0
    /// Timestamp of the previous tick, for frame-rate-independent smoothing.
    var lastTick: Date?
    /// The reading line's position, captured for the ticker's callback, which
    /// is registered once and so cannot close over a fresh `cueY` each frame.
    var cueY: CGFloat = 0

    /// The fractional word index the display currently shows. Advanced toward
    /// `TeleprompterState.activeIndex` each tick (see the prompter's `tick`),
    /// so the highlight and scroll follow one continuous position rather than
    /// the raw recognition cursor, which advances in bursts.
    var readingPosition: Double = 0
}

extension ScrollState {
    /// Advances a fractional reading position toward the cursor. Pure and
    /// date-injected so the smoothing can be unit tested.
    ///
    /// - A deliberate move (`jumped`), a backward cursor, or a gap past
    ///   `snapDistance` snaps straight there.
    /// - Otherwise it glides toward the cursor with an exponential time
    ///   constant `tau` — tight enough that the active word stays on the
    ///   reading line, smooth enough that each recognised word arrives as a
    ///   glide rather than a step.
    static func advance(
        position: Double,
        toward cursor: Double,
        dt: Double,
        tau: Double,
        jumped: Bool,
        snapDistance: Double
    ) -> Double {
        let gap = cursor - position
        if jumped || gap < 0 || abs(gap) > snapDistance { return cursor }
        return position + gap * (1 - exp(-dt / tau))
    }

    /// The word the display lights for a given reading position.
    ///
    /// The cursor (`TeleprompterState.activeIndex`) already points at the word
    /// being spoken: it sits one past the last word heard. `readingPosition`
    /// glides toward it exponentially, so it stays just below the cursor and
    /// never reaches it. Rounding down would therefore light the last heard
    /// word, one behind the reader, and at rest the final word of a script
    /// would never light. So this rounds up, which lights the cursor word for
    /// most of each word's time, and caps the result at the cursor: the
    /// matcher's own claim is the furthest the display may ever go. `advance`
    /// already keeps the position at or below the cursor, so the cap is a
    /// guard that only acts if that ever stops being true.
    /// The result is always a valid index, `0...count - 1` (0 when empty).
    static func displayIndex(position: Double, cursor: Int, count: Int) -> Int {
        let lit = min(cursor, Int(position.rounded(.up)))
        return max(0, min(count - 1, lit))
    }
}

/// Applies the scroll offset, and is the only thing that redraws when it
/// changes.
///
/// A `ViewModifier` rather than a wrapper view, so it drops into the existing
/// modifier chain where `.offset(y:)` used to be. It observes `ScrollState`;
/// the prompter merely stores it. So a frame of scrolling re-evaluates this
/// one modifier instead of rebuilding the whole prompter — which is what was
/// happening a hundred times a second, and what dropped capture frames.
struct ScrollOffset: ViewModifier {
    @ObservedObject var scroll: ScrollState

    func body(content: Content) -> some View {
        content.offset(y: scroll.offset)
    }
}
