import SwiftUI

struct StageSettings: View {
    @Bindable var p: Preferences
    let model: AppModel?
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(StageStyle.allCases) { style in
                SettingsIllustratedChoice(title: style.title, detail: caption(style), selected: p.stageStyle == style,
                                          action: { p.stageStyle = style }) {
                    StageField(style: style, theme: p.stageFollowsCover ? p.artworkTheme : nil).frame(height: 82).clipShape(.rect(cornerRadius: 10))
                }
            }
        }.padding(12)
        SettingToggle(title: "全屏配色跟随封面", detail: "用封面主色和点缀色绘制光影与线条。没有可用颜色时使用风格原色。", value: $p.stageFollowsCover)
        SettingToggle(title: "主窗口流光", detail: "让封面色在主窗口缓慢流动。关闭后只保留静态封面背景，全屏风格不受影响。", value: $p.flowBackground)
        SettingToggle(title: "节奏联动", detail: "让全屏背景和已开启的主窗口流光跟随低音和重拍。与悬浮窗频谱独立。",
                      impact: "默认开启。播放时首次使用动态背景可能请求系统音频录制权限。仅在本机分析，暂停、隐藏或减少动态效果时停止。",
                      value: $p.musicReactive)
        if p.musicReactive, let model, !model.rhythmStatus.isEmpty {
            SettingRow(title: "联动状态", detail: model.rhythmStatus) {
                Button("重试") { model.rhythmRetry &+= 1 }
            }
        }
    }
    private func caption(_ style: StageStyle) -> String {
        switch style {
        case .aurora: "暖色光带 · 大字"
        case .orbit: "环形轨迹 · 封面"
        case .tide: "波浪线条 · 上下句"
        }
    }
}

struct ReadingSettings: View {
    @Bindable var p: Preferences
    var body: some View {
        SettingToggle(title: "显示罗马音", detail: "优先用歌词自带读音。日语和韩语可在本机转写，专有名词和多音字可能不准。",
                      impact: "悬浮窗使用翻译行显示读音，空间不足时优先保留读音。", value: $p.showRomanization)
        SettingToggle(title: "前奏与间奏倒计时", detail: "距开唱至少 6 秒时提示。缺少结束时间的长间隔只在最后 4 秒提示下句。", value: $p.showCountdown)
    }
}

struct SpectrumPicker: View {
    @Bindable var p: Preferences
    var body: some View {
        VStack(spacing: 6) {
            let light = p.overlayEffectiveTheme.resolvedScheme == .light
            let theme = p.artworkTheme ?? .neutral
            let colors = p.overlayWaveformStyle == .artwork
                ? theme.waveformInks(lightGlass: light).map(LyricTypography.color)
                : [Color.white, Color.white]
            GuideWaveformCurve(bars: p.spectrumBars, inks: colors).frame(height: 18)
                .padding(12).background(Color(white: light ? 0.78 : 0.10), in: .rect(cornerRadius: 12))
            Text("频谱预览使用固定数据，切换形状和配色无需采集音频").font(.caption).foregroundStyle(.secondary)
        }.padding(.horizontal, 14).padding(.top, 12)
        SettingRow(title: "波形颜色", detail: "封面彩色跟随当前歌曲，自动适配深浅背景。") {
            Picker("波形颜色", selection: $p.overlayWaveformStyle) {
                ForEach(OverlayWaveformStyle.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 146)
        }
        SettingRow(title: "频谱形状", detail: "从左到右是低频到高频。柱形让各频段的变化更清晰。") {
            Picker("频谱形状", selection: $p.spectrumBars) {
                Text("曲线").tag(false)
                Text("柱形").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 146)
        }
    }
}
