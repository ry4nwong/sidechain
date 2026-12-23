import SwiftUI
import RaysEngine
import RaysTempo

/// The track the lights follow: what rekordbox's master deck plays.
struct TrackPanel: View {
    @ObservedObject var listener: RekordboxListener

    var body: some View {
        Panel(padding: 12) {
            HStack {
                SectionLabel("Track")
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
