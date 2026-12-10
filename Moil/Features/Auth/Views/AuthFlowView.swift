import SwiftUI

struct AuthFlowView: View { 
    @EnvironmentObject private var sessionStore: MoilSessionStore
    @EnvironmentObject private var groupStore: MoilGroupStore
    @EnvironmentObject private var eventStore: MoilEventStore
    @State private var route: AuthRoute = .restoring
    @State private var signUpName = ""
    @State private var signUpEmail = ""
    @State private var verifyId = ""
    @State private var signUpSessionId = ""
    @State private var resetEmail = ""
    @State private var resetSessionId = ""
    @State private var hasRestoredSession = false
    @State private var socialLogin = MoilSocialLoginCoordinator()

    var body: some View {
        Group {
        switch route {
        case .restoring:
            MoilLaunchView()
        case .login:
            LoginView(showingSignUp: Binding(
                get: { route == .signUpInfo },
                set: { route = $0 ? .signUpInfo : .login }
            ), onLogin: login, onSocialLogin: startSocialLogin, onPasswordHelp: { route = .passwordResetEmail })
        case .signUpInfo:
            SignUpInfoView(
                onBack: { route = .login },
                onNext: { name, email in
                    signUpName = name
                    signUpEmail = email
                    return await requestSignUpCode(name: name, email: email)
                }
            )
        case .emailVerification:
            EmailVerificationView(
                email: signUpEmail,
                onBack: { route = .signUpInfo },
                onNext: verifySignUpCode
            )
        case .passwordSetup:
            PasswordSetupView(onBack: { route = .emailVerification }, onComplete: confirmSignUp)
        case .passwordResetEmail:
            PasswordResetEmailView(onBack: { route = .login }, onNext: requestResetCode)
        case .passwordResetVerification:
            EmailVerificationView(email: resetEmail, onBack: { route = .passwordResetEmail }, onNext: verifyResetCode)
        case .passwordResetSetup:
            PasswordSetupView(onBack: { route = .passwordResetVerification }, actionTitle: "비밀번호 변경", onComplete: resetPassword)
        case .main:
            MoilTabNavigationView(onLogout: logout)
                .modifier(MoilJoinLinkPresenter())
        }
        }
        // 화면이 툭 바뀌지 않도록 인증 단계 사이를 짧게 겹쳐 전환합니다.
        .transition(.opacity)
        .animation(MoilMotion.page, value: route)
        .task { await restoreSession() }
    }

    private func login(email: String, password: String) async -> String? {
        do {
            let tokens = try await sessionStore.service().login(email: email, password: password)
            sessionStore.save(tokens)
            try await groupStore.load(using: sessionStore.service())
            route = .main
            return nil
        } catch {
            return error.userFacingMessage
        }
    }

    private func startSocialLogin(provider: String) async -> String? {
        guard let provider = MoilSocialLoginProvider(buttonName: provider) else {
            return "지원하지 않는 로그인 방식이에요."
        }
        do {
            let tokens = try await socialLogin.login(provider: provider)
            sessionStore.save(tokens)
            try await groupStore.load(using: sessionStore.service())
            route = .main
            return nil
        } catch {
            // 콜백 URL 설정 또는 서버 토큰 교환이 실패해도 AuthenticationServices가
            // cancellation(코드 1)로 전달하는 경우가 있습니다. 이를 숨기면 사용자는
            // 로그인 화면으로 되돌아오는 현상만 보게 되므로 오류를 표시합니다.
#if DEBUG
            print("[MoilAuth] \(provider.rawValue) login failed: \(error)")
#endif
            return error.userFacingMessage
        }
    }

    private func restoreSession() async {
        guard !hasRestoredSession else { return }
        hasRestoredSession = true
        guard sessionStore.hasStoredSession else {
            route = .login
            return
        }

        do {
            // 저장된 access token을 먼저 사용합니다. 요청이 401/403이면 공통 API 계층이
            // refresh token으로 한 번 재발급한 뒤 같은 요청을 재시도합니다.
            try await groupStore.load(using: sessionStore.service())
            route = .main
        } catch {
            if let apiError = error as? MoilAPIError, apiError.isAuthenticationFailure {
                sessionStore.clear()
                groupStore.reset()
                eventStore.reset()
                route = .login
            } else {
                // 자동 로그인 직후 일시적인 통신 실패는 로그인 해제로 취급하지 않습니다.
                route = .main
            }
        }
    }

