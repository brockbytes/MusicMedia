import SwiftUI
import MediaPlayer

enum MiniPlayerStyle {
    /// Rendered via `tabViewBottomAccessory` — no separate capsule; system provides the glass chrome.
    case systemAccessory
    /// Legacy overlay above a pre-iOS 26 tab bar.
    case standalone
}

struct MiniPlayerView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var listeningHistoryManager: ListeningHistoryManager
    var style: MiniPlayerStyle = .standalone
    
    private var isCommittedListen: Bool {
        guard let songId = musicManager.currentSong?.id else { return false }
        return listeningHistoryManager.committedListenSongId == songId
    }
    
    @State private var isSkipping = false
    @State private var showingNowPlaying = false
    
    private var track: Song? {
        musicManager.currentSong
    }
    
    var body: some View {
        Group {
            if track != nil {
                playerContent
                    .modifier(MiniPlayerChrome(style: style))
            }
        }
        .sheet(isPresented: $showingNowPlaying) {
            NavigationStack {
                NowPlayingView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                showingNowPlaying = false
                            }
                        }
                    }
            }
        }
    }
    
    private var playerContent: some View {
        HStack(spacing: 9) {
            if let track {
                HStack(spacing: 9) {
                    artwork(for: track)
                    
                    trackText(for: track)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    showingNowPlaying = true
                }
                .gesture(swipeToSkipGesture)
                
                playbackControls
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .listenCommitGlow(isCommittedListen)
    }
    
    private var playbackControls: some View {
        HStack(spacing: 14) {
            skipButton(systemName: "backward.fill") {
                try await musicManager.skipToPrevious()
            }
            
            skipButton(systemName: musicManager.isPlaying ? "pause.fill" : "play.fill") {
                try await musicManager.togglePlayPause()
            }
            
            skipButton(systemName: "forward.fill") {
                try await musicManager.skipToNext()
            }
        }
        .foregroundStyle(.primary)
    }
    
    private func skipButton(
        systemName: String,
        action: @escaping () async throws -> Void
    ) -> some View {
        Button {
            performSkip(action)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: MiniPlayerMetrics.skipButtonSize, height: MiniPlayerMetrics.skipButtonSize)
        }
        .buttonStyle(MiniPlayerIconButtonStyle())
    }
    
    private var swipeToSkipGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onEnded { value in
                guard !isSkipping else { return }
                
                let horizontal = value.translation.width
                let vertical = value.translation.height
                guard abs(horizontal) > abs(vertical), abs(horizontal) > 36 else { return }
                
                if horizontal < 0 {
                    performSkip { try await musicManager.skipToNext() }
                } else {
                    performSkip { try await musicManager.skipToPrevious() }
                }
            }
    }
    
    private func performSkip(_ action: @escaping () async throws -> Void) {
        guard !isSkipping else { return }
        isSkipping = true
        
        Task {
            defer { isSkipping = false }
            try? await action()
        }
    }
    
    @ViewBuilder
    private func artwork(for track: Song) -> some View {
        if let artworkURL = track.artworkURL,
           let artworkData = try? Data(contentsOf: artworkURL),
           let artwork = UIImage(data: artworkData) {
            Image(uiImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: MiniPlayerMetrics.artworkSize, height: MiniPlayerMetrics.artworkSize)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 14))
                .frame(width: MiniPlayerMetrics.artworkSize, height: MiniPlayerMetrics.artworkSize)
                .background(Color.gray.opacity(0.2))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
    
    private func trackText(for track: Song) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(track.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                
                ListenCommitIndicator(isCommitted: isCommittedListen)
            }
            
            HStack(spacing: 4) {
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                
                ElapsedPlaybackTimeView(
                    startTime: track.playbackDate,
                    duration: track.duration,
                    usesLocalPlayerClock: true,
                    font: .system(size: 12),
                    color: .secondary
                )
            }
        }
    }
}

private enum MiniPlayerMetrics {
    static let artworkSize: CGFloat = 32
    static let skipButtonSize: CGFloat = 40
    static let skipHighlightCircleSize: CGFloat = 38
    static let skipHighlightOpacity: CGFloat = 0.1
    static let skipHighlightAnimationDuration: TimeInterval = 0.24
}

private struct MiniPlayerIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(Color.primary.opacity(configuration.isPressed ? MiniPlayerMetrics.skipHighlightOpacity : 0))
                    .frame(
                        width: MiniPlayerMetrics.skipHighlightCircleSize,
                        height: MiniPlayerMetrics.skipHighlightCircleSize
                    )
            }
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(
                .easeOut(duration: MiniPlayerMetrics.skipHighlightAnimationDuration),
                value: configuration.isPressed
            )
    }
}

private struct MiniPlayerChrome: ViewModifier {
    let style: MiniPlayerStyle
    
    func body(content: Content) -> some View {
        switch style {
        case .systemAccessory:
            content
        case .standalone:
            content.liquidGlassCapsuleStyle()
        }
    }
}
