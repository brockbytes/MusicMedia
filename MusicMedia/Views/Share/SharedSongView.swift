import SwiftUI
import UIKit

struct SharedSongView: View {
    @EnvironmentObject private var discoveryManager: DiscoveryManager
    @Environment(\.dismiss) private var dismiss
    
    let presentation: SharedSongPresentation
    
    @State private var isSaving = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var localArtwork: UIImage?
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                artwork
                    .frame(width: 180, height: 180)
                    .background(Color.gray.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                
                VStack(spacing: 6) {
                    Text(presentation.title)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .multilineTextAlignment(.center)
                    Text(presentation.artist)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    if !presentation.albumTitle.isEmpty {
                        Text(presentation.albumTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 4) {
                        Text(presentation.source == "shareLinkSave" ? "Shared by" : "Playing now from")
                            .font(.subheadline)
                        // The presentation's sharer is the credited discovery
                        // source, which can differ from the link's owner.
                        NavigationLink {
                            UserProfileView(username: presentation.sharerUsername)
                        } label: {
                            Text("@\(presentation.sharerUsername)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Cancel the tap padding so it doesn't affect spacing.
                        .padding(.vertical, -8)
                        .accessibilityLabel("View @\(presentation.sharerUsername)'s profile")
                    }
                    .padding(.top, 4)
                }
                
                Button {
                    Task { await saveSong() }
                } label: {
                    if isSaving {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Save to Apple Music")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
                
                Text("Saving this song credits @\(presentation.sharerUsername) for putting you onto it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                
                if let statusMessage {
                    Text(statusMessage)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                }
                
                Spacer()
            }
            .padding()
            .navigationTitle(presentation.source == "shareLinkSave" ? "Shared Song" : "Save Song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Couldn't Save", isPresented: $showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "Something went wrong.")
            }
        }
        .task(id: presentation.artworkURL) {
            localArtwork = nil
            guard let url = presentation.artworkURL, url.isFileURL else { return }
            let data = await Task.detached(priority: .utility) {
                try? Data(contentsOf: url)
            }.value
            guard !Task.isCancelled else { return }
            localArtwork = data.flatMap { UIImage(data: $0) }
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let url = presentation.artworkURL {
            if url.isFileURL {
                if let localArtwork {
                    Image(uiImage: localArtwork)
                        .resizable()
                        .scaledToFill()
                } else {
                    artworkPlaceholder
                }
            } else {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        artworkPlaceholder
                    }
                }
            }
        } else {
            artworkPlaceholder
        }
    }

    private var artworkPlaceholder: some View {
        Image(systemName: "music.note")
            .font(.system(size: 56))
            .foregroundStyle(.secondary)
    }
    
    private func saveSong() async {
        isSaving = true
        defer { isSaving = false }
        
        do {
            switch try await discoveryManager.saveSharedSongToLibrary(presentation) {
            case .credited:
                statusMessage = "Saved. @\(presentation.sharerUsername) got credit for putting you onto this song."
            case .alreadyCredited:
                statusMessage = "Saved. This song was already credited to @\(presentation.sharerUsername)."
            case .alreadyInLibrary:
                statusMessage = "This song is already in your Apple Music library, so it doesn't count as a new discovery."
            case .selfSave:
                statusMessage = "Saved. You don't get discovery credit for your own share."
            }
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}
