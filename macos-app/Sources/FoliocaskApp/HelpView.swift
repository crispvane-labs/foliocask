import SwiftUI
import FoliocaskCore

/// Dedicated single-topic Help window (no sidebar; full-width vertically scrollable content).
public struct HelpTopicWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let topic: HelpTopic

    public init(topic: HelpTopic) {
        self.topic = topic
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(topic.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(palette.foreground)

                VStack(alignment: .leading, spacing: 10) {
                    Text(topic.body)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.foreground)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
            }
            .padding(20)
        }
        .background(palette.background)
        .frame(minWidth: 660, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
    }
}

/// Dedicated Search Help window (no sidebar; search box at top + scrollable matching results).
public struct SearchHelpWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var searchQuery: String = ""

    public init() {}

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let topics = HelpTopic.filter(searchQuery)

        VStack(alignment: .leading, spacing: 14) {
            Text("Search Help")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(palette.foreground)

            MonochromeTextField("Search Help...", text: $searchQuery, padding: 9)

            ScrollView {
                if topics.isEmpty {
                    Text("No Help topics match your search.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(topics) { topic in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(topic.title)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(palette.foreground)
                                Text(topic.body)
                                    .font(.system(size: 13))
                                    .foregroundStyle(palette.foreground)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(palette.background)
        .frame(minWidth: 660, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
    }
}
