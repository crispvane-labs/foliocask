import SwiftUI
import FoliocaskCore

public struct HelpView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var searchQuery: String = ""
    @Binding public var selectedTopicID: String

    public init(selectedTopicID: Binding<String>) {
        self._selectedTopicID = selectedTopicID
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let topics = HelpTopic.filter(searchQuery)
        let current = topics.first(where: { $0.id == selectedTopicID }) ?? topics.first

        VStack(alignment: .leading, spacing: 14) {
            Text("Help")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(palette.foreground)

            // Search Help fixed at top
            TextField("Search Help...", text: $searchQuery)
                .textFieldStyle(.plain)
                .padding(8)
                .foregroundStyle(palette.foreground)
                .background(palette.background)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.foreground, lineWidth: 2))

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(topics) { topic in
                        Button(topic.title) {
                            selectedTopicID = topic.id
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: current?.id == topic.id))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer()
                }
                .frame(width: 240)

                ScrollView {
                    if let current {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(current.title)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(palette.foreground)
                            Text(current.body)
                                .font(.system(size: 14))
                                .foregroundStyle(palette.foreground)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    } else {
                        Text("No Help topics match your search.")
                            .foregroundStyle(palette.foreground)
                            .padding(14)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
            }
        }
        .padding(20)
        .background(palette.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
