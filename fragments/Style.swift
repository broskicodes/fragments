import SwiftUI

struct Palette {
    let dark: Bool
    @MainActor static let font = NSFont.systemFont(ofSize: 18, weight: .regular)

    var paper: Color { Color(dark ? 0x1D1E1E : 0xFBFAF7) }
    var panel: Color { Color(dark ? 0x242525 : 0xF4F2EC) }
    var ink: NSColor { NSColor(rgb: dark ? 0xE9E6DE : 0x302F2D) }
    var muted: Color { Color(dark ? 0xACA9A2 : 0x77736B) }
    var hint: Color { Color(dark ? 0x777873 : 0xACA89F) }
    var rust: NSColor { NSColor(rgb: dark ? 0xE49B78 : 0xB45331) }
    var accent: Color { Color(nsColor: rust) }
    var faint: Color { Color(nsColor: ink).opacity(0.10) }
}

private extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                  green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

private extension Color {
    init(_ rgb: Int) { self.init(nsColor: NSColor(rgb: rgb)) }
}

struct QuietButton: ButtonStyle {
    let palette: Palette
    var highlighted = false
    func makeBody(configuration: Configuration) -> some View {
        LabelView(configuration: configuration, palette: palette, highlighted: highlighted)
    }

    private struct LabelView: View {
        let configuration: ButtonStyle.Configuration
        let palette: Palette
        let highlighted: Bool
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .foregroundStyle(highlighted ? palette.accent :
                    (hover ? Color(nsColor: palette.ink) : palette.muted))
                .padding(.horizontal, 9)
                .frame(minWidth: 32, minHeight: 31)
                .background(palette.faint.opacity(configuration.isPressed ? 1 : hover ? 0.6 : 0),
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}
