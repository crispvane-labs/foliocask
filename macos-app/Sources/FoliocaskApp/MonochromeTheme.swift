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
    @Environment(\.isEnabled) private var isEnabled
    public let isSelected: Bool

    public init(isSelected: Bool = false) {
        self.isSelected = isSelected
    }

    public func makeBody(configuration: Configuration) -> some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        let active = isSelected || configuration.isPressed
        // Disabled buttons use a dashed outline, because fading them would produce grey text.
        let outlined = active || !isEnabled
        let bg = outlined ? palette.selectedButtonBackground : palette.defaultButtonBackground
        let fg = outlined ? palette.selectedButtonForeground : palette.defaultButtonForeground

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
                .stroke(palette.foreground, style: StrokeStyle(lineWidth: 2, dash: isEnabled ? [] : [4, 4]))
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// High-contrast monochrome text field whose placeholder/helper text renders in
/// 100% pure white (#FFFFFF) in Dark Mode and 100% pure black (#000000) in Light Mode.
public struct MonochromeTextField: View {
    @Environment(\.colorScheme) private var colorScheme
    private let placeholder: String
    @Binding private var text: String
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let borderWidth: CGFloat

    public init(
        _ placeholder: String,
        text: Binding<String>,
        padding: CGFloat = 9,
        cornerRadius: CGFloat = 8,
        borderWidth: CGFloat = 2
    ) {
        self.placeholder = placeholder
        self._text = text
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.borderWidth = borderWidth
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        ZStack(alignment: .leading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(palette.foreground)
        }
        .padding(padding)
        .background(palette.background)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(palette.foreground, lineWidth: borderWidth)
        )
    }
}

/// High-contrast monochrome secure field with pure white/black helper text.
public struct MonochromeSecureField: View {
    @Environment(\.colorScheme) private var colorScheme
    private let placeholder: String
    @Binding private var text: String

    public init(_ placeholder: String, text: Binding<String>) {
        self.placeholder = placeholder
        self._text = text
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        ZStack(alignment: .leading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
            SecureField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(palette.foreground)
        }
        .padding(9)
        .background(palette.background)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(palette.foreground, lineWidth: 2)
        )
    }
}
