import SwiftUI
import WidgetKit
import ActivityKit

@main
struct SessionWidgets: WidgetBundle {
    var body: some Widget { SessionWidget() }
}

private struct SessionWidget: Widget {
    private func view(_ context: ActivityViewContext<NotchSessionAttributes>, _ style: SessionStatusView.Style) -> some View {
        SessionStatusView(summary: context.state.summary, companion: context.attributes.companion, style: style,
                          navigationURL: LiveSessionsLink.url(token: context.attributes.navigationToken))
    }
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NotchSessionAttributes.self) { context in
            view(context, .expanded).widgetURL(LiveSessionsLink.url(token: context.attributes.navigationToken))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { view(context, .expanded) }
            } compactLeading: {
                view(context, .mark)
            } compactTrailing: {
                view(context, .count)
            } minimal: {
                view(context, .mark)
            }
        }
    }
}
