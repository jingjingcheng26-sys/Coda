#if os(iOS)
import ActivityKit
import Combine
import Foundation

/// Drives the lyrics Live Activity (Dynamic Island + lock screen) from the
/// player's published state.
///
/// Update policy, dictated by ActivityKit's update budget: the activity is
/// only touched when something visible changes — a new track, a new lyric
/// line, play/pause, or a seek. There is deliberately no per-second timer;
/// the progress bar is refreshed as a side effect of line changes. Each
/// update carries a `staleDate` at the next line's start so the system knows
/// when the shown line stops being current even if an update is throttled.
/// `NSSupportsLiveActivitiesFrequentUpdates` is declared in Info.plist
/// because lyric lines change every few seconds; the user can still turn
/// frequent updates (or Live Activities entirely) off in Settings, in which
/// case this manager silently does nothing.
@available(iOS 16.1, *)
@MainActor
final class LyricsLiveActivityManager {
    static let shared = LyricsLiveActivityManager()

    private weak var player: PlayerService?
    private var cancellables: Set<AnyCancellable> = []
    private var activity: Activity<CodaLyricsActivityAttributes>?
    private var refreshScheduled = false

    /// Last state actually sent, for de-duplication: the publishers below
    /// fire far more often than the visible state changes.
    private var lastSentTrackID: Int?
    private var lastSentState: CodaLyricsActivityAttributes.ContentState?

    private init() {}

    func attach(to player: PlayerService) {
        self.player = player
        cancellables.removeAll()

        // A previous process may have left an activity behind (force-quit,
        // crash). It shows a song that is no longer playing; end it and let
        // refresh() start a fresh one if playback is actually running.
        for stale in Activity<CodaLyricsActivityAttributes>.activities {
            Task { await Self.end(stale) }
        }
        activity = nil
        lastSentTrackID = nil
        lastSentState = nil

        // @Published emits before the new value is stored, so every sink
        // defers to the next main-runloop pass and refresh() then reads the
        // player's current values directly. scheduleRefresh() coalesces the
        // burst of emissions a track change produces into one update.
        let schedule: () -> Void = { [weak self] in self?.scheduleRefresh() }
        player.$currentTrack.sink { _ in schedule() }.store(in: &cancellables)
        player.$isPlaying.sink { _ in schedule() }.store(in: &cancellables)
        player.$isBuffering.sink { _ in schedule() }.store(in: &cancellables)
        player.$lyrics.sink { _ in schedule() }.store(in: &cancellables)
        player.$duration.sink { _ in schedule() }.store(in: &cancellables)
        player.lyricsCursor.$activeIndex.sink { _ in schedule() }.store(in: &cancellables)

        scheduleRefresh()
    }

    /// Playback stopped / queue cleared (NowPlayingManager.clear()).
    func endAll() {
        guard let activity else { return }
        self.activity = nil
        lastSentTrackID = nil
        lastSentState = nil
        Task { await Self.end(activity) }
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    private func refresh() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            // User turned Live Activities off for Coda in Settings.
            endAll()
            return
        }
        guard let player, let track = player.currentTrack,
              let lyrics = player.lyrics, !lyrics.synchronizedLines.isEmpty else {
            // No track, or no lyrics for it: the system Now Playing surface
            // already covers title/controls, so no activity.
            endAll()
            return
        }
        // Don't pop an island for a restored, paused session. Once an
        // activity exists it is kept (and updated) through pauses.
        guard player.isPlaying || activity != nil else { return }

