import Foundation
import MultipeerConnectivity
import Combine
import CryptoKit

@MainActor
class NearbyConnectionManager: NSObject, ObservableObject {
    // Published properties for UI updates
    @Published private(set) var nearbyUsers: [String: NearbyListeningUpdate] = [:] // peerID: listening update
    
    private var lastBroadcastTime: Date = .distantPast
    private let broadcastInterval: TimeInterval = 3.0
    private var currentUsername: String?
    private var currentProfileImageUrl: String?
    private var currentUserId: String?
    private var listeningPrivacy: User.ListeningPrivacy = .private_
    private var friendIds: Set<String> = []
    /// Friend tags received from each connected peer, by peer display name.
    private var receivedFriendTags: [String: Set<String>] = [:]
    private var hasStarted = false
    @Published private(set) var connectedPeers: [MCPeerID] = []
    
    // MultipeerConnectivity properties
    private let serviceType = "music-media"
    private let myPeerId: MCPeerID
    private var session: MCSession
    private var serviceAdvertiser: MCNearbyServiceAdvertiser
    private var serviceBrowser: MCNearbyServiceBrowser
    
    // Current song to share
    private var currentSong: Song?
    
    private var reconnectionTimer: Timer?
    private var isInBackground = false
    private var isReconnecting = false
    
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    
    private var heartbeatTimer: Timer?
    private let heartbeatInterval: TimeInterval = 8.0
    private var lastHeartbeatTime: Date = Date()
    private let connectionTimeout: TimeInterval = 10.0
    private var peerLastSuccessfulSendTimes: [MCPeerID: Date] = [:]
    
    private let maxReconnectionAttempts = 3
    private let disconnectedPeerTimeout: TimeInterval = 20
    private var reconnectionAttempts: [MCPeerID: Int] = [:]
    
    #if targetEnvironment(simulator)
    private let isSimulator = true
    #else
    private let isSimulator = false
    #endif
    
    override init() {
        // Create a unique identifier for this device
        let deviceName = UIDevice.current.name
        let uniqueSuffix = String(UUID().uuidString.prefix(4))
        #if targetEnvironment(simulator)
        myPeerId = MCPeerID(displayName: "Simulator-\(deviceName)-\(uniqueSuffix)")
        #else
        myPeerId = MCPeerID(displayName: "\(deviceName)-\(uniqueSuffix)")
        #endif
        
        print("🔍 Initializing NearbyConnectionManager with peer ID: \(myPeerId.displayName)")
        
        session = MCSession(peer: myPeerId, securityIdentity: nil, encryptionPreference: .required)
        
        serviceAdvertiser = MCNearbyServiceAdvertiser(
            peer: myPeerId,
            discoveryInfo: nil,
            serviceType: serviceType
        )
        
        serviceBrowser = MCNearbyServiceBrowser(peer: myPeerId, serviceType: serviceType)
        
        super.init()
        
        session.delegate = self
        serviceAdvertiser.delegate = self
        serviceBrowser.delegate = self
        
        setupNotifications()
        
        print("✅ NearbyConnectionManager initialized and services started")
    }
    
    private func setupNotifications() {
        NotificationCenter.default.addObserver(self,
                                            selector: #selector(handleAppDidEnterBackground),
                                            name: UIApplication.didEnterBackgroundNotification,
                                            object: nil)
        
        NotificationCenter.default.addObserver(self,
                                            selector: #selector(handleAppWillEnterForeground),
                                            name: UIApplication.willEnterForegroundNotification,
                                            object: nil)
    }
    
    @objc private func handleAppDidEnterBackground() {
        Task { @MainActor in
            isInBackground = true
            print("NearbyConnectionManager: App entered background")
            stopServicesKeepingSession()
        }
    }
    
    @objc private func handleAppWillEnterForeground() {
        Task { @MainActor in
            isInBackground = false
            print("NearbyConnectionManager: App will enter foreground")
            
            // End background task if it's running
            await endBackgroundTask()
            
            if hasStarted {
                restartDiscovery()
            }
        }
    }
    
    private func endBackgroundTask() async {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
    
    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        restartDiscovery()
    }
    
