import SwiftUI

struct ElapsedPlaybackTimeView: View {
    @EnvironmentObject private var musicManager: MusicManager
    
    let startTime: Date
    let duration: TimeInterval
    var usesLocalPlayerClock: Bool = false
    var font: Font = .caption
    var color: Color = .secondary
    
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Self.format(elapsedTime(at: context.date)))
                .font(font)
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }
    
    private func elapsedTime(at date: Date) -> TimeInterval {
        let rawTime: TimeInterval
        if usesLocalPlayerClock {
            rawTime = musicManager.playbackTime
        } else {
            rawTime = date.timeIntervalSince(startTime)
        }
        
        let clamped = max(0, rawTime)
        if duration > 0 {
            return min(clamped, duration)
        }
        return clamped
    }
    
    static func format(_ time: TimeInterval) -> String {
        let totalSeconds = max(0, Int(time.rounded(.down)))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}