        let lines = lyrics.synchronizedLines
        let elapsed = max(player.livePlaybackTime, 0)
        // The cursor reports no active line during intros and instrumental
        // gaps; fall back to the last line whose time has passed so the
        // island shows lyrics instead of a placeholder.
        let activeIndex = player.lyricsCursor.activeIndex
            ?? lines.indices.last { lines[$0].time <= elapsed }
        let currentText = activeIndex.flatMap { lines.indices.contains($0) ? lines[$0].text : nil }?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nextIndex = lines.indices.first {
            $0 > (activeIndex ?? -1)
                && !lines[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let nextText = nextIndex.map {
            lines[$0].text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let duration = player.duration > 0 ? player.duration : track.duration
        let state = CodaLyricsActivityAttributes.ContentState(
            // During an intro/gap show the upcoming line rather than ♪.
            currentLine: Self.truncated(currentText.isEmpty ? (nextText ?? "♪") : currentText),
            nextLine: nextText.map { Self.truncated($0) },
            isPlaying: player.isPlaying,
            elapsed: elapsed,
            duration: duration,
            updatedAt: Date()
        )
        let staleDate = staleDate(player: player, lines: lines, nextIndex: nextIndex,
                                  elapsed: elapsed, duration: duration)

        if let activity, activity.attributes.trackID == track.id {
            guard shouldSend(state) else { return }
            lastSentTrackID = track.id
            lastSentState = state
            Task { await Self.update(activity, state: state, staleDate: staleDate) }
            return
        }

        // New track (attributes are immutable) or first start.
        endAll()
        let attributes = CodaLyricsActivityAttributes(
            trackID: track.id,
            title: track.name,
            artist: track.artistNames,
            album: track.album.name,
            artworkURLString: track.album.picUrl?.resizedImageURL(256)?.absoluteString
        )
        do {
            activity = try Self.request(attributes: attributes, state: state, staleDate: staleDate)
            lastSentTrackID = track.id
            lastSentState = state
        } catch {
            // Activities disabled, over the per-app limit, etc. Lyrics in the
            // island are an enhancement; never surface this as an error.
            activity = nil
        }
    }

    /// Skip updates that would show the same thing. A seek within the same
    /// line still goes through because the elapsed time jumps.
    private func shouldSend(_ state: CodaLyricsActivityAttributes.ContentState) -> Bool {
        guard let last = lastSentState else { return true }
        if last.currentLine != state.currentLine
            || last.nextLine != state.nextLine
            || last.isPlaying != state.isPlaying
            || last.duration != state.duration {
            return true
        }
        let predicted = last.isPlaying
            ? last.elapsed + state.updatedAt.timeIntervalSince(last.updatedAt)
            : last.elapsed
        return abs(state.elapsed - predicted) > 2.5
    }

    private func staleDate(player: PlayerService, lines: [TimedLyricLine],
                           nextIndex: Int?, elapsed: TimeInterval,
                           duration: TimeInterval) -> Date? {
        guard player.isPlaying, !player.isBuffering, let nextIndex else { return nil }
        var seconds = lines[nextIndex].time - elapsed
        if duration > elapsed { seconds = min(seconds, duration - elapsed) }
        guard seconds > 0 else { return nil }
        return Date().addingTimeInterval(seconds)
    }

    private static func truncated(_ text: String) -> String {
        text.count <= 120 ? text : String(text.prefix(120)) + "…"
    }
}
#endif

// MARK: - ActivityKit API generations
//
// The app deploys to iOS 16.0 and Live Activities exist from 16.1, but the
// ActivityContent-based request/update/end replaced the contentState-based
// ones in 16.2. Both spellings are wrapped here so the manager above reads
// as one code path. staleDate/relevanceScore only exist on the 16.2 API;
// on 16.1 the line text still updates, it just cannot declare staleness.
@available(iOS 16.1, *)
private extension LyricsLiveActivityManager {
    static func request(attributes: CodaLyricsActivityAttributes,
                        state: CodaLyricsActivityAttributes.ContentState,
                        staleDate: Date?) throws -> Activity<CodaLyricsActivityAttributes> {
        if #available(iOS 16.2, *) {
            return try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: staleDate, relevanceScore: 50),
                pushType: nil
            )
        }
        return try Activity.request(attributes: attributes, contentState: state, pushType: nil)
    }

    static func update(_ activity: Activity<CodaLyricsActivityAttributes>,
                       state: CodaLyricsActivityAttributes.ContentState,
                       staleDate: Date?) async {
        if #available(iOS 16.2, *) {
            await activity.update(
                ActivityContent(state: state, staleDate: staleDate, relevanceScore: 50)
            )
        } else {
            await activity.update(using: state)
        }
    }

    static func end(_ activity: Activity<CodaLyricsActivityAttributes>) async {
        if #available(iOS 16.2, *) {
            await activity.end(nil, dismissalPolicy: .immediate)
        } else {
            await activity.end(using: nil, dismissalPolicy: .immediate)
        }
    }
}
