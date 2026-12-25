import RocramCore
import SwiftUI

// MARK: - Card

struct RocramCard<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: RocramTheme.cornerRadius, style: .continuous)
                    .fill(RocramTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RocramTheme.cornerRadius, style: .continuous)
                    .stroke(RocramTheme.stroke, lineWidth: 1)
            )
    }
}

// MARK: - Status pill

struct StatusPill: View {
    enum Tone {
        case ok
        case warning
        case danger
        case info
        case neutral

        var color: Color {
            switch self {
            case .ok: return RocramTheme.ok
            case .warning: return RocramTheme.warning
            case .danger: return RocramTheme.danger
            case .info: return RocramTheme.info
            case .neutral: return RocramTheme.textSecondary
            }
        }
    }

    let text: String
    let tone: Tone

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tone.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule(style: .continuous).fill(tone.color.opacity(0.14)))
            .overlay(Capsule(style: .continuous).stroke(tone.color.opacity(0.32), lineWidth: 1))
    }
}

// MARK: - Section title

struct SectionTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .tracking(1.1)
            .foregroundStyle(RocramTheme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

// MARK: - Stat tile

struct StatTile: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    var icon: String? = nil
    var tint: Color = RocramTheme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(RocramTheme.textTertiary)
            }
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(RocramTheme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(RocramTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(RocramTheme.stroke, lineWidth: 1)
        )
    }
}

// MARK: - Rows

struct InfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = RocramTheme.textPrimary
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(RocramTheme.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(.footnote, design: .monospaced) : .subheadline)
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct ProgressBar: View {
    let value: Double
    var tint: Color = RocramTheme.accent

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, min(1, value)) * geometry.size.width)
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Buttons

struct RocramPrimaryButtonStyle: ButtonStyle {
    var tint: Color = RocramTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.black.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(configuration.isPressed ? 0.75 : 1.0))
            )
    }
}

struct RocramSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(RocramTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RocramTheme.surfaceElevated.opacity(configuration.isPressed ? 0.6 : 1.0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(RocramTheme.stroke, lineWidth: 1)
            )
    }
}

// MARK: - Screen scaffold

/// Standard layout for tab screens: NavigationStack, scrollable content, title.
struct ScreenScaffold<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                            .padding(.horizontal, 2)
                    }
                    content
                }
                .padding(.horizontal, RocramTheme.pagePadding)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .rocramBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(RocramTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}
