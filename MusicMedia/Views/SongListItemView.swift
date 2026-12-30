import SwiftUI
import UIKit

struct UserSongListItem: View {
    @EnvironmentObject var musicManager: MusicManager
    
    let song: Song
    let username: String
    let profileImageUrl: String?
    let timestamp: Date
    var showsProfileActions: Bool = true
    var showsElapsedPlaybackTime: Bool = false
    var usesLocalPlaybackClock: Bool = false
    var tracksListenCommit: Bool = false
    var showsListenCommit: Bool = false
    var onViewProfile: (() -> Void)? = nil
    var onSaveSong: (() -> Void)? = nil
    var shareLinkProvider: (() async throws -> URL)? = nil
    @State private var isCopyingLink = false
    @State private var noticeTitle = ""
    @State private var noticeMessage = ""
    @State private var showsNotice = false
    
    var body: some View {
        HStack(spacing: 12) {
            // Artwork
            if let artworkURL = song.artworkURL,
               let artworkData = try? Data(contentsOf: artworkURL),
               let artwork = UIImage(data: artworkData) {
                Image(uiImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 50, height: 50)
                    .cornerRadius(4)
                    .allowsHitTesting(false)
            } else {
                Image(systemName: "music.note")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 25, height: 25)
                    .frame(width: 50, height: 50)
                    .background(Color.gray.opacity(0.2))
                    .cornerRadius(4)
                    .allowsHitTesting(false)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(song.title)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    
                    if tracksListenCommit {
                        ListenCommitIndicator(isCommitted: showsListenCommit)
                    }
                }
                .allowsHitTesting(false)
                
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                
                HStack(spacing: 6) {
                    if let onViewProfile {
                        Button(action: onViewProfile) {
                            peerLabel
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Cancel the tap padding so it doesn't affect row spacing.
                        .padding(.vertical, -8)
                        .accessibilityLabel("View @\(username)'s profile")
                    } else {
                        peerLabel
                            .allowsHitTesting(false)
                    }
                    
                    Text("•")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .allowsHitTesting(false)
                    
                    if showsElapsedPlaybackTime {
                        ElapsedPlaybackTimeView(
                            startTime: timestamp,
                            duration: song.duration,
                            usesLocalPlayerClock: usesLocalPlaybackClock
                        )
                        .allowsHitTesting(false)
                    } else {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(Self.formatTimeAgo(timestamp, relativeTo: context.date))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            SongShareButton(
                songId: song.id,
                title: song.title,
                artist: song.artist,
                albumTitle: song.albumTitle,
                shareLinkProvider: shareLinkProvider
            )

            // More button
            if showsProfileActions {
                Menu {
                    Button {
                        showNotice(
                            title: "Report @\(username)",
                            message: "Reporting is not available yet. No report has been submitted."
                        )
                    } label: {
                        Label("Report", systemImage: "flag")
                    }
                    
                    Button {
                        showNotice(
                            title: "Block @\(username)",
                            message: "Blocking is not available yet. This user has not been blocked."
                        )
                    } label: {
                        Label("Block", systemImage: "hand.raised")
                    }

                    Button {
                        Task { await copyLink() }
                    } label: {
                        Label("Copy Link", systemImage: "doc.on.doc")
                    }
                    .disabled(isCopyingLink || shareLinkProvider == nil)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3)
                        .foregroundColor(.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("More options for @\(username)")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        // A separate background button covers the artwork and row padding.
        // Foreground profile/share/menu buttons keep independent destinations.
        .background {
            if let onSaveSong {
                Button(action: onSaveSong) {
                    Color.clear
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View song details for \(song.title) by \(song.artist)")
            }
        }
        .alert(noticeTitle, isPresented: $showsNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(noticeMessage)
        }
    }

    private var peerLabel: some View {
        HStack(spacing: 6) {
            profileAvatar
                .frame(width: 16, height: 16)
                .clipShape(Circle())
            Text(onViewProfile == nil ? username : "@\(username)")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func copyLink() async {
        guard !isCopyingLink, let shareLinkProvider else { return }
        isCopyingLink = true
        defer { isCopyingLink = false }
        do {
            let url = try await shareLinkProvider()
            UIPasteboard.general.url = url
            showNotice(title: "Link Copied", message: "The song link credits @\(username).")
        } catch {
            showNotice(title: "Couldn't Copy Link", message: error.localizedDescription)
        }
    }

    private func showNotice(title: String, message: String) {
        noticeTitle = title
        noticeMessage = message
        showsNotice = true
    }
    
    static func formatTimeAgo(_ date: Date, relativeTo now: Date = Date()) -> String {
        // Never count seconds.
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }
    
    @ViewBuilder
    private var profileAvatar: some View {
        if let profileImageUrl,
           let url = URL(string: profileImageUrl) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                default:
                    Image(systemName: "person.circle.fill")
                        .resizable()
                        .foregroundColor(.secondary)
                }
            }
        } else {
            Image(systemName: "person.circle.fill")
                .resizable()
                .foregroundColor(.secondary)
        }
    }
} 