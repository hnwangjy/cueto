#if os(macOS)
import AppKit
import Combine
import ServiceManagement
import Sparkle
import SwiftUI
import Speech
import UniformTypeIdentifiers

@MainActor
final class ExcludedAudioApps: ObservableObject {
    @Published private(set) var bundleIdentifiers: Set<String>
    @Published private(set) var applicationNames: [String: String]

    private let identifiersKey = "excludedAudioAppBundleIdentifiers"
    private let namesKey = "excludedAudioAppNames"

    init() {
        bundleIdentifiers = Set(UserDefaults.standard.stringArray(forKey: identifiersKey) ?? [])
        applicationNames = UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
    }

    func setExcluded(_ excluded: Bool, identifier: String, name: String) {
        if excluded {
            applicationNames[identifier] = name
            bundleIdentifiers.insert(identifier)
        } else {
            bundleIdentifiers.remove(identifier)
            applicationNames.removeValue(forKey: identifier)
        }
        UserDefaults.standard.set(bundleIdentifiers.sorted(), forKey: identifiersKey)
        UserDefaults.standard.set(applicationNames, forKey: namesKey)
    }
}

@MainActor
final class CuetoSettingsModel: ObservableObject {
    @Published private(set) var launchAtLogin = false
    @Published private(set) var requiresLoginItemApproval = false
    @Published private(set) var canCheckForUpdates = false
    @Published var errorMessage: String?

    private let updater: SPUUpdater

    private let onManualUpdateCheck: () -> Void

    init(updater: SPUUpdater, onManualUpdateCheck: @escaping () -> Void) {
        self.updater = updater
        self.onManualUpdateCheck = onManualUpdateCheck
        refresh()
    }

    var automaticallyChecksForUpdates: Bool {
        updater.automaticallyChecksForUpdates
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        requiresLoginItemApproval = status == .requiresApproval
        canCheckForUpdates = updater.canCheckForUpdates
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = String(localized: "无法更改开机启动设置：\(error.localizedDescription)")
        }
        refresh()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        updater.automaticallyChecksForUpdates = enabled
        objectWillChange.send()
    }

    func checkForUpdates() {
        guard updater.canCheckForUpdates else { return }
        onManualUpdateCheck()
        updater.checkForUpdates()
    }

    func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}

struct CuetoSettingsView: View {
    @AppStorage("openPanelAtNotch") private var openPanelAtNotch = true
    @AppStorage(MenuBarVolumeController.hapticsPreferenceKey) private var menuBarVolumeHapticsEnabled = true
    @AppStorage(PlaybackController.cosmosResumeRecoveryPreference) private var recoverCosmosAudioOnResume = false
    @ObservedObject var model: CuetoSettingsModel
    @ObservedObject var excludedApps: ExcludedAudioApps
    @ObservedObject var subtitles: CosmosSubtitleMonitor
    @ObservedObject var appleLyrics: AppleMusicLyricsMonitor
    @ObservedObject var cosmosRecovery: CosmosCrashRecoveryMonitor
    @State private var runningApps: [NSRunningApplication] = []

    private var appChoices: [(identifier: String, name: String)] {
        var names = excludedApps.applicationNames
        for app in runningApps where app.activationPolicy == .regular {
            if let identifier = app.bundleIdentifier, identifier != Bundle.main.bundleIdentifier {
                names[identifier] = app.localizedName ?? identifier
            }
        }
        return names.map { ($0.key, $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return String(localized: "版本 \(version)（\(build)）")
    }

    private enum Section: String, CaseIterable, Identifiable {
        case general, lyrics, hiddenApps, notch, experiments
        var id: Self { self }
        var title: String {
            switch self {
            case .general: String(localized: "通用")
            case .lyrics: String(localized: "Apple Music 歌词")
            case .hiddenApps: String(localized: "隐藏应用")
            case .notch: String(localized: "灵动岛")
            case .experiments: String(localized: "小宇宙实验功能")
            }
        }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .lyrics: "captions.bubble"
            case .hiddenApps: "eye.slash"
            case .notch: "macbook"
            case .experiments: "flask"
            }
        }
    }

