import RocramCore
import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            RocramTheme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                Group {
                    switch model.selectedTab {
                    case .home:
                        HomeView()
                    case .library:
                        LibraryView()
                    case .performance:
                        PerformanceView()
                    case .memory:
                        MemoryPlusView()
                    case .developer:
                        DeveloperConsoleView()
                    case .settings:
                        SettingsView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                RocramTabBar(selection: $model.selectedTab)
            }
        }
        .task {
            await model.start()
        }
    }
}

/// Six-section bottom bar. A custom bar keeps all six sections visible on an
/// iPhone; the system tab bar would move sections 5 and 6 into a "More" tab.
struct RocramTabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    if selection != tab {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.easeOut(duration: 0.18)) {
                            selection = tab
                        }
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 17, weight: .semibold))
                            .frame(height: 20)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(selection == tab ? RocramTheme.accent : RocramTheme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 4)
        .background(
            RocramTheme.surface
                .overlay(alignment: .top) {
                    Rectangle().fill(RocramTheme.stroke).frame(height: 1)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }
}
