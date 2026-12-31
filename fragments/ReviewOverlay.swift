import SwiftUI

struct ReviewOverlay: ViewModifier {
    let desk: Desk
    let palette: Palette

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if let item = desk.review.hint {
                    popup(item)
                        .frame(width: item.frame.width, height: item.frame.height)
                        .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.faint))
                        .shadow(color: .black.opacity(palette.dark ? 0.28 : 0.12), radius: 14, y: 5)
                        .offset(x: item.frame.minX, y: item.frame.minY)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): desk.review.hover(location)
                case .ended: desk.review.hint = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification)) { _ in
                desk.review.hint = nil
            }
    }

    private func popup(_ item: ReviewHint) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(item.issue.explanation == nil ? "Spelling" : "Grammar")
                    .foregroundStyle(palette.muted)
                Text(item.original).lineLimit(1)
            }
            .font(.system(size: 12, weight: .medium))
            .frame(height: 25)
            .padding(.horizontal, 9)
            if let explanation = item.issue.explanation {
                Text(explanation)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .frame(height: 38)
                    .padding(.horizontal, 9)
                    .help(explanation)
            }
            ForEach(item.suggestions, id: \.self) { word in
                Button {
                    desk.review.replace(item, with: word)
                    desk.focus()
                } label: {
                    Text(word.isEmpty ? "Remove" : word)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(QuietButton(palette: palette, highlighted: true))
                .frame(height: 30)
                .help(word.isEmpty ? "Remove this text" : "Replace with “\(word)”")
            }
            Divider().padding(.vertical, 2)
            Button {
                desk.review.resolve(item)
                desk.focus()
            } label: {
                Label("Resolve", systemImage: "checkmark")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(QuietButton(palette: palette))
            .help("Keep the text and hide this issue in future checks of this entry")
        }
        .padding(.horizontal, 6)
    }
}