    func stop() {
        hasStarted = false
        serviceAdvertiser.stopAdvertisingPeer()
        serviceBrowser.stopBrowsingForPeers()
        session.disconnect()
        nearbyUsers.removeAll()
        connectedPeers.removeAll()
        receivedFriendTags.removeAll()
    }
    
    func updateIdentity(userId: String?, privacy: User.ListeningPrivacy) {
        let shouldRestart = currentUserId != userId
            || listeningPrivacy != privacy
        currentUserId = userId
        listeningPrivacy = privacy
        
        guard shouldRestart else { return }
        // Update or remove this user on devices that are already connected.
        sendFriendTags()
        sendCurrentState()
        if hasStarted, !isInBackground {
            restartDiscovery()
        }
    }
    
    /// Shows or hides a Private user on connected devices as friendships change.
    func updateFriends(_ friendIds: Set<String>) {
        guard self.friendIds != friendIds else { return }
        self.friendIds = friendIds
        sendFriendTags()
        if isPrivate {
            sendCurrentState()
        }
    }
    
    private func startServices() {
        guard !isInBackground else { return }
        print("🚀 Starting nearby services...")
        // Private users advertise too, or two Private friends could never connect.
        print("📡 Starting advertising as: \(myPeerId.displayName)")
        serviceAdvertiser.startAdvertisingPeer()
        
        print("🔍 Starting browsing for peers")
        serviceBrowser.startBrowsingForPeers()
        
        startHeartbeat()
        print("✅ All services started")
    }
    
    private func stopServicesKeepingSession() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        serviceAdvertiser.stopAdvertisingPeer()
        serviceBrowser.stopBrowsingForPeers()
    }
    
    private func restartDiscovery() {
        stopServicesKeepingSession()
        serviceAdvertiser = MCNearbyServiceAdvertiser(
            peer: myPeerId,
            discoveryInfo: nil,
            serviceType: serviceType
        )
        serviceAdvertiser.delegate = self
        serviceBrowser = MCNearbyServiceBrowser(peer: myPeerId, serviceType: serviceType)
        serviceBrowser.delegate = self
        startServices()
    }
    
    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: heartbeatInterval, repeats: true) { [weak self] _ in
            self?.sendHeartbeat()
        }
    }
    
    private func sendHeartbeat() {
        guard !connectedPeers.isEmpty else { return }
        
        let heartbeat = [
            "type": "heartbeat",
            "timestamp": Date().timeIntervalSince1970,
            "deviceName": myPeerId.displayName
        ] as [String: Any]
        
        if let heartbeatData = try? JSONSerialization.data(withJSONObject: heartbeat) {
            for peer in session.connectedPeers {
                do {
                    try session.send(heartbeatData, toPeers: [peer], with: .reliable)
                    updateLastSuccessfulSendTime(for: peer)
                } catch {
                    print("❌ Failed heartbeat to \(peer.displayName): \(error)")
                    handleConnectionFailure()
                }
            }
        }
    }
    
    private func updateLastSuccessfulSendTime(for peer: MCPeerID) {
        peerLastSuccessfulSendTimes[peer] = Date()
    }
    
    private func handleConnectionFailure() {
        let currentTime = Date()
        
        // Check each peer individually
        for (peer, lastSuccessTime) in peerLastSuccessfulSendTimes {
            let timeSinceLastSuccess = currentTime.timeIntervalSince(lastSuccessTime)
            print("⚠️ Time since last successful communication with \(peer.displayName): \(Int(timeSinceLastSuccess))s")
            
            if timeSinceLastSuccess > connectionTimeout {
                print("🔄 Starting recovery for \(peer.displayName)")
                Task { @MainActor in
                    // Try to reconnect to this specific peer
                    try? session.send("ping".data(using: .utf8)!, toPeers: [peer], with: .reliable)
                    
                    print("⏳ Grace period started for \(peer.displayName)")
                    // Wait for grace period
                    try? await Task.sleep(nanoseconds: 5_000_000_000) // 5 second grace period
                    
                    // Check if we've had successful communication during grace period
                    if let newLastSuccess = peerLastSuccessfulSendTimes[peer],
                       currentTime.timeIntervalSince(newLastSuccess) > connectionTimeout {
                        print("❌ Grace period expired for \(peer.displayName) - removing peer")
                        connectedPeers.removeAll(where: { $0 == peer })
                        nearbyUsers.removeValue(forKey: peer.displayName)
                        peerLastSuccessfulSendTimes.removeValue(forKey: peer)
                    }
                }
            }
        }
    }
    
    func updateUserProfile(username: String?, profileImageUrl: String?) {
        currentUsername = username
        currentProfileImageUrl = profileImageUrl
        sendCurrentState()
    }
    
    func updateCurrentSong(_ song: Song?) {
        print("🎵 Updating current song: \(song?.title ?? "nil")")
        let previousSongId = currentSong?.id
        currentSong = song
        
        #if targetEnvironment(simulator)
        print("📱 Running in simulator - will receive songs but not send them")
        #else
        let songChanged = previousSongId != song?.id
        let shouldRebroadcast = song == nil
            || songChanged
            || Date().timeIntervalSince(lastBroadcastTime) >= broadcastInterval
        
        guard shouldRebroadcast else { return }
        
        print("📡 Broadcasting song update to \(connectedPeers.count) peers")
        sendCurrentState()
        lastBroadcastTime = Date()
        #endif
    }
    
    private func makeBroadcast() -> NearbySongBroadcast? {
        guard let song = currentSong else { return nil }
        let username = currentUsername ?? myPeerId.displayName
        return NearbySongBroadcast(
            song: song,
            userId: currentUserId,
            username: username,
            profileImageUrl: currentProfileImageUrl
        )
    }
    
    private var isPrivate: Bool { listeningPrivacy == .private_ }
    
    /// Private users appear in Nearby only to friends.
    private func canSeeMe(_ peer: MCPeerID) -> Bool {
        !isPrivate || isFriend(peer)
    }
    
    /// True when both devices list the other's account as a friend.
    private func isFriend(_ peer: MCPeerID) -> Bool {
        guard let received = receivedFriendTags[peer.displayName] else { return false }
        return !received.isDisjoint(with: friendTags(from: peer, to: myPeerId))
    }
    
    /// One tag per friendship. Only the two friends' devices can match a tag, so
    /// a Private user can find friends without telling strangers who they are.
    private func friendTags(from sender: MCPeerID, to receiver: MCPeerID) -> Set<String> {
        guard let currentUserId else { return [] }
        return Set(friendIds.map { friendId in
            let pair = [currentUserId, friendId].sorted().joined(separator: "|")
            let value = "\(sender.displayName)|\(receiver.displayName)|\(pair)"
            return Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
        })
    }
    
    private func sendFriendTags(to requestedPeers: [MCPeerID]? = nil) {
        for peer in requestedPeers ?? session.connectedPeers {
            let message: [String: Any] = [
                "type": "friendTags",
                "tags": Array(friendTags(from: myPeerId, to: peer))
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: message) else { continue }
            send(data, to: peer)
        }
    }
    
    /// Sends the current song, or presence when nothing is playing. Peers who
    /// can't see this user get a clear, which removes any row already on screen.
    private func sendCurrentState(to requestedPeers: [MCPeerID]? = nil) {
        let peers = requestedPeers ?? session.connectedPeers
        guard !peers.isEmpty else { return }
        
        guard let clearData = try? JSONSerialization.data(withJSONObject: ["type": "songClear"]) else { return }
        let visiblePeers = Set(peers.filter(canSeeMe))
        let visibleData = visiblePeers.isEmpty
            ? nil
            : makeBroadcast().flatMap { try? JSONEncoder().encode($0) } ?? makePresenceData()
        for peer in peers {
            send(visiblePeers.contains(peer) ? visibleData ?? clearData : clearData, to: peer)
        }
    }
    
    private func makePresenceData() -> Data? {
        guard let currentUserId,
              let currentUsername, !currentUsername.isEmpty else { return nil }
        return try? JSONEncoder().encode(NearbyPresence(
            userId: currentUserId,
            username: currentUsername,
            profileImageUrl: currentProfileImageUrl
        ))
    }
    
    private func send(_ data: Data, to peer: MCPeerID) {
        do {
            try session.send(data, toPeers: [peer], with: .reliable)
            updateLastSuccessfulSendTime(for: peer)
            print("✅ Sent nearby update to: \(peer.displayName)")
        } catch {
            print("❌ Failed to send nearby update to \(peer.displayName): \(error)")
            handleConnectionFailure()
        }
    }
    
    /// Peers get a new random ID each launch, so an earlier launch's row for the
    /// same account is replaced instead of shown twice.
    private func showNearbyUser(_ update: NearbyListeningUpdate, for peerID: MCPeerID) {
        var users = nearbyUsers
        if let userId = update.userId {
            users = users.filter { $0.value.userId != userId }
        }
        users[peerID.displayName] = update
        nearbyUsers = users
    }
    
    /// Removes a disconnected peer's row unless it reconnects in time.
    private func removePeerIfStillDisconnected(_ peerID: MCPeerID) async {
        try? await Task.sleep(for: .seconds(disconnectedPeerTimeout))
        guard !session.connectedPeers.contains(peerID) else { return }
        connectedPeers.removeAll { $0 == peerID }
        receivedFriendTags.removeValue(forKey: peerID.displayName)
        nearbyUsers.removeValue(forKey: peerID.displayName)
        peerLastSuccessfulSendTimes.removeValue(forKey: peerID)
    }
    
    private func resetReconnectionAttempts(for peer: MCPeerID) {
        reconnectionAttempts[peer] = 0
    }
    
    private func attemptReconnectionWithPeer(_ peerID: MCPeerID) async {
        // Prevent multiple simultaneous reconnection attempts
        guard !isReconnecting else {
            print("⚠️ Reconnection already in progress, skipping new attempt")
            return
        }
        
        guard let attempts = reconnectionAttempts[peerID], attempts < maxReconnectionAttempts else {
            print("❌ Max reconnection attempts reached for \(peerID.displayName)")
            connectedPeers.removeAll(where: { $0 == peerID })
            nearbyUsers.removeValue(forKey: peerID.displayName)
            peerLastSuccessfulSendTimes.removeValue(forKey: peerID)
            reconnectionAttempts.removeValue(forKey: peerID)
            return
        }
        
        isReconnecting = true
        print("🔄 Reconnection attempt \(attempts + 1)/\(maxReconnectionAttempts) for \(peerID.displayName)")
        reconnectionAttempts[peerID] = attempts + 1
        
        // Don't recreate session, just restart services
        serviceAdvertiser.stopAdvertisingPeer()
        serviceBrowser.stopBrowsingForPeers()
        
        try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second delay
        
        if hasStarted {
            startServices()
        }
        
        // Wait for potential reconnection
        try? await Task.sleep(nanoseconds: 5_000_000_000) // 5 second wait
        
        // If still not connected and not at max attempts, try again
        if !session.connectedPeers.contains(peerID) && reconnectionAttempts[peerID] ?? 0 < maxReconnectionAttempts {
            isReconnecting = false
            await attemptReconnectionWithPeer(peerID)
        } else if session.connectedPeers.contains(peerID) {
            print("✅ Successfully reconnected to \(peerID.displayName)")
            resetReconnectionAttempts(for: peerID)
            isReconnecting = false
        } else {
            isReconnecting = false
        }
    }
    
    deinit {
        Task { @MainActor in
            await endBackgroundTask()
            reconnectionTimer?.invalidate()
            heartbeatTimer?.invalidate()
            serviceAdvertiser.stopAdvertisingPeer()
            serviceBrowser.stopBrowsingForPeers()
        }
        NotificationCenter.default.removeObserver(self)
    }
}

