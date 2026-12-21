// Live Activity (Dynamic Island / lock screen) lyrics.
//
// This file is compiled into two targets:
//   * CodaCore (via the SwiftPM package, Sources/Coda) — the app side that
//     requests and updates the activity, and
//   * CodaLyricsWidget (ios/CodaLyricsWidget) — the widget extension that
//     renders it.
// ActivityKit matches an activity to its extension by the attributes type,
// so both sides must see the exact same declaration. Keep it dependency-free:
// no CodaCore model types may leak in here, because the extension does not
// link CodaCore.
#if os(iOS)
import ActivityKit
import Foundation

struct CodaLyricsActivityAttributes: ActivityAttributes {
    /// Everything that changes while a song plays. Sent on every lyric-line
    /// change, so it stays tiny: two short strings and a few numbers, well
    /// under ActivityKit's 4 KB content-state budget. No image data — the
    /// cover is identified by `artworkURLString` on the attributes instead.
    struct ContentState: Codable, Hashable {
        /// The lyric line being sung right now (already trimmed; "♪" during
        /// instrumental breaks).
        var currentLine: String
        /// The next non-empty line, shown smaller under the current one.
        var nextLine: String?
        var isPlaying: Bool
        /// Playback position in seconds at `updatedAt`. The widget renders a
        /// static progress bar from this; it is refreshed on every line
        /// change, which is often enough for a progress indicator and avoids
        /// burning the Live Activity update budget on a ticking clock.
        var elapsed: TimeInterval
        var duration: TimeInterval
        var updatedAt: Date

        var progressFraction: Double {
            guard duration > 0 else { return 0 }
            return min(max(elapsed / duration, 0), 1)
        }
    }

    /// Fixed for the lifetime of one activity. A track change therefore ends
    /// the old activity and requests a new one (attributes are immutable).
    var trackID: Int
    var title: String
    var artist: String
    var album: String
    /// Cover-art URL identifying the artwork. The extension currently shows
    /// a placeholder instead of the image: Live Activity views cannot load
    /// remote images, and passing the bitmap would need an App Group shared
    /// container (extra entitlement + provisioning). The URL is carried so
    /// that upgrade needs no attributes change.
    var artworkURLString: String?
}
#endif
