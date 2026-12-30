import SwiftUI

struct SongShareButton: View {
    @EnvironmentObject private var authManager: AuthManager
    @EnvironmentObject private var discoveryManager: DiscoveryManager
    
    let songId: String
    let title: String
    let artist: String
    let albumTitle: String
    var shareLinkProvider: (() async throws -> URL)? = nil
    
    @State private var shareURL: URL?
    @State private var isPreparingShare = false
    @State private var showShareSheet = false
    @State private var errorMessage: String?
    @State private var showError = false
    
    var body: some View {
        Button {
            Task { await prepareShare() }
        } label: {
            if isPreparingShare {
                ProgressView()
                    .frame(width: 28, height: 28)
            } else {
                Image(systemName: "square.and.arrow.up")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
        }
        .buttonStyle(.borderless)
        .disabled(isPreparingShare || authManager.currentUser?.id == nil)
        .accessibilityLabel("Share song")
        .sheet(isPresented: $showShareSheet) {
            if let shareURL {
                ActivityShareSheet(items: [shareURL])
            }
        }
        .alert("Couldn't Share", isPresented: $showError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "Something went wrong.")
        }
    }
    
    private func prepareShare() async {
        isPreparingShare = true
        defer { isPreparingShare = false }
        
        do {
            if let shareLinkProvider {
                shareURL = try await shareLinkProvider()
            } else {
                let share = try await discoveryManager.createShareLink(
                    songId: songId,
                    title: title,
                    artist: artist,
                    albumTitle: albumTitle
                )
                shareURL = share.url
            }
            showShareSheet = true
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