// MARK: - MCSessionDelegate
extension NearbyConnectionManager: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            print("👥 Peer \(peerID.displayName) state changed to: \(state.description)")
            switch state {
            case .connected:
                if !connectedPeers.contains(peerID) {
                    connectedPeers.append(peerID)
                    print("✅ Successfully connected to peer: \(peerID.displayName)")
                    resetReconnectionAttempts(for: peerID)
                    
                    sendFriendTags(to: [peerID])
                    sendCurrentState(to: [peerID])
                }
            case .notConnected:
                print("⚠️ Peer disconnected: \(peerID.displayName)")
                if reconnectionAttempts[peerID] == nil {
                    reconnectionAttempts[peerID] = 0
                }
                Task {
                    await attemptReconnectionWithPeer(peerID)
                }
                Task {
                    await removePeerIfStillDisconnected(peerID)
                }
            case .connecting:
                print("🔄 Establishing connection with peer: \(peerID.displayName)")
            @unknown default:
                print("❓ Unknown connection state for peer: \(peerID.displayName)")
            }
        }
    }
    
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            print("📥 Received data from peer: \(peerID.displayName)")
            
            do {
                if let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   dict["type"] as? String == "heartbeat" {
                    print("💓 Received heartbeat from: \(peerID.displayName)")
                    lastHeartbeatTime = Date()
                    return
                }
                
                if let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   dict["type"] as? String == "songClear" {
                    print("🛑 Received song clear from: \(peerID.displayName)")
                    nearbyUsers.removeValue(forKey: peerID.displayName)
                    updateLastSuccessfulSendTime(for: peerID)
                    return
                }
                
                if let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   dict["type"] as? String == "friendTags" {
                    receivedFriendTags[peerID.displayName] = Set(dict["tags"] as? [String] ?? [])
                    updateLastSuccessfulSendTime(for: peerID)
                    if isPrivate {
                        sendCurrentState(to: [peerID])
                    }
                    return
                }
                
                if let presence = try? JSONDecoder().decode(NearbyPresence.self, from: data),
                   presence.type == NearbyPresence.messageType {
                    print("👋 \(presence.username) is nearby")
                    showNearbyUser(NearbyListeningUpdate(
                        userId: presence.userId,
                        username: presence.username,
                        profileImageUrl: presence.profileImageUrl,
                        song: nil
                    ), for: peerID)
                } else if let broadcast = try? JSONDecoder().decode(NearbySongBroadcast.self, from: data) {
                    print("🎵 Received song update from \(broadcast.username): \(broadcast.song.title)")
                    showNearbyUser(NearbyListeningUpdate(
                        userId: broadcast.userId,
                        username: broadcast.username,
                        profileImageUrl: broadcast.profileImageUrl,
                        song: broadcast.song
                    ), for: peerID)
                } else {
                    let song = try JSONDecoder().decode(Song.self, from: data)
                    print("🎵 Received legacy song update from \(peerID.displayName): \(song.title)")
                    showNearbyUser(NearbyListeningUpdate(
                        userId: nil,
                        username: peerID.displayName,
                        profileImageUrl: nil,
                        song: song
                    ), for: peerID)
                }
                updateLastSuccessfulSendTime(for: peerID)
                print("📊 Current nearby users count: \(nearbyUsers.count)")
                print("🎵 Current nearby songs: \(nearbyUsers.map { "\($0.key): \($0.value.song?.title ?? "no song")" }.joined(separator: ", "))")
            } catch {
                print("❌ Error processing data from \(peerID.displayName): \(error)")
                if let str = String(data: data, encoding: .utf8) {
                    print("📝 Received data as string: \(str)")
                }
            }
        }
    }
    
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

