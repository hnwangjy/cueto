#if os(macOS)
import SwiftUI

struct IdlePopover: View {
    @ObservedObject var playback: PlaybackController
    let onOpenCueto: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.mid")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Cueto")
                        .font(.headline)
                    Text(String(localized: "当前没有音频正在播放"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !playback.availableAudioSources.isEmpty {
                AudioProcessList(playback: playback)
            }

            Divider()

            HStack {
                Button(String(localized: "打开 Cueto"), action: onOpenCueto)
                Spacer()
                Button(String(localized: "退出"), action: onQuit)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
        }
        .padding(16)
        .frame(width: playback.availableAudioSources.isEmpty ? 250 : 350)
    }
}

struct NowPlayingPopover: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var subtitles: CosmosSubtitleMonitor
    @ObservedObject var appleLyrics: AppleMusicLyricsMonitor
    @ObservedObject var liveSpeech: LiveSpeechCaptions
    var animatesTrackChanges = false
    let onOpenCueto: () -> Void
    let onQuit: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsAppleLyrics: Bool {
        appleLyrics.isEnabled && (appleLyrics.isPlaying || playback.bundleIdentifier == "com.apple.Music")
    }

    private var appleLyricsContent: AppleMusicLyricsPanel.Content {
        guard let key = appleLyrics.currentTrackKey else { return .loading }
        if playback.bundleIdentifier == "com.apple.Music" {
            if let title = playback.title, let lyricTitle = appleLyrics.currentTrackTitle,
               LyricMatching.normalized(title) != LyricMatching.normalized(lyricTitle) {
                return .loading
            }
            if let artist = playback.artist, let lyricArtist = appleLyrics.currentTrackArtist,
               LyricMatching.artist(artist) != LyricMatching.artist(lyricArtist) {
                return .loading
            }
        }
        if appleLyrics.hasTimedLyrics { return .timed(track: key) }
        return appleLyrics.showsMissingLyrics ? .missing : .loading
    }

    var body: some View {
        let selection = CaptionSelection.choose(source: playback.bundleIdentifier,
            native: subtitles.isEnabled ? subtitles.currentText : nil,
            generated: liveSpeech.text(for: playback.progressIdentity))
        let lyricsContent = showsAppleLyrics && selection == nil ? appleLyricsContent : nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                if animatesTrackChanges {
                    NotchTrackArtwork(artwork: playback.artwork)
                } else if let artwork = playback.artwork {
                    Image(nsImage: artwork)
                        .resizable().scaledToFill()
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .accessibilityLabel(String(localized: "当前播放封面"))
                } else if let icon = playback.applicationIcon {
                    Image(nsImage: icon)
                        .resizable().scaledToFit()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text(playback.applicationName)
                        Text("·")
                        Text(playback.isPlaying ? String(localized: "正在播放") : String(localized: "已暂停"))
                        Spacer(minLength: 8)
                        if (animatesTrackChanges || playback.artwork != nil), let icon = playback.applicationIcon {
                            Image(nsImage: icon)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 24, height: 24)
                                .accessibilityHidden(true)
                                .help(playback.applicationName)
                        }
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    TrackText(title: playback.title ?? playback.applicationName, artist: playback.artist,
                              animated: animatesTrackChanges)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: animatesTrackChanges ? 80 : nil)

            if let elapsedTime = playback.elapsedTime,
               let duration = playback.duration,
               duration > 0 {
                PlaybackProgressView(elapsedTime: elapsedTime, duration: duration,
                                     palette: playback.artworkPalette, error: playback.seekError, onSeek: playback.seek)
                    .id(playback.progressIdentity)
            }

            if let lyricsContent {
                AppleMusicLyricsPanel(lyrics: appleLyrics, content: lyricsContent,
                                      isInNotch: animatesTrackChanges)
            } else if let selection {
                VStack(alignment: .leading, spacing: 6) {
                    Label(selection.isNative ? String(localized: "小宇宙字幕") : String(localized: "本机实时字幕"),
                          systemImage: "captions.bubble")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(selection.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .lineLimit(2, reservesSpace: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            }

            if !playback.availableAudioSources.isEmpty {
                AudioProcessList(playback: playback)
            }

            Divider()

            HStack {
                Button(String(localized: "打开 Cueto")) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        onOpenCueto()
                    }
                }
                Spacer()
                Button(String(localized: "退出"), action: onQuit)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
        }
        .padding(16)
        .frame(width: 350)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28),
                   value: lyricsContent?.height(reservesLoadingHeight: animatesTrackChanges))
    }

}

