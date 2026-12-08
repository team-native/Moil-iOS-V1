import PhotosUI
import SwiftUI

/// 그룹 안의 참여 프로필, 또는 계정 기본 프로필의 이름/사진/기본 프로필을 수정하는 화면입니다.
/// 사진·기본 프로필 선택은 그룹 만들기/참여 화면과 같은 `ProfilePickerSection`을 씁니다.
struct EditMemberProfileView: View {
    enum Target {
        /// 특정 그룹에서만 쓰는 참여 프로필
        case group(String)
        /// 새 그룹에 들어갈 때 초기값이 되는 계정 기본 프로필
        case account
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var groupStore: MoilGroupStore
    @EnvironmentObject private var sessionStore: MoilSessionStore
    let target: Target
    @State private var nickname: String
    @StateObject private var draft: MoilProfileDraft
    @State private var errorMessage: String?
    @State private var isSaving = false
    /// 화면을 열 때의 값입니다. 바뀐 게 없으면 저장해도 서버에 보내지 않습니다.
    private let initialNickname: String
    private let initialColorId: String?
    private let initialImagePath: String?

    init(target: Target, currentNickname: String, currentColorId: String?, currentImagePath: String? = nil) {
        self.target = target
        _nickname = State(initialValue: currentNickname)
        initialNickname = currentNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        // 그룹 안 프로필은 색만 쓰므로 그룹 프로필을 고칠 때는 사진을 불러오지 않습니다.
        let isGroup: Bool
        if case .group = target { isGroup = true } else { isGroup = false }
        _draft = StateObject(wrappedValue: MoilProfileDraft(colorId: currentColorId, imagePath: isGroup ? nil : currentImagePath))
        initialImagePath = isGroup ? nil : currentImagePath?.nilIfEmptyProfileValue
        initialColorId = currentColorId?.uppercased().nilIfEmptyProfileValue
    }

    private var trimmedNickname: String {
        nickname.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAccount: Bool {
        if case .account = target { return true }
        return false
    }

    /// 서버 제한: 그룹 닉네임 10자, 계정 이름 100자
    private var maxLength: Int { isAccount ? 100 : 10 }

    private var isValidNickname: Bool {
        (1...maxLength).contains(trimmedNickname.count)
    }

    /// 이름·색·사진 중 하나라도 바뀌었는지 봅니다.
    private var hasChanges: Bool {
        if trimmedNickname != initialNickname { return true }
        if draft.requestImagePath != initialImagePath { return true }
        // 사진 프로필은 색을 서버가 사진에서 정하므로 사진이 같으면 색은 비교하지 않습니다.
        guard draft.requestImagePath == nil else { return false }
        return draft.requestColorId?.uppercased() != initialColorId
    }

    private var canSave: Bool { isValidNickname && !isSaving && !draft.isUploading }

    var body: some View {
        VStack(spacing: 0) {
            MoilSheetHeader(
                title: "프로필 수정",
                leading: .cancel(action: dismiss.callAsFunction)
            )

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ProfilePickerSection(draft: draft, allowsPhoto: isAccount, nameField: AnyView(nameField))
                }
                .padding(.horizontal, MoilSheetHeader.horizontalPadding)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)

            MoilPrimaryButton(title: "저장하기", isEnabled: canSave, isLoading: isSaving, action: save)
                .padding(.horizontal, MoilSheetHeader.horizontalPadding)
                .padding(.bottom, 12)
        }
        .moilSheetBackground()
        .task {
            // 그룹 프로필은 기본 프로필과 같은 색이므로, "현재" 칸에는 기본 프로필 모습(사진이면 사진)을 보여줍니다.
            guard !isAccount, let profile = sessionStore.accountProfile,
                  profile.defaultColorId?.uppercased() == draft.currentColorId else { return }
            draft.setCurrent(colorId: profile.defaultColorId, imagePath: profile.defaultImagePath)
        }
        .onChange(of: draft.pickerItem) { _, item in
            guard let item else { return }
            Task {
                do { try await draft.upload(item, using: sessionStore.service()) }
                catch { errorMessage = error.userFacingMessage }
            }
        }
        .alert("프로필 수정 실패", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("확인", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isAccount ? "이름" : "닉네임")
                .font(MoilTypography.semibold(12))
                .foregroundStyle(MoilColor.textTertiary)
                .padding(.bottom, 10)
            MoilValidatedField(state: nicknameState) {
                TextField(isAccount ? "이름 입력" : "닉네임 입력", text: $nickname)
                    .moilField()
            }
            .onChange(of: nickname) { _, value in
                if value.count > maxLength { nickname = String(value.prefix(maxLength)) }
            }
        }
    }

    private var nicknameState: MoilFieldState {
        guard !nickname.isEmpty, !isValidNickname else { return .neutral }
        return .failure(isAccount ? "이름을 입력해주세요." : "닉네임은 1자 이상 10자 이하로 입력해주세요.")
    }

    private func save() {
        // 아무것도 안 바꾸고 저장하면 서버에 같은 값을 다시 보내지 않고 닫습니다.
        // 같은 값을 다시 보낼 때 서버가 오류를 돌려주는 계정이 있었습니다.
        guard hasChanges else {
            dismiss()
            return
        }
        Task {
            isSaving = true
            defer { isSaving = false }
            do {
                switch target {
                case .group(let groupId):
                    try await groupStore.updateMyProfile(
                        groupId: groupId,
                        nickname: trimmedNickname,
                        colorId: draft.requestColorId,
                        imagePath: nil,
                        using: sessionStore.service()
                    )
                    // 그룹 프로필과 기본 프로필, 다른 그룹 프로필을 모두 같은 색으로 맞춥니다.
                    await sessionStore.syncDefaultProfileColor(draft.requestColorId)
                    await groupStore.syncMyProfileColor(draft.requestColorId, except: groupId, using: sessionStore.service())
                case .account:
                    try await sessionStore.updateDefaultProfile(
                        name: trimmedNickname,
                        colorId: draft.requestColorId,
                        imagePath: draft.requestImagePath
                    )
                    // 모든 그룹 프로필을 같은 이름·색으로 맞춥니다. 사진이면 서버가 정한 대표색을 씁니다.
                    await groupStore.syncMyProfileColor(sessionStore.accountProfile?.defaultColorId, nickname: trimmedNickname, using: sessionStore.service())
                }
                dismiss()
            } catch {
                errorMessage = error.userFacingMessage
            }
        }
    }
}

#Preview("프로필 수정") {
    EditMemberProfileView(target: .group("1"), currentNickname: "나", currentColorId: "GREEN")
        .environmentObject(MoilGroupStore())
        .environmentObject(MoilSessionStore())
}

private extension String {
    var nilIfEmptyProfileValue: String? { isEmpty ? nil : self }
}
