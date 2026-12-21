import SwiftUI
import WidgetKit

/// Widget extension entry point. Coda ships no home-screen widgets; this
/// extension exists solely to render the lyrics Live Activity in the
/// Dynamic Island and on the lock screen.
@main
struct CodaLyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        CodaLyricsLiveActivity()
    }
}