    private func requestSignUpCode(name: String, email: String) async -> String? {
        do {
            let response = try await sessionStore.service().sendVerificationCode(name: name, email: email, step: .signUp)
            verifyId = response.verifyId
            route = .emailVerification
            return nil
        } catch {
            return error.userFacingMessage
        }
    }

    private func verifySignUpCode(_ code: String) async -> String? {
        do {
            let response = try await sessionStore.service().verifyCode(verifyId: verifyId, code: code)
            signUpSessionId = response.sessionId
            route = .passwordSetup
            return nil
        } catch {
            return error.userFacingMessage
        }
    }

    private func confirmSignUp(password: String, confirmation: String) async -> String? {
        do {
            let tokens = try await sessionStore.service().confirmSignUp(sessionId: signUpSessionId, password: password, confirmation: confirmation)
            sessionStore.save(tokens)
            try await groupStore.load(using: sessionStore.service())
            route = .main
            return nil
        } catch {
            return error.userFacingMessage
        }
    }

    private func requestResetCode(email: String) async -> String? {
        do {
            let response = try await sessionStore.service().sendVerificationCode(name: nil, email: email, step: .reset)
            resetEmail = email
            verifyId = response.verifyId
            route = .passwordResetVerification
            return nil
        } catch { return error.userFacingMessage }
    }

    private func verifyResetCode(_ code: String) async -> String? {
        do {
            let response = try await sessionStore.service().verifyCode(verifyId: verifyId, code: code)
            resetSessionId = response.sessionId
            route = .passwordResetSetup
            return nil
        } catch { return error.userFacingMessage }
    }

    private func resetPassword(password: String, confirmation: String) async -> String? {
        do {
            _ = try await sessionStore.service().resetPassword(sessionId: resetSessionId, password: password, confirmation: confirmation)
            route = .login
            return nil
        } catch { return error.userFacingMessage }
    }

    private func logout() {
        Task {
            // 로그아웃한 기기로 다른 계정 알림이 가지 않도록 토큰을 먼저 지웁니다(인증이 필요해 logout 전에 호출).
            if let token = MoilPushNotificationManager.shared.apnsToken {
                try? await sessionStore.service().deleteDeviceToken(token)
            }
            try? await sessionStore.service().logout()
            sessionStore.clear()
            groupStore.reset()
            eventStore.reset()
            // 로그아웃은 전환 애니메이션 없이 바로 로그인 화면으로 바꿉니다.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { route = .login }
        }
    }
}

private enum AuthRoute {
    case restoring
    case login
    case signUpInfo
    case emailVerification
    case passwordSetup
    case passwordResetEmail
    case passwordResetVerification
    case passwordResetSetup
    case main
}

private struct LoginView: View {
    @Binding var showingSignUp: Bool
    let onLogin: (String, String) async -> String?
    let onSocialLogin: (String) async -> String?
    let onPasswordHelp: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var isSocialLoginSubmitting = false
    /// 이메일·비밀번호 로그인 실패는 두 입력 칸에 각각 표시합니다.
    @State private var credentialError: String?
    @State private var socialLoginError: String?

    private var canSubmit: Bool {
        email.contains("@") && password.count >= 8
    }

    /// 같은 오류를 두 칸에 두 번 쓰지 않도록, 이메일 칸은 테두리만 표시하고 문구는 비밀번호 칸 아래 한 번만 보여줍니다.
    private var emailState: MoilFieldState {
        credentialError == nil ? .neutral : .highlighted
    }

    private var passwordState: MoilFieldState {
        credentialError.map(MoilFieldState.failure) ?? .neutral
    }

    @State private var shakeCount: CGFloat = 0
    /// 키보드가 떠 있는 동안에는 회원가입 문구를 숨겨 로그인 버튼만 키보드 위에 남깁니다.
    @State private var isKeyboardVisible = false

    private func clearErrors() {
        guard credentialError != nil || socialLoginError != nil else { return }
        credentialError = nil
        socialLoginError = nil
    }

