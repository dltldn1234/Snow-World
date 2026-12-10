import SwiftUI

struct SnowSettingsView: View {
    @ObservedObject var settings: SnowSettings

    var body: some View {
        Form {
            Section {
                Toggle("눈 내리기", isOn: $settings.isSnowing)
                Toggle("눈 쌓기", isOn: $settings.accumulatesSnow)
                Slider(value: $settings.intensity, in: 0.1...1) { Text("눈의 양") }
                    .disabled(!settings.isSnowing)
            }
            Section {
                Toggle("마우스로 눈 굴리기", isOn: $settings.desktopInteractionModeEnabled)
                Toggle("산타와 선물", isOn: $settings.santaEventEnabled)
            }
            Section {
                Toggle("데스크탑 위에 눈 표시", isOn: $settings.desktopOverlayEnabled)
                Toggle("사이드 패널 표시", isOn: $settings.sidePanelEnabled)
            } footer: {
                Text("사이드 패널을 끄면 메뉴 막대의 눈송이 아이콘에서 다시 켤 수 있어요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 400)
        .fixedSize()
    }
}