private struct TrackText: View {
    let title: String
    let artist: String?
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            trackLabel(title) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            trackLabel(artist) {
                if let artist {
                    Text(artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func trackLabel(_ identity: String?, @ViewBuilder label: () -> some View) -> some View {
        if animated {
            let enter = (reduceMotion ? AnyTransition.opacity : .offset(y: 5).combined(with: .opacity))
                .animation(.easeOut(duration: 0.17).delay(0.10))
            let exit = (reduceMotion ? AnyTransition.opacity : .offset(y: -4).combined(with: .opacity))
                .animation(.easeIn(duration: 0.10))
            ZStack(alignment: .leading) {
                label()
                    .id(identity)
                    .transition(.asymmetric(insertion: enter, removal: exit))
            }
            .clipped()
            .animation(.smooth(duration: 0.27), value: identity)
        } else {
            label()
        }
    }
}

private struct NotchTrackArtwork: View {
    let artwork: NSImage?
    @State private var displayedArtwork: NSImage?

    init(artwork: NSImage?) {
        self.artwork = artwork
        _displayedArtwork = State(initialValue: artwork)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            if let displayedArtwork {
                Image(nsImage: displayedArtwork)
                    .resizable().scaledToFill()
                    .frame(width: 80, height: 80)
                    .id(ObjectIdentifier(displayedArtwork))
                    .transition(.opacity)
                    .accessibilityLabel(String(localized: "当前播放封面"))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 80, height: 80)
        .background(.primary.opacity(0.06), in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
        .task(id: artwork.map(ObjectIdentifier.init)) {
            guard artwork !== displayedArtwork else { return }
            if artwork == nil {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
            }
            withAnimation(.easeInOut(duration: 0.22)) {
                displayedArtwork = artwork
            }
        }
    }
}

private struct PlaybackProgressView: View {
    let elapsedTime: TimeInterval
    let duration: TimeInterval
    let palette: ArtworkProgressPalette?
    let error: String?
    let onSeek: (TimeInterval) -> Void
    @State private var preview: TimeInterval?
    @State private var hovering = false
    @State private var keyboardAdjusting = false
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var elapsed: TimeInterval { min(max(preview ?? elapsedTime, 0), duration) }
    private var interactionState: Int { preview != nil ? 2 : (hovering || keyboardAdjusting ? 1 : 0) }
    private var trackHeight: CGFloat { interactionState == 2 ? 12 : (interactionState == 1 ? 9 : 6) }
    private var thumbDiameter: CGFloat { interactionState == 2 ? 15 : (interactionState == 1 ? 13 : 0) }
    private var shapeMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
    }

    private var fillColor: Color {
        if let palette {
            return Color(nsColor: palette.fill(isDark: colorScheme == .dark, interaction: 0).nsColor)
        }
        return colorScheme == .light ? Color(white: 0.43) : .white.opacity(0.72)
    }
    private var railColor: Color {
        if let palette {
            return Color(nsColor: palette.track(isDark: colorScheme == .dark).nsColor)
        }
        return Color(white: colorScheme == .dark ? 0.32 : 0.90)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let width = max(geometry.size.width, 1)
                let fraction = elapsed / duration
                let thumbBounds: CGFloat = 16
                let thumbRadius = thumbBounds / 2
                ZStack(alignment: .leading) {
                    ProgressPill(height: trackHeight)
                        .fill(railColor)
                        .animation(shapeMotion, value: trackHeight)
                    ProgressPill(height: trackHeight)
                        .fill(fillColor)
                        .animation(shapeMotion, value: trackHeight)
                        .frame(width: max(0, width * fraction))
                }
                .frame(width: width, height: geometry.size.height)
                .overlay(alignment: .leading) {
                    ProgressPill(height: thumbDiameter, expandsHorizontally: false)
                        .fill(fillColor)
                        .animation(shapeMotion, value: thumbDiameter)
                        .frame(width: thumbBounds, height: thumbBounds)
                        .offset(x: min(max(width * fraction - thumbRadius, 0), max(width - thumbBounds, 0)))
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        preview = min(max(value.location.x / width, 0), 1) * duration
                    }
                    .onEnded { value in
                        let target = min(max(value.location.x / width, 0), 1) * duration
                        onSeek(target)
                        preview = nil
                    })
                .onHover {
                    hovering = $0
                    keyboardAdjusting = false
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: palette)
            }
            .frame(height: 22)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onChange(of: focused) { _, focused in
                if !focused { keyboardAdjusting = false }
            }
            .onKeyPress(.leftArrow) {
                keyboardAdjusting = true
                onSeek(max(elapsed - 5, 0))
                return .handled
            }
            .onKeyPress(.rightArrow) {
                keyboardAdjusting = true
                onSeek(min(elapsed + 5, duration))
                return .handled
            }
            .accessibilityRepresentation {
                Slider(value: Binding(get: { elapsed }, set: onSeek), in: 0...duration)
                    .accessibilityLabel(String(localized: "播放进度"))
                    .accessibilityValue(String(localized: "已播放 \(formatTime(elapsed))，总时长 \(formatTime(duration))"))
            }

            HStack(spacing: 8) {
                Text(formatTime(elapsed))
                    .foregroundStyle(preview != nil ? .primary : .secondary)
                    .accessibilityLabel(String(localized: "已播放 \(formatTime(elapsed))"))
                Spacer()
                Text(String(localized: "共 \(formatTime(duration))"))
                    .accessibilityLabel(String(localized: "总时长 \(formatTime(duration))"))
                Spacer()
                Text("−\(formatTime(max(duration - elapsed, 0)))")
                    .accessibilityLabel(String(localized: "剩余 \(formatTime(max(duration - elapsed, 0)))"))
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)

            if let error {
                Text(error).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
        }
    }

    private func formatTime(_ interval: TimeInterval) -> String {
        let totalSeconds = max(Int(interval.rounded(.down)), 0)
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

private struct ProgressPill: Shape {
    var height: CGFloat
    var expandsHorizontally = true

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let height = min(max(height, 0), rect.height)
        let width = expandsHorizontally ? rect.width : min(height, rect.width)
        guard height > 0, width > 0 else { return Path() }
        let bounds = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        let radius = min(height, width) / 2
        return Path(roundedRect: bounds, cornerRadius: radius)
    }
}

struct AppleMusicLyricsPanel: View {
    enum Content {
        case loading
        case missing
        case timed(track: String)

        func height(reservesLoadingHeight: Bool) -> CGFloat {
            switch self {
            case .timed: 124
            case .loading where reservesLoadingHeight: 124
            case .missing, .loading: 40
            }
        }
    }

    @ObservedObject var lyrics: AppleMusicLyricsMonitor
    let content: Content
    let isInNotch: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var missingTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.10)),
            removal: .opacity.animation(.easeOut(duration: 0.10))
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(String(localized: "Apple Music 歌词"), systemImage: "captions.bubble")
                .font(.caption)
                .foregroundStyle(.secondary)