    private func submit() {
        guard canSubmit, !isSubmitting else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            isSubmitting = true
            socialLoginError = nil
            let error = await onLogin(email, password)
            isSubmitting = false
            guard let error else { return }
            credentialError = error
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            withAnimation(.linear(duration: 0.4)) { shakeCount += 1 }
        }
    }

    var body: some View {
        ZStack {
            MoilColor.background
                .ignoresSafeArea()
                .moilDismissKeyboardOnTap()

            VStack(spacing: 0) {
                // 키보드가 올라오면 남는 높이보다 위쪽 내용이 길어져, 넘친 만큼 로그인 버튼이
                // 키보드에 붙고 회원가입 문구가 키보드에 가려졌습니다. 위쪽 내용만 스크롤되게 해
                // 아래 버튼 영역이 다른 인증 화면처럼 키보드 위 12pt 여백을 유지하도록 합니다.
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            VStack(spacing: 6) {
                                MoilMascotImage(width: 75, height: 74)
                                Text("모일")
                                    .font(MoilTypography.bold(22))
                                    .foregroundStyle(MoilColor.textPrimary)
                                Text("각자의 시간이 모여, 우리의 약속이 되는 곳")
                                    .font(MoilTypography.regular(13))
                                    .foregroundStyle(MoilColor.textSecondary)
                            }
                            .padding(.bottom, 36)

                            VStack(spacing: 12) {
                                VStack(spacing: 12) {
                                    MoilValidatedField(state: emailState, failureDelay: .zero) {
                                        AuthTextField(title: "이메일", text: $email, contentType: .emailAddress)
                                            .onChange(of: email) { _, _ in clearErrors() }
                                    }
                                    MoilValidatedField(state: passwordState, failureDelay: .zero) {
                                        AuthTextField(title: "비밀번호", text: $password, isSecure: true, contentType: .password)
                                            .onChange(of: password) { _, _ in clearErrors() }
                                            .onSubmit(submit)
                                    }
                                }
                                .modifier(MoilShakeEffect(animatableData: shakeCount))
                                HStack {
                                    Spacer()
                                    Button("비밀번호를 잊으셨나요?", action: onPasswordHelp)
                                        .font(MoilTypography.regular(13))
                                        .foregroundStyle(MoilColor.textSecondary)
                                }
                            }

                            SocialLoginRow(isLoading: isSocialLoginSubmitting) { provider in
                                Task {
                                    isSocialLoginSubmitting = true
                                    credentialError = nil
                                    socialLoginError = await onSocialLogin(provider)
                                    isSocialLoginSubmitting = false
                                }
                            }
                            .padding(.top, 44)

                            MoilInlineError(message: socialLoginError)
                                .padding(.top, socialLoginError == nil ? 0 : 16)
                                .animation(MoilMotion.standard, value: socialLoginError)
                        }
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .center)
                        // 입력칸 그림자 좌우가 잘리지 않도록 스크롤 영역은 화면 끝까지 넓히고 내용에만 여백을 둡니다.
                        // (예전에는 잘림을 막으려 스크롤 잘림을 꺼서, 키보드가 뜨면 소셜 로그인 줄이 로그인 버튼 위로 넘쳐 보였습니다.)
                        .padding(.horizontal, 24)
                    }
                    .padding(.horizontal, -24)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    // 스크롤 영역이 화면 대부분을 덮으므로, 스크롤로도 키보드를 내릴 수 있게 합니다.
                    .scrollDismissesKeyboard(.immediately)
                }

                VStack(spacing: 14) {
                        MoilPrimaryButton(title: "로그인", isEnabled: canSubmit, isLoading: isSubmitting, action: submit)

                        if !isKeyboardVisible {
                        Button {
                            showingSignUp = true
                        } label: {
                            Text("계정이 없으신가요? ")
                                .foregroundStyle(MoilColor.textSecondary)
                            Text("회원가입")
                                .fontWeight(.bold)
                                .foregroundStyle(MoilColor.primary)
                        }
                        .font(MoilTypography.regular(14))
                        }
                }
            }
            .safeAreaPadding(.top, 16)
            .padding(.horizontal, 24)
            .safeAreaPadding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
}
}

private struct SignUpInfoView: View {
    let onBack: () -> Void
    let onNext: (String, String) async -> String?
    @State private var name = ""
    @State private var email = ""
    @State private var isSubmitting = false
    @State private var serverError: String?

    private var emailIsValid: Bool {
        email.isEmpty || (email.contains("@") && email.contains("."))
    }

    private var canProceed: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !email.isEmpty && emailIsValid
    }

    private var emailState: MoilFieldState {
        guard !email.isEmpty else { return .neutral }
        return emailIsValid ? .success("올바른 형식이에요") : .failure("올바른 이메일 주소를 입력해주세요")
    }

    var body: some View {
        ZStack {
            MoilColor.background.ignoresSafeArea().moilDismissKeyboardOnTap()

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("회원가입")
                        .font(MoilTypography.bold(28))
                        .foregroundStyle(MoilColor.textPrimary)
                        .safeAreaPadding(.top, 16)

                    MoilValidatedField(label: "이름") {
                        AuthTextField(title: "이름 입력", text: $name, contentType: .name)
                    }
                    .padding(.top, 20)

                    MoilValidatedField(label: "이메일", state: emailState) {
                        AuthTextField(title: "moil@example", text: $email, contentType: .emailAddress)
                            .onChange(of: email) { _, _ in serverError = nil }
                    }
                    .padding(.top, 18)
                }

                Spacer()

                MoilInlineError(message: serverError)
                    .padding(.bottom, serverError == nil ? 0 : 12)
                    .animation(MoilMotion.standard, value: serverError)
                MoilPrimaryButton(title: "다음", isEnabled: canProceed, isLoading: isSubmitting) {
                    Task {
                        isSubmitting = true
                        serverError = await onNext(name, email)
                        isSubmitting = false
                    }
                }

                Button(action: onBack) {
                    Text("이미 계정이 있으신가요? ")
                        .foregroundStyle(MoilColor.textSecondary)
                    Text("로그인")
                        .fontWeight(.bold)
                        .foregroundStyle(MoilColor.primary)
                }
                .font(MoilTypography.regular(14))
                .padding(.top, 14)
                .safeAreaPadding(.bottom, 12)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 402)
        }
    }
}

private struct PasswordResetEmailView: View {
    let onBack: () -> Void
    let onNext: (String) async -> String?
    @State private var email = ""
    @State private var isSubmitting = false
    @State private var serverError: String?

    var body: some View {
        ZStack {
            MoilColor.background.ignoresSafeArea().moilDismissKeyboardOnTap()
            VStack(alignment: .leading, spacing: 0) {
                MoilSheetHeader(
                    title: "비밀번호 재설정",
                    subtitle: "가입한 이메일 주소로 인증번호를 보낼게요.",
                    leading: .back(action: onBack),
                    addsHorizontalPadding: false
                )
                AuthTextField(title: "moil@example", text: $email, contentType: .emailAddress)
                    .onChange(of: email) { _, _ in serverError = nil }
                    .padding(.top, 4)
                Spacer()
                MoilInlineError(message: serverError)
                    .padding(.bottom, serverError == nil ? 0 : 12)
                    .animation(MoilMotion.standard, value: serverError)
                MoilPrimaryButton(title: "인증번호 받기", isEnabled: email.contains("@"), isLoading: isSubmitting) {
                    Task { isSubmitting = true; serverError = await onNext(email); isSubmitting = false }
                }
                .safeAreaPadding(.bottom, 12)
            }
            .padding(.horizontal, 24).frame(maxWidth: 402)
        }
    }
}

private struct EmailVerificationView: View {
    let email: String
    let onBack: () -> Void
    let onNext: (String) async -> String?
    @State private var code = ""
    @State private var resendMessage = ""
    @State private var isSubmitting = false
    @State private var serverError: String?
    @FocusState private var isCodeFieldFocused: Bool
    @State private var isCaretVisible = true
    @State private var isEditingCode = true

    private var isComplete: Bool { code.count == 6 }

    private var codeState: MoilFieldState {
        // 입력하는 동안 빨간 문구가 깜빡이지 않도록, 6자리를 다 채웠을 때만 표시합니다.
        isComplete ? .success("6자리를 모두 입력했어요") : .neutral
    }

    /// 입력 중인 칸과 완료 상태를 테두리로 구분합니다.
    private func codeBoxBorder(at index: Int) -> Color {
        if isComplete { return MoilColor.success }
        if index == code.count && !code.isEmpty { return MoilColor.primary }
        return .clear
    }

    var body: some View {
        ZStack {
            MoilColor.background.ignoresSafeArea().moilDismissKeyboardOnTap()
            VStack(alignment: .leading, spacing: 0) {
                MoilSheetHeader(
                    title: "이메일 인증",
                    subtitle: "\(email)로 전송된 인증번호 6자리를 입력해주세요",
                    leading: .back(action: onBack),
                    addsHorizontalPadding: false
                )

                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { index in
                        ZStack {
                            Text(code.character(at: index))
                                .font(MoilTypography.bold(19))
                            if index == code.count && isEditingCode {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(MoilColor.textPrimary)
                                    .frame(width: 2, height: 24)
                                    .opacity(isCaretVisible ? 1 : 0.28)
                                    .accessibilityHidden(true)
                            }
                        }
                            .frame(width: 52, height: 52)
                            .moilFieldSurface(cornerRadius: 12)
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(codeBoxBorder(at: index), lineWidth: 1) }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    isEditingCode = true
                    isCodeFieldFocused = true
                }
                .background {
                    TextField("", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($isCodeFieldFocused)
                        .opacity(0.001)
                        .frame(width: 1, height: 1)
                }
                .onChange(of: code) { _, value in
                    code = String(value.filter(\.isNumber).prefix(6))
                    isEditingCode = code.count < 6
                    serverError = nil
                }
                .onChange(of: isCodeFieldFocused) { _, isFocused in
                    // 빈 곳을 눌러 키보드를 내리면 깜빡이는 커서도 함께 숨깁니다.
                    if !isFocused { isEditingCode = false }
                }
                .onAppear {
                    isEditingCode = true
                    isCodeFieldFocused = true
                    withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                        isCaretVisible = false
                    }
                }
                .padding(.top, 4)

                ZStack(alignment: .leading) {
                    if let message = codeState.message {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                            Text(message).font(MoilTypography.semibold(12))
                        }
                        .foregroundStyle(codeState.tint)
                        .transition(.opacity)
                    }
                }
                // 문구 자리를 미리 잡아 두어, 나타날 때 아래 버튼이 밀리지 않게 합니다.
                .frame(height: 18, alignment: .leading)
                .padding(.top, 10)
                .animation(MoilMotion.standard, value: codeState)

                Button("인증번호 재전송") { resendMessage = "인증번호를 다시 전송했어요" }
                    .font(MoilTypography.semibold(13))
                    .foregroundStyle(MoilColor.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
                if !resendMessage.isEmpty {
                    Text(resendMessage)
                        .font(MoilTypography.regular(12))
                        .foregroundStyle(MoilColor.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }

                Spacer()
                MoilInlineError(message: serverError)
                    .padding(.bottom, serverError == nil ? 0 : 12)
                    .animation(MoilMotion.standard, value: serverError)
                MoilPrimaryButton(title: "다음", isEnabled: isComplete, isLoading: isSubmitting) {
                    Task {
                        isSubmitting = true
                        serverError = await onNext(code)
                        isSubmitting = false
                    }
                }
                    .safeAreaPadding(.bottom, 12)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 402)
        }
    }
}

private extension String {
    func character(at index: Int) -> String {
        guard index < count else { return "" }
        return String(self[self.index(startIndex, offsetBy: index)])
    }
}

private struct PasswordSetupView: View {
    let onBack: () -> Void
    var actionTitle = "가입하기"
    let onComplete: (String, String) async -> String?
    @State private var password = ""
    @State private var confirmation = ""
    @State private var isSubmitting = false
    @State private var serverError: String?

    private var passwordIsValid: Bool { password.count >= 8 }
    private var passwordsMatch: Bool { !confirmation.isEmpty && password == confirmation }

    private var passwordState: MoilFieldState {
        guard !password.isEmpty else { return .neutral }
        return passwordIsValid ? .success("올바른 형식이에요") : .failure("비밀번호는 8자 이상이어야 해요")
    }

