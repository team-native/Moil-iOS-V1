import Foundation
import Security

/// 로그인 토큰처럼 민감한 문자열을 키체인에 보관합니다.
///
/// UserDefaults는 암호화되지 않은 plist로 저장돼 기기 백업이나 탈옥 기기에서 그대로 읽힙니다.
/// 토큰이 새어 나가면 비밀번호 없이도 계정에 접근할 수 있어 키체인을 씁니다.
///
/// 접근성은 `AfterFirstUnlockThisDeviceOnly`입니다.
/// - 재부팅 후 한 번만 잠금을 풀면 그 뒤로는 잠긴 상태에서도 읽히므로, 푸시로 깨어났을 때도 토큰을 재발급할 수 있습니다.
/// - `ThisDeviceOnly`라서 백업을 통해 다른 기기로 복원되지 않습니다.
enum MoilKeychain {
    private static let service = "kr.teamnative.moil.session"

    static func string(for key: String) -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    static func set(_ value: String?, for key: String) {
        guard let value, !value.isEmpty else {
            remove(key)
            return
        }

        let data = Data(value.utf8)
        let query = baseQuery(for: key)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return }

        var insertion = query
        insertion[kSecValueData as String] = data
        insertion[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(insertion as CFDictionary, nil)
    }

    static func remove(_ key: String) {
        SecItemDelete(baseQuery(for: key) as CFDictionary)
    }

    /// 예전 버전이 UserDefaults에 남긴 값을 키체인으로 옮기고 원본을 지웁니다.
    /// 이미 키체인에 값이 있으면 그쪽을 최신으로 보고 덮어쓰지 않습니다.
    static func migrateFromUserDefaults(_ key: String) {
        guard let legacy = UserDefaults.standard.string(forKey: key), !legacy.isEmpty else { return }
        if string(for: key) == nil {
            set(legacy, for: key)
        }
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
}
