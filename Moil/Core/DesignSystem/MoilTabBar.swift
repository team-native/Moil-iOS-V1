import SwiftUI

enum MoilTab: Hashable {
    case calendar
    case members
    case create
    case profile
}

enum MoilTabBarStyle {
    case standard
    case dark

    var background: Color {
        switch self {
        case .standard: MoilColor.background
        case .dark: MoilColor.groupDetailBackground
        }
    }

    var unselectedColor: Color {
        switch self {
        case .standard: MoilColor.textSecondary
        case .dark: MoilColor.groupDetailTextSecondary
        }
    }

    var dividerColor: Color {
        switch self {
        case .standard: MoilColor.textTertiary.opacity(0.35)
        case .dark: MoilColor.groupDetailSeparator
        }
    }
}

struct MoilTabBar: View {
    let selected: MoilTab?
    var style: MoilTabBarStyle = .standard
    var onSelect: (MoilTab) -> Void

    var body: some View {
        HStack {
            item(.calendar, icon: "calendar")
            item(.members, icon: "person.2")
            item(.create, icon: "plus.circle")
            item(.profile, icon: "person")
        }
        .padding(.top, 14)
        .padding(.bottom, 22)
        .background(style.background)
        .overlay(alignment: .top) { Rectangle().fill(style.dividerColor).frame(height: 1).padding(.horizontal, 18) }
    }

    private func item(_ tab: MoilTab, icon: String) -> some View {
        Button { onSelect(tab) } label: {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .regular))
                .frame(maxWidth: .infinity)
                .foregroundStyle(selected == tab ? MoilColor.primary : style.unselectedColor)
                .contentShape(Rectangle())
        }
        // 탭 전환은 화면 전체가 바뀌므로 아이콘은 색만 바로 바꿉니다.
        // 눌림·바운스 효과를 겹치면 누를 때마다 탭바가 반짝이는 것처럼 보입니다.
        .buttonStyle(MoilPressableStyle(scale: 1))
        .transaction { $0.animation = nil }
        .accessibilityLabel(accessibilityLabel(for: tab))
    }

    private func accessibilityLabel(for tab: MoilTab) -> String {
        switch tab {
        case .calendar: "캘린더"
        case .members: "멤버"
        case .create: "그룹 참여"
        case .profile: "마이페이지"
        }
    }
}

#Preview("하단 탭 바") {
    VStack { Spacer(); MoilTabBar(selected: .profile, onSelect: { _ in }) }
        .background(MoilColor.background)
}
