import RocramCore
import SwiftUI

/// Dark-first palette. One place for colors, spacing, and typography.
enum RocramTheme {
    static let background = Color(red: 0.043, green: 0.048, blue: 0.063)
    static let surface = Color(red: 0.082, green: 0.092, blue: 0.118)
    static let surfaceElevated = Color(red: 0.118, green: 0.129, blue: 0.165)
    static let stroke = Color.white.opacity(0.08)
    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.58)
    static let textTertiary = Color.white.opacity(0.38)

    static let accent = Color(red: 0.35, green: 0.55, blue: 1.0)
    static let ok = Color(red: 0.29, green: 0.85, blue: 0.56)
    static let warning = Color(red: 1.0, green: 0.74, blue: 0.25)
    static let danger = Color(red: 1.0, green: 0.39, blue: 0.41)
    static let info = Color(red: 0.45, green: 0.72, blue: 1.0)
    static let violet = Color(red: 0.64, green: 0.52, blue: 1.0)

    static let cornerRadius: CGFloat = 18
    static let pagePadding: CGFloat = 16

    static let backgroundGradient = LinearGradient(
        colors: [
            Color(red: 0.055, green: 0.062, blue: 0.09),
            Color(red: 0.03, green: 0.034, blue: 0.045)
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

extension View {
    /// Standard page background for scroll content.
    func rocramBackground() -> some View {
        self
            .background(RocramTheme.backgroundGradient.ignoresSafeArea())
            .foregroundStyle(RocramTheme.textPrimary)
    }
}
