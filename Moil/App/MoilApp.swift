//
//  MoilApp.swift
//  Moil
//
//  Created by 김준표 on 7/26/26.
//

import SwiftUI
import UIKit

@main
struct MoilApp: App {
    init() {
        // @AppStorage 기본값은 UserDefaults에 키가 아예 없을 때만 적용되므로,
        // 예전 빌드에서 라이트모드로 저장된 기기는 기본값을 true로 바꿔도 반영되지 않습니다.
        // 최초 1회에 한해 강제로 다크모드로 마이그레이션합니다.
        let darkModeMigrationKey = "moilDarkModeDefaultMigrationDone"
        if !UserDefaults.standard.bool(forKey: darkModeMigrationKey) {
            UserDefaults.standard.set(true, forKey: "moilDarkMode")
            UserDefaults.standard.set(true, forKey: darkModeMigrationKey)
        }

        // 툴바 항목으로 제목을 그리면 화면 전환이 끝난 뒤에야 나타나므로
        // 기본 제목을 쓰되 글꼴만 앱 전역에서 Pretendard로 지정합니다.
        guard let titleFont = UIFont(name: "Pretendard-Bold", size: 17) else { return }
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.font: titleFont]
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    @UIApplicationDelegateAdaptor(MoilAppDelegate.self) private var appDelegate
    @AppStorage("moilDarkMode") private var isDarkMode = true
    @StateObject private var groupStore = MoilGroupStore()
    @StateObject private var sessionStore = MoilSessionStore()
    @StateObject private var eventStore = MoilEventStore()
    @ObservedObject private var pushManager = MoilPushNotificationManager.shared

    var body: some Scene {
        WindowGroup {
            AuthFlowView()
                .preferredColorScheme(isDarkMode ? .dark : .light)
                .environmentObject(groupStore)
                .environmentObject(sessionStore)
                .environmentObject(eventStore)
                // 이미 로그인된 상태로 앱을 켜면 값이 바뀌지 않아 알림 등록을 건너뛰었습니다.
                // 처음 그릴 때도 한 번 실행해 매번 APNs 토큰을 받아 서버에 등록합니다.
                .onChange(of: sessionStore.isAuthenticated, initial: true) { _, isAuthenticated in
                    guard isAuthenticated else { return }
                    MoilPushNotificationManager.shared.requestAuthorization()
                }
                .onOpenURL { url in
                    if let link = MoilJoinLink(url: url) { groupStore.pendingJoinLink = link }
                }
                .task(id: DeviceTokenKey(isAuthenticated: sessionStore.isAuthenticated, token: pushManager.apnsToken)) {
                    guard sessionStore.isAuthenticated, let token = pushManager.apnsToken else { return }
                    try? await sessionStore.service().saveDeviceToken(token)
                }
                .onChange(of: pushManager.tappedGroupId) { _, groupId in
                    guard let groupId else { return }
                    groupStore.pendingNotificationEventId = pushManager.tappedEventId
                    groupStore.pendingNotificationGroupId = groupId
                    pushManager.tappedEventId = nil
                    pushManager.tappedGroupId = nil
                }
                .onChange(of: sessionStore.accessToken) { _, _ in syncWatch() }
                .onChange(of: groupStore.selectedGroupId) { _, _ in syncWatch() }
                .onChange(of: isDarkMode) { _, _ in syncWatch() }
                .onAppear {
                    let watch = MoilWatchConnectivityManager.shared
                    watch.onActivated = { syncWatch() }
                    watch.onTokensFromWatch = { tokens in sessionStore.adopt(tokens) }
                    watch.sessionProvider = {
                        // 서버는 아직 유효한 세션이면 같은 토큰을, 만료됐으면 새 토큰을 돌려줍니다.
                        if sessionStore.hasStoredSession { _ = await sessionStore.refreshSession() }
                        return (sessionStore.accessToken, sessionStore.refreshToken)
                    }
                    watch.activate()
                }
        }
    }

    private struct DeviceTokenKey: Equatable {
        let isAuthenticated: Bool
        let token: String?
    }

    /// 워치는 자체 로그인 화면이 없으므로, 아이폰의 로그인 세션과 선택된 그룹을
    /// 바뀔 때마다 워치로 넘겨 그대로 이어서 서버에 접속할 수 있게 합니다.
    private func syncWatch() {
        MoilWatchConnectivityManager.shared.sync(
            accessToken: sessionStore.accessToken,
            refreshToken: sessionStore.refreshToken,
            groupId: groupStore.selectedGroupId,
            isDarkMode: isDarkMode
        )
    }
}