    @State private var selectedSection: Section? = .general
    @FocusState private var focusedSection: Section?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 3) {
                    ForEach(Section.allCases) { section in
                        Button {
                            selectedSection = section
                            focusedSection = section
                        } label: {
                            Label {
                                Text(section.title)
                                    .font(.system(size: 13, weight: selectedSection == section ? .medium : .regular))
                            } icon: {
                                Image(systemName: section.icon)
                                    .symbolVariant(selectedSection == section ? .fill : .none)
                                    .font(.system(size: 13))
                                    .frame(width: 18)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(SettingsSidebarButtonStyle(isSelected: selectedSection == section))
                        .focusable()
                        .focusEffectDisabled()
                        .focused($focusedSection, equals: section)
                        .onMoveCommand { direction in
                            guard direction == .up || direction == .down,
                                  let index = Section.allCases.firstIndex(of: section) else { return }
                            let next = min(max(index + (direction == .down ? 1 : -1), 0), Section.allCases.count - 1)
                            focusedSection = Section.allCases[next]
                            selectedSection = Section.allCases[next]
                        }
                        .accessibilityAddTraits(selectedSection == section ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 36)
                Spacer(minLength: 0)
                Text(versionText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 18)
            }
            .frame(width: 190)

            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack(spacing: 8) {
                        Text((selectedSection ?? .general).title)
                            .font(.system(size: 24, weight: .semibold))
                        if selectedSection == .experiments {
                            Text("BETA")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                    }
                    switch selectedSection ?? .general {
                    case .general: generalSettings
                    case .lyrics: lyricsSettings
                    case .hiddenApps: hiddenAppSettings
                    case .notch: notchSettings
                    case .experiments: experimentalSettings
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.42))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.top, 36)
            .padding(.trailing, 20)
            .padding(.bottom, 20)
        }
        .background(SettingsWindowMaterial())
        .ignoresSafeArea()
        .frame(minWidth: 660, minHeight: 500)
        .onAppear {
            model.refresh()
            runningApps = NSWorkspace.shared.runningApplications
        }
        .onChange(of: selectedSection) { _, _ in
            model.refresh()
            runningApps = NSWorkspace.shared.runningApplications
        }
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                settingRow(title: String(localized: "登录时自动启动")) {
                    Toggle("", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(String(localized: "登录时自动启动"))
                }
                Divider().padding(.horizontal, 16)
                settingRow(title: String(localized: "自动检查更新")) {
                    Toggle("", isOn: Binding(get: { model.automaticallyChecksForUpdates }, set: model.setAutomaticallyChecksForUpdates))
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(String(localized: "自动检查更新"))
                }
                Divider().padding(.horizontal, 16)
                settingRow(title: String(localized: "音量触觉反馈")) {
                    Toggle("", isOn: $menuBarVolumeHapticsEnabled)
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(String(localized: "音量触觉反馈"))
                }
            }
            .modifier(SettingsCardMaterial())
            LiveSpeechSettings(captions: subtitles.liveSpeech)
                .modifier(SettingsCardMaterial())
            if model.requiresLoginItemApproval {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(String(localized: "需要在系统设置的“登录项”中允许 Cueto。")).font(.caption)
                    Spacer()
                    Button(String(localized: "打开系统设置"), action: model.openLoginItemsSettings)
                }
            }
            if let errorMessage = model.errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(String(localized: "立即检查更新"), action: model.checkForUpdates)
                    .disabled(!model.canCheckForUpdates)
                    .keyboardShortcut("u", modifiers: [.command])
            }
        }
    }

    private var lyricsSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
