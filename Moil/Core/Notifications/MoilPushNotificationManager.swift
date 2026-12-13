import Combine
import FirebaseCore
import FirebaseMessaging
import UIKit
import UserNotifications

/// FCM(Firebase Cloud Messaging) 기반 푸시 알림을 담당합니다.
/// `GoogleService-Info.plist`가 프로젝트에 없으면 Firebase 초기화를 건너뛰고
/// 조용히 비활성 상태로 남습니다 — Firebase 콘솔 설정이 끝나기 전에도 앱이 크래시 없이 빌드/실행되도록 하기 위함입니다.
@MainActor
final class MoilPushNotificationManager: NSObject, ObservableObject {
    static let shared = MoilPushNotificationManager()

    @Published private(set) var fcmToken: String?
    /// 서버가 APNs로 직접 발송하므로 서버에는 이 hex 토큰을 등록합니다.
    @Published private(set) var apnsToken: String?
    /// 알림을 탭했을 때 payload의 groupId. 메인 화면에서 그 그룹으로 전환한 뒤 비웁니다.
    @Published var tappedGroupId: String?
    /// 일정 알림이면 함께 오는 eventId. 캘린더에서 일정 상세를 띄운 뒤 비웁니다.
    @Published var tappedEventId: String?

    private override init() {
        super.init()
    }

    func configureFirebase() {
        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
#if DEBUG
            print("[Push] GoogleService-Info.plist가 없어 Firebase 초기화를 건너뜁니다. Firebase 콘솔에서 iOS 앱을 등록하고 파일을 받아 프로젝트에 추가해주세요.")
#endif
            return
        }
        FirebaseApp.configure()
        Messaging.messaging().delegate = self
    }

    /// 로그인 이후 호출합니다. 이미 권한을 물어본 적이 있으면 시스템 다이얼로그 없이
    /// 현재 권한 상태만 반영하므로, 매 실행마다 불러도 안전합니다.
    func requestAuthorization() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            guard granted else { return }
            Task { @MainActor in
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    func didRegisterForRemoteNotifications(deviceToken: Data) {
        apnsToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        // Firebase가 초기화되지 않은 상태에서 Messaging에 접근하면 크래시하므로 설정된 경우에만 넘깁니다.
        if FirebaseApp.app() != nil {
            Messaging.messaging().apnsToken = deviceToken
        }
    }

    func didFailToRegisterForRemoteNotifications(error: Error) {
#if DEBUG
        print("[Push] APNs 등록 실패: \(error.localizedDescription)")
#endif
    }
}

extension MoilPushNotificationManager: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task { @MainActor in
            self.fcmToken = fcmToken
            guard let fcmToken else { return }
#if DEBUG
            print("[Push] FCM 토큰 발급됨: \(fcmToken)")
#endif
        }
    }
}

extension MoilPushNotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // 앱을 보고 있을 때 알림이 오면 화면의 일정을 바로 다시 불러오게 알립니다.
        await MainActor.run {
            NotificationCenter.default.post(name: .moilRemoteDataChanged, object: nil)
        }
        return [.banner, .badge, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // 서버 payload: { aps, type, groupId, eventId? }. groupId는 숫자로 올 수 있습니다.
        let userInfo = response.notification.request.content.userInfo
        func id(_ key: String) -> String? {
            let value = (userInfo[key] as? String) ?? (userInfo[key] as? NSNumber)?.stringValue
            return value?.isEmpty == false ? value : nil
        }
        guard let groupId = id("groupId") else { return }
        let eventId = id("eventId")
        await MainActor.run {
            // groupId 변화를 받아 함께 넘기므로 eventId를 먼저 채웁니다.
            self.tappedEventId = eventId
            self.tappedGroupId = groupId
        }
    }
}

extension Notification.Name {
    /// 서버 데이터가 바뀌었다는 알림(푸시 수신 등). 받는 화면은 보고 있는 데이터를 다시 불러옵니다.
    static let moilRemoteDataChanged = Notification.Name("moilRemoteDataChanged")
}
