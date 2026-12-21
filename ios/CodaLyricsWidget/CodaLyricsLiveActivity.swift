import ActivityKit
import SwiftUI
import WidgetKit

// CodaLyricsActivityAttributes is compiled into this extension from
// Sources/Coda/Core/Player/LiveActivity/ (see ios/project.yml) so the type
// matches the one the app requests activities with. This target deploys to
// iOS 16.1, the first version with Live Activities; the app itself stays on
// iOS 16.0 and guards every ActivityKit call.

struct CodaLyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CodaLyricsActivityAttributes.self) { context in
            // Lock screen / banner presentation.
            LockScreenLyricsView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ArtworkPlaceholder(size: 36)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WaveformIcon(isPlaying: context.state.isPlaying)
                        .font(.title3)
                }
                // The lyric sits in the row under the island, centered,
                // one line at a time — the layout the user asked for.
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.currentLine)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            } compactLeading: {
                ArtworkPlaceholder(size: 22)
            } compactTrailing: {
                // Lyric in the small island itself, so no expanded
                // black box is needed to read it.
                Text(context.state.currentLine)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .frame(maxWidth: 120, alignment: .leading)
            } minimal: {
                WaveformIcon(isPlaying: context.state.isPlaying)
            }
        }
    }
}

private struct LockScreenLyricsView: View {
    let context: ActivityViewContext<CodaLyricsActivityAttributes>

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ArtworkPlaceholder(size: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(context.attributes.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption)
                }
                Text(context.attributes.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(context.state.currentLine)
                    .font(.headline)
                    .lineLimit(2)
                    .padding(.top, 2)
                if let nextLine = context.state.nextLine {
                    Text(nextLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                LyricsProgressBar(fraction: context.state.progressFraction)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .foregroundStyle(.white)
    }
}

/// Cover art cannot be shown yet: Live Activity views cannot load remote
/// images, and the bitmap would have to travel through an App Group shared
/// container (extra entitlement/provisioning). The attributes already carry
/// `artworkURLString`, so swapping this placeholder for the real cover later
/// needs no activity-format change. See README-灵动岛歌词.md.
private struct ArtworkPlaceholder: View {
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(Color.white.opacity(0.16))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.45))
                    .foregroundStyle(.white)
            }
    }
}

private struct LyricsProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(Color.white)
                    .frame(width: geometry.size.width * fraction)
            }
        }
        .frame(height: 4)
    }
}

/// Animated waveform while playing, pause glyph otherwise. The variable
/// color symbol effect (iOS 17+) cycles the bars like the system Now
/// Playing island; on iOS 16.1 it falls back to a static waveform.
private struct WaveformIcon: View {
    let isPlaying: Bool

    var body: some View {
        if isPlaying {
            if #available(iOS 17.0, *) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "waveform")
                    .foregroundStyle(.white)
            }
        } else {
            Image(systemName: "pause.fill")
                .foregroundStyle(.white)
        }
    }
}