// MARK: - MCNearbyServiceAdvertiserDelegate
extension NearbyConnectionManager: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        print("📨 Received invitation from peer: \(peerID.displayName)")
        invitationHandler(true, session)
        print("✅ Accepted invitation from: \(peerID.displayName)")
    }
    
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        print("❌ Failed to start advertising: \(error.localizedDescription)")
    }
}

// MARK: - MCNearbyServiceBrowserDelegate
extension NearbyConnectionManager: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String : String]?) {
        print("✨ Found peer: \(peerID.displayName)")
        // Only the peer with the lexicographically smaller name invites, so both
        // devices do not invite each other at the same time.
        guard myPeerId.displayName < peerID.displayName else { return }
        print("📨 Sending invitation to peer: \(peerID.displayName)")
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }
    
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        print("⚠️ Lost sight of peer: \(peerID.displayName)")
        Task { @MainActor in
            if reconnectionAttempts[peerID] == nil {
                reconnectionAttempts[peerID] = 0
            }
            await attemptReconnectionWithPeer(peerID)
        }
    }
    
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        print("❌ Failed to start browsing: \(error.localizedDescription)")
    }
}

private extension MCSessionState {
    var description: String {
        switch self {
        case .notConnected: return "Not Connected"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        @unknown default: return "Unknown"
        }
    }
} 