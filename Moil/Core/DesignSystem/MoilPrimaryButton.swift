import SwiftUI

struct MoilPrimaryButton: View {
    let title: String
    var isEnabled = true
    var isLoading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .font(MoilTypography.bold(16))
                    .opacity(isLoading ? 0 : 1)
                if isLoading {
                    ProgressView()
                        .tint(.white)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            // 배경까지 버튼 라벨에 넣어야 눌림 효과가 글자만이 아니라 버튼 전체에 함께 적용됩니다.
            .background(isEnabled ? MoilColor.primary : MoilColor.primary.opacity(0.78))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(MoilPressableStyle(scale: 0.98))
        .frame(maxWidth: .infinity)
        .disabled(!isEnabled || isLoading)
        .animation(MoilMotion.quick, value: isEnabled)
        .animation(MoilMotion.quick, value: isLoading)
    }
}