    private var confirmationState: MoilFieldState {
        guard !confirmation.isEmpty else { return .neutral }
        return passwordsMatch ? .success("비밀번호가 일치해요") : .failure("비밀번호가 일치하지 않아요")
    }

    var body: some View {
        ZStack {
            MoilColor.background.ignoresSafeArea().moilDismissKeyboardOnTap()
            VStack(alignment: .leading, spacing: 0) {
                MoilSheetHeader(title: "비밀번호 설정", leading: .back(action: onBack), addsHorizontalPadding: false)
                MoilValidatedField(label: "비밀번호", state: passwordState) {
                    AuthTextField(title: "비밀번호 입력", text: $password, isSecure: true, contentType: .newPassword)
                }

                MoilValidatedField(label: "비밀번호 확인", state: confirmationState) {
                    AuthTextField(title: "비밀번호 재입력", text: $confirmation, isSecure: true, contentType: .newPassword)
                }
                .padding(.top, 22)
                Spacer()
                MoilInlineError(message: serverError)
                    .padding(.bottom, serverError == nil ? 0 : 12)
                    .animation(MoilMotion.standard, value: serverError)
                MoilPrimaryButton(title: actionTitle, isEnabled: passwordIsValid && passwordsMatch, isLoading: isSubmitting) {
                    Task {
                        isSubmitting = true
                        serverError = await onComplete(password, confirmation)
                        isSubmitting = false
                    }
                }
                    .safeAreaPadding(.bottom, 12)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 402)
        }
    }
}

private struct AuthTextField: View {
    let title: String
    @Binding var text: String
    var isSecure = false
    var contentType: UITextContentType?
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if isSecure && !isRevealed {
                    SecureField(title, text: $text)
                } else {
                    TextField(title, text: $text)
                }
            }
            .textContentType(contentType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            if isSecure {
                Button { isRevealed.toggle() } label: {
                    Image(systemName: isRevealed ? "eye" : "eye.slash")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(MoilColor.textTertiary)
                }
                .accessibilityLabel(isRevealed ? "비밀번호 숨기기" : "비밀번호 표시")
            }
        }
        .moilField()
    }
}

/// 피그마 로그인 화면의 간편 로그인 영역입니다.
private struct SocialLoginRow: View {
    let onSelect: (String) -> Void
    var isLoading = false

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 12) {
                dividerLine
                Text("간편로그인/회원가입")
                    .font(MoilTypography.regular(13))
                    .foregroundStyle(MoilColor.textSecondary)
                    .fixedSize()
                dividerLine
            }
            HStack(spacing: 16) {
                socialButton("구글", image: "Social google")
                socialButton("애플", image: "Social apple", adaptiveTint: true)
                socialButton("카카오", image: "SocialKakao", inset: 16)
            }
            .overlay {
                if isLoading {
                    ProgressView()
                        .tint(MoilColor.primary)
                }
            }
        }
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(MoilColor.textTertiary.opacity(0.34))
            .frame(height: 1)
    }

    private let socialButtonSize: CGFloat = 68

    /// 구글/애플 에셋은 캔버스 안에 여백이 이미 포함돼 있는 반면
    /// 카카오 에셋은 원이 캔버스에 꽉 차 있어, 같은 프레임이면 카카오만 더 커 보입니다.
    /// inset으로 그 여백 차이를 보정해 시각적 크기를 맞춥니다.
    private func socialButton(_ name: String, image: String, adaptiveTint: Bool = false, inset: CGFloat = 0) -> some View {
        Button { onSelect(name) } label: {
            Image(image)
                .renderingMode(adaptiveTint ? .template : .original)
                .resizable()
                .scaledToFit()
                .padding(inset)
                .frame(width: socialButtonSize, height: socialButtonSize)
                .foregroundStyle(adaptiveTint ? MoilColor.textPrimary : Color.primary)
        }
        .disabled(isLoading)
        .accessibilityLabel("\(name)로 로그인")
    }
}

#Preview {
    AuthFlowView()
        .environmentObject(MoilSessionStore())
        .environmentObject(MoilGroupStore())
        .environmentObject(MoilEventStore())
}
