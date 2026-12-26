import SwiftUI

/// Accessible Pure Monochrome Black/White Design System
/// - Light Mode: #FFFFFF bg, #000000 all text; Default button #000 bg / #FFF text;
///   Selected button #FFF bg / #000 text / "✓ " prefix / #000 outline.
/// - Dark Mode: #000000 bg, #FFFFFF all text; Default button #FFF bg / #000 text;
///   Selected button #000 bg / #FFF text / "✓ " prefix / #FFF outline.
public struct MonochromePalette {
    public let colorScheme: ColorScheme

    public var background: Color {
        colorScheme == .dark ? .black : .white
    }

    public var foreground: Color {
        colorScheme == .dark ? .white : .black
    }

    public var defaultButtonBackground: Color {
        colorScheme == .dark ? .white : .black
    }

    public var defaultButtonForeground: Color {
        colorScheme == .dark ? .black : .white
    }

    public var selectedButtonBackground: Color {
        colorScheme == .dark ? .black : .white
    }

    public var selectedButtonForeground: Color {
        colorScheme == .dark ? .white : .black
    }
}

public struct MonochromeButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    public let isSelected: Bool

    public init(isSelected: Bool = false) {
        self.isSelected = isSelected
    }

    public func makeBody(configuration: Configuration) -> some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let active = isSelected || configuration.isPressed
        let bg = active ? palette.selectedButtonBackground : palette.defaultButtonBackground
        let fg = active ? palette.selectedButtonForeground : palette.defaultButtonForeground

        HStack(spacing: 4) {
            if active {
                Text("✓")
                    .fontWeight(.bold)
            }
            configuration.label
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(fg)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(bg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(palette.foreground, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