            ZStack(alignment: .topLeading) {
                switch content {
                case .timed(let track):
                    AppleMusicLyricRows(lyrics: lyrics, animatesEntrance: isInNotch)
                        .id(track)
                        .transition(.identity)
                case .missing:
                    Text(String(localized: "未读取到歌词"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(height: 40, alignment: .leading)
                        .transition(missingTransition)
                case .loading:
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: content.height(reservesLoadingHeight: isInNotch), alignment: .top)
            .clipped()

            if case .timed = content, let error = lyrics.seekError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct AppleMusicLyricRows: View {
    @ObservedObject var lyrics: AppleMusicLyricsMonitor
    let animatesEntrance: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rows: [AnimatedLyricRow] = []
    @State private var displayedContext = LyricContext()
    @State private var transitionToken = UUID()
    @State private var hasPresentedLyrics = false

    private var visibleContext: LyricContext {
        let context = lyrics.lyricContext
        if context.previous == nil, context.current == nil, !lyrics.isInterlude {
            return LyricContext()
        }
        return context
    }

    private struct AnimatedLyricRow: Identifiable {
        enum ID: Hashable {
            case cue(LyricCue)
            case placeholder(Int)
        }
        let id: ID
        let cue: LyricCue?
        var position: CGFloat
        var current: Bool
        var clipPosition: CGFloat?

        init(cue: LyricCue?, position: Int) {
            self.id = cue.map(ID.cue) ?? .placeholder(position)
            self.cue = cue
            self.position = CGFloat(position)
            self.current = position == 1
            self.clipPosition = cue == nil ? CGFloat(position) : nil
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(rows) { row in
                lyricRow(row.cue, current: row.current)
                    .mask {
                        Rectangle()
                            .offset(y: ((row.clipPosition ?? row.position) - row.position) * 42)
                    }
                    .offset(y: row.position * 42)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .keyframeAnimator(initialValue: 1.0, trigger: hasPresentedLyrics) { [reduceMotion] content, progress in
            content
                .offset(y: reduceMotion ? 0 : 7 * (1 - progress))
                .opacity(reduceMotion ? 1 : 0.2 + 0.8 * progress)
        } keyframes: { _ in
            MoveKeyframe(0)
            CubicKeyframe(1, duration: 0.22)
        }
        .onAppear { updateRows(visibleContext, animated: false) }
        .onChange(of: visibleContext) { _, context in updateRows(context, animated: true) }
        .onDisappear { transitionToken = UUID() }
    }

    private func updateRows(_ context: LyricContext, animated: Bool) {
        let incoming = [
            AnimatedLyricRow(cue: context.previous, position: 0),
            AnimatedLyricRow(cue: context.current, position: 1),
            AnimatedLyricRow(cue: context.next, position: 2)
        ]
        let token = UUID()
        transitionToken = token
        if animatesEntrance, !reduceMotion, !hasPresentedLyrics, context.current != nil {
            hasPresentedLyrics = true
        }
        // Only adjacent sung lines share a row that can slide into place.
        guard animated, !reduceMotion, let previousLine = displayedContext.current,
              let nextLine = context.current, previousLine != nextLine,
              previousLine == context.previous || previousLine == context.next else {
            rows = incoming
            displayedContext = context
            return
        }
        let direction: CGFloat = previousLine == context.previous ? 1 : -1
        var prepared = rows
        for row in incoming where !prepared.contains(where: { $0.id == row.id }) {
            var entering = row
            entering.clipPosition = row.position
            switch row.position {
            case 0: entering.position = -1
            case 2: entering.position = 3
            default: entering.position = 1 + direction
            }
            prepared.append(entering)
        }
        let startingRows = prepared
        rows = startingRows
        displayedContext = context
        // Mount entering rows beyond the viewport before moving the group.
        DispatchQueue.main.async {
            guard transitionToken == token else { return }
            withAnimation(.spring(response: 0.46, dampingFraction: 0.9, blendDuration: 0.12)) {
                rows = startingRows.map { row in
                    if var target = incoming.first(where: { $0.id == row.id }) {
                        target.clipPosition = row.clipPosition
                        return target
                    }
                    var exiting = row
                    exiting.clipPosition = row.position
                    if row.position < 1 { exiting.position = -1 }
                    else if row.position > 1 { exiting.position = 3 }
                    else { exiting.position = 1 - direction }
                    return exiting
                }
            } completion: {
                guard transitionToken == token else { return }
                rows = incoming
            }
        }
    }

    private func lyricRow(_ cue: LyricCue?, current: Bool) -> some View {
        Button {
            if let cue { lyrics.seek(to: cue) }
        } label: {
            HStack(spacing: 8) {
                Text(cue?.text ?? (current && lyrics.isInterlude ? String(localized: "间奏") : ""))
                    .font(.system(size: 13, weight: current ? .semibold : .regular))
                    .foregroundStyle(current && cue != nil ? .primary : .secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let cue {
                    Text(String(format: "%d:%02d", Int(cue.time) / 60, Int(cue.time) % 60))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(LyricLineButtonStyle(current: current && cue != nil))
        .disabled(cue == nil || lyrics.isSeeking)
        .help(cue == nil ? "" : String(localized: "点击歌词跳转"))
    }
}

struct LyricTimingControls: View {
    @ObservedObject var lyrics: AppleMusicLyricsMonitor

    var body: some View {
        HStack(spacing: 8) {
            Button {
                lyrics.adjustTiming(by: 0.5)
            } label: {
                Label(String(localized: "提前"), systemImage: "minus")
            }
            .disabled(lyrics.timingOffset >= 10)
            Spacer(minLength: 0)
            Button(action: lyrics.resetTiming) {
                Text(lyrics.timingOffset == 0 ? String(localized: "同步") :
                        String(format: "%+.1f s", -lyrics.timingOffset))
                    .monospacedDigit()
                    .frame(minWidth: 52)
            }
            .disabled(lyrics.timingOffset == 0)
            .help(String(localized: "恢复原始时间"))
            Spacer(minLength: 0)
            Button {
                lyrics.adjustTiming(by: -0.5)
            } label: {
                Label(String(localized: "延后"), systemImage: "plus")
            }
            .disabled(lyrics.timingOffset <= -10)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 4)
        .frame(height: 26)
    }
}

private struct LyricLineButtonStyle: ButtonStyle {
    let current: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                current ? Color.accentColor.opacity(configuration.isPressed ? 0.18 : 0.10) :
                    Color.primary.opacity(configuration.isPressed ? 0.10 : (hovered ? 0.05 : 0)),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .onHover { hovered = $0 }
    }
}

struct AudioProcessList: View {
    @ObservedObject var playback: PlaybackController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "音频应用"))
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(String(localized: "\(playback.availableAudioSources.count) 个"))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(playback.availableAudioSources) { source in
                        HStack(spacing: 10) {
                            if let icon = source.icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 26, height: 26)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Text(source.applicationName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    if source.bundleIdentifier == playback.bundleIdentifier {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color.accentColor)
                                            .accessibilityLabel(String(localized: "当前来源"))
                                    }
                                }
                                Text(statusText(for: source))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                    playback.openApplication(for: source)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(String(localized: "前往"))
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                            }
                            .buttonStyle(SourceNavigationButtonStyle())
                            .help(String(localized: "打开并切换到 \(source.applicationName)"))
                            .accessibilityLabel(String(localized: "前往 \(source.applicationName)"))
                        }
                        .disabled(playback.openingSourceIdentifier != nil)
                        .padding(.horizontal, 8)
                        .frame(height: 44)
                        .background(
                            Color.accentColor.opacity(source.bundleIdentifier == playback.bundleIdentifier ? 0.06 : 0),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                    }
                }
            }
            .frame(height: min(max(CGFloat(playback.availableAudioSources.count) * 48 - 4, 0), 236))
            if let error = playback.sourceOpenError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .padding(.top, 3)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statusText(for source: ActiveAudioSource) -> String {
        if source.bundleIdentifier == playback.bundleIdentifier && playback.hasActiveSession {
            return playback.isPlaying ? String(localized: "当前播放") : String(localized: "已暂停")
        }
        if playback.activeAudioSources.contains(where: { $0.bundleIdentifier == source.bundleIdentifier }) {
            return String(localized: "正在播放")
        }
        return source.isRunningOutput ? String(localized: "音频流活跃") : String(localized: "未输出音频")
    }
}

private struct SourceNavigationButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background {
                ZStack {
                    Capsule().fill(Color(nsColor: .controlBackgroundColor))
                    Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (isHovered ? 0.07 : 0)))
                }
            }
            .overlay(Capsule().strokeBorder(Color.primary.opacity(isHovered ? 0.3 : 0.2), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { isHovered = $0 }
    }
}
#endif