#if CUETO_APPLE_MUSIC_LYRICS
                settingRow(title: String(localized: "Apple Music 歌词")) {
                    Toggle("", isOn: $appleLyrics.isEnabled)
                        .labelsHidden().toggleStyle(.switch)
                }
                if appleLyrics.isEnabled {
                    if !appleLyrics.usesDirectLyrics {
                        Text(String(localized: "歌曲信息发送至 LRCLIB，歌词缓存在本机。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 14)
                            .padding(.trailing, 14)
                    }
                    HStack(spacing: 12) {
                        Text(appleLyrics.currentText ?? (appleLyrics.showsMissingLyrics ? String(localized: "未读取到歌词") : ""))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(appleLyrics.currentText == nil ? .secondary : .primary)
                            .lineLimit(2, reservesSpace: true)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if appleLyrics.needsPermission || appleLyrics.showsMissingLyrics {
                            Button(appleLyrics.needsPermission ? String(localized: "授权…") : String(localized: "重试"), action: appleLyrics.retry)
                                .help(appleLyrics.statusMessage)
                        }
                        if !appleLyrics.isDirectConnected && appleLyrics.currentText == nil {
                            Button(String(localized: "连接…"), action: appleLyrics.openDirectProbe)
                                .accessibilityLabel(String(localized: "连接 Apple Music"))
                        } else {
                            Button(action: appleLyrics.openDirectProbe) {
                                Image(systemName: "ellipsis")
                            }
                            .accessibilityLabel(String(localized: "管理 Apple Music 连接…"))
                        }
                    }
                    .contextMenu {
                        if appleLyrics.isDirectConnected {
                            Button(String(localized: "管理 Apple Music 连接…"), action: appleLyrics.openDirectProbe)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.leading, 14)
                    .padding(.trailing, 14)
                    .padding(.bottom, 12)
                    subtitleDisplayControls(width: $subtitles.musicWidth, speed: $subtitles.musicScrollSpeed)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "歌词校时"))
                            .font(.system(size: 12, weight: .medium))
                        LyricTimingControls(lyrics: appleLyrics)
                            .disabled(!appleLyrics.hasTimedLyrics)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
#endif
            }
            .modifier(SettingsCardMaterial())

        }
    }

    private var experimentalSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                settingRow(
                    title: String(localized: "菜单栏字幕 · 小宇宙")
                ) {
                    Toggle("", isOn: $subtitles.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                Text(String(localized: "跨桌面时字幕可能停止更新。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)

                if subtitles.isEnabled {
                    subtitleDisplayControls(width: $subtitles.cosmosWidth, speed: $subtitles.cosmosScrollSpeed)
                }

                if subtitles.isEnabled && subtitles.currentText == nil {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: subtitles.needsPermission ? "lock.circle" : "info.circle")
                        Text(subtitles.statusMessage)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if subtitles.needsPermission {
                            Button(String(localized: "授权…"), action: subtitles.requestPermission)
                                .controlSize(.small)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }

                if let text = subtitles.currentText {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(text).font(.system(size: 13)).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }


            }
            .modifier(SettingsCardMaterial())
            settingRow(title: String(localized: "续播音频恢复")) {
                Toggle("", isOn: $recoverCosmosAudioOnResume)
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityLabel(String(localized: "续播音频恢复"))
                    .help(String(localized: "续播前重新定位到暂停位置，缓解小宇宙播放无声。"))
            }
            .modifier(SettingsCardMaterial())
            VStack(alignment: .leading, spacing: 0) {
                settingRow(title: String(localized: "小宇宙异常退出后自动恢复")) {
                    Toggle("", isOn: $cosmosRecovery.isEnabled)
                        .labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(String(localized: "小宇宙异常退出后自动恢复"))
                        .help(String(localized: "仅在诊断报告确认已知的后台锁异常后重新打开，不发送播放指令。"))
                }
                if cosmosRecovery.isEnabled, let message = cosmosRecovery.statusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 14)
                }
            }
            .modifier(SettingsCardMaterial())
        }
    }

    private var notchSettings: some View {
        settingRow(title: String(localized: "灵动岛面板")) {
            Toggle("", isOn: $openPanelAtNotch)
                .labelsHidden().toggleStyle(.switch)
                .accessibilityLabel(String(localized: "灵动岛面板"))
                .help(String(localized: "悬停 MacBook 刘海展开，移开后收起"))
        }
        .modifier(SettingsCardMaterial())
    }

    private var hiddenAppSettings: some View {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 12) {
                    Text(String(localized: "勾选后，应用不会出现在控制栏、来源数量和音频应用列表中。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(String(localized: "添加应用…"), action: chooseApplication)
                        .controlSize(.small)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(appChoices, id: \.identifier) { app in
                            Toggle(isOn: Binding(
                                get: { excludedApps.bundleIdentifiers.contains(app.identifier) },
                                set: { excludedApps.setExcluded($0, identifier: app.identifier, name: app.name) }
                            )) {
                                HStack(spacing: 9) {
                                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.identifier) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                            .resizable()
                                            .frame(width: 18, height: 18)
                                    }
                                    Text(app.name)
                                        .lineLimit(1)
                                }
                            }
                            .toggleStyle(.checkbox)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 300)
                .modifier(SettingsCardMaterial())
            }

    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "选择要隐藏的应用")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundle = Bundle(url: url),
              let identifier = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        excludedApps.setExcluded(true, identifier: identifier, name: name)
    }

    private func subtitleDisplayControls(width: Binding<SubtitleWidth>, speed: Binding<SubtitleScrollSpeed>) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Text(String(localized: "显示宽度"))
                Spacer(minLength: 0)
                Picker(String(localized: "显示宽度"), selection: width) {
                    ForEach(SubtitleWidth.allCases, id: \.self) { width in
                        Text(width.title).tag(width)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
            HStack(spacing: 16) {
                Text(String(localized: "滚动速度"))
                Spacer(minLength: 0)
                Picker(String(localized: "滚动速度"), selection: speed) {
                    ForEach(SubtitleScrollSpeed.allCases, id: \.self) { speed in
                        Text(speed.title).tag(speed)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    private func settingRow<Accessory: View>(
        title: String,
        detail: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()
            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 17)
    }
}

private struct LiveSpeechSettings: View {
    @ObservedObject var captions: LiveSpeechCaptions
    @State private var showsLanguageModels = false
    @State private var podcastPage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "本机实时字幕"))
                Spacer()
                Toggle(String(localized: "本机实时字幕"), isOn: $captions.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if captions.isEnabled {
                Picker(String(localized: "识别语言"), selection: $captions.language) {
                    Text(String(localized: "自动")).tag(SpeechLanguageDetector.automatic)
                    ForEach(LiveSpeechCaptions.languages, id: \.self) { identifier in
                        Text(Locale.current.localizedString(forIdentifier: identifier) ?? identifier)
                            .tag(identifier)
                    }
                }
                Toggle(String(localized: "在线补充小宇宙词汇"), isOn: $captions.onlineNotes)
                    .toggleStyle(.switch)
                    .help(String(localized: "按播客名查询 Apple 播客目录。绑定主页后只访问小宇宙。"))
                if captions.onlineNotes, let episode = captions.currentEpisode {
                    HStack {
                        Text(episode.show).lineLimit(1)
                        TextField(String(localized: "小宇宙播客主页链接（可选）"), text: $podcastPage)
                            .onAppear { podcastPage = captions.boundPage }
                            .onChange(of: captions.boundPage) { _, page in podcastPage = page }
                            .onChange(of: episode.show) { _, _ in podcastPage = captions.boundPage }
                        Button(String(localized: "保存")) {
                            captions.bindPage(podcastPage)
                            podcastPage = captions.boundPage
                        }
                        .disabled(podcastPage == captions.boundPage ||
                                  (!podcastPage.isEmpty && PodcastNotes.pageID(podcastPage) == nil))
                    }
                }
                HStack {
                    Text(captions.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if captions.canRetry {
                        Button(String(localized: "重试"), action: captions.restart)
                    }
                }
            }
            Divider()
            DisclosureGroup(String(localized: "管理语言模型"), isExpanded: $showsLanguageModels) {
                VStack(alignment: .leading, spacing: 8) {
                    if captions.languageModels.isEmpty {
                        ProgressView().controlSize(.small)
                    }
                    ForEach(captions.languageModels) { model in
                        languageModelRow(model)
                    }
                    Text(captions.modelMessage ?? String(localized: "移除后，macOS 会在适当时机清理不再使用的模型。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }
            .task(id: showsLanguageModels) {
                guard showsLanguageModels else { return }
                while !Task.isCancelled {
                    await captions.refreshLanguageModels()
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func languageModelRow(_ model: LiveSpeechCaptions.LanguageModel) -> some View {
        HStack {
            Text(Locale.current.localizedString(forIdentifier: model.id) ?? model.id)
            Spacer()
            if model.isRemoving {
                ProgressView().controlSize(.small)
            } else {
                switch model.state {
                case .installed:
                    Text(String(localized: "已安装"))
                        .foregroundStyle(.secondary)
                case .downloading:
                    if let fraction = model.fractionCompleted {
                        ProgressView(value: fraction)
                            .frame(width: 75)
                            .accessibilityLabel(String(localized: "下载进度"))
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(String(localized: "正在下载…"))
                            .foregroundStyle(.secondary)
                    }
                case .supported:
                    Button(String(localized: "下载")) {
                        Task { await captions.downloadLanguage(model.id) }
                    }
                case .unsupported:
                    Text(String(localized: "不可用")).foregroundStyle(.secondary)
                @unknown default:
                    Text(String(localized: "不可用")).foregroundStyle(.secondary)
                }
                if captions.canRemoveLanguage(model) {
                    Button(String(localized: "移除")) {
                        Task { await captions.removeLanguage(model) }
                    }
                }
            }
        }
        .font(.callout)
        .controlSize(.small)
        .frame(minHeight: 22)
    }
}

private struct SettingsSidebarButtonStyle: ButtonStyle {
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let hovered = isHovered && isEnabled
        let opacity: Double = pressed ? 0.13 : (isSelected ? (hovered ? 0.085 : 0.055) : (hovered ? 0.035 : 0))
        configuration.label
            .foregroundStyle(Color.primary.opacity(isSelected || hovered || pressed ? 1 : 0.72))
            .background(Color.primary.opacity(opacity), in: RoundedRectangle(cornerRadius: 8))
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { isHovered = $0 }
            .onDisappear { isHovered = false }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct SettingsCardMaterial: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.09), lineWidth: 0.5)
            }
    }
}

private struct SettingsWindowMaterial: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
#endif
