import ActivityKit
import SwiftUI
import WidgetKit

@main
struct IslandWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandAttributes.self) { context in
            HStack(spacing: 14) {
                Hero(signal: context.state, stale: context.isStale)
                Detail(signal: context.state, stale: context.isStale)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Hero(signal: context.state, stale: context.isStale)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("Домовой").font(.caption.bold())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Detail(signal: context.state, stale: context.isStale).padding(.bottom, 6)
                }
            } compactLeading: {
                Hero(signal: context.state, stale: context.isStale)
            } compactTrailing: {
                Strips(signal: context.state, stale: context.isStale, compact: true).frame(width: 28)
            } minimal: {
                Hero(signal: context.state, stale: context.isStale)
            }
        }
    }
}
