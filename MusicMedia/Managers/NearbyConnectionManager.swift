import Foundation
import MultipeerConnectivity
import Combine

@MainActor
class NearbyConnectionManager: NSObject, ObservableObject {
    // Published properties for UI updates
    @Published private(set) var nearbyUsers: [String: NearbyListeningUpdate] = [:] // peerID: listening update
    
    private var lastBroadcastTime: Date = .distantPast
    private let broadcastInterval: TimeInterval = 3.0
    private var currentUsername: String?
    private var currentProfileImageUrl: String?
    private var currentUserId: String?
    private var friendIds: Set<String> = []
    private var listeningPrivacy: User.ListeningPrivacy = .public_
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
    private var isSharingEnabled = true
    
    func setSharingEnabled(_ enabled: Bool) {
        isSharingEnabled = enabled
        if enabled {
            if currentSong != nil {
                sendSongUpdate()
            }
        } else {
            sendSongClear()
        }
    }
    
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
    }
    
    func updateIdentity(userId: String?, friendIds: Set<String>, privacy: User.ListeningPrivacy) {
        let shouldRestart = currentUserId != userId
            || listeningPrivacy != privacy
            || self.friendIds != friendIds
        currentUserId = userId
        self.friendIds = friendIds
        listeningPrivacy = privacy
        setSharingEnabled(privacy != .private_)
        
        if shouldRestart, hasStarted, !isInBackground {
            restartDiscovery()
        }
    }
    
    private func startServices() {
        guard !isInBackground else { return }
        print("🚀 Starting nearby services...")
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
            discoveryInfo: discoveryInfo(),
            serviceType: serviceType
        )
        serviceAdvertiser.delegate = self
        serviceBrowser = MCNearbyServiceBrowser(peer: myPeerId, serviceType: serviceType)
        serviceBrowser.delegate = self
        startServices()
    }
    
    private func discoveryInfo() -> [String: String]? {
        guard let currentUserId else { return nil }
        return [
            "uid": currentUserId,
            "privacy": listeningPrivacy.rawValue
        ]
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
        
        #if !targetEnvironment(simulator)
        if currentSong != nil {
            sendSongUpdate()
        }
        #endif
    }
    
    func updateCurrentSong(_ song: Song?) {
        print("🎵 Updating current song: \(song?.title ?? "nil")")
        let previousSongId = currentSong?.id
        currentSong = song
        
        guard isSharingEnabled else {
            sendSongClear()
            return
        }
        
        #if targetEnvironment(simulator)
        print("📱 Running in simulator - will receive songs but not send them")
        #else
        let songChanged = previousSongId != song?.id
        let shouldRebroadcast = song == nil
            || songChanged
            || Date().timeIntervalSince(lastBroadcastTime) >= broadcastInterval
        
        guard shouldRebroadcast else { return }
        
        print("📡 Broadcasting song update to \(connectedPeers.count) peers")
        sendSongUpdate()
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
    
    private func sendSongUpdate() {
        if currentSong == nil {
            sendSongClear()
            return
        }
        
        guard let broadcast = makeBroadcast(),
              let songData = try? JSONEncoder().encode(broadcast) else {
            print("❌ Failed to encode song broadcast")
            return
        }
        
        sendData(songData)
    }
    
    private func sendSongClear() {
        let payload = ["type": "songClear"] as [String: String]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        sendData(data)
    }
    
    private func sendData(_ data: Data) {
        for peer in session.connectedPeers where shouldShare(with: peer) {
            do {
                print("📤 Sending song update to peer: \(peer.displayName)")
                try session.send(data, toPeers: [peer], with: .reliable)
                updateLastSuccessfulSendTime(for: peer)
                print("✅ Successfully sent song update to: \(peer.displayName)")
            } catch {
                print("❌ Failed to send song to \(peer.displayName): \(error)")
                handleConnectionFailure()
            }
        }
    }
    
    private var peerUserIds: [String: String] = [:]
    private var peerPrivacy: [String: User.ListeningPrivacy] = [:]
    
    private func rememberPeer(_ peerID: MCPeerID, discoveryInfo: [String: String]?) {
        if let uid = discoveryInfo?["uid"], !uid.isEmpty {
            peerUserIds[peerID.displayName] = uid
        }
        if let privacy = discoveryInfo?["privacy"] {
            peerPrivacy[peerID.displayName] = User.ListeningPrivacy(rawValue: privacy) ?? .public_
        }
    }
    
    private func shouldConnect(to peerID: MCPeerID, discoveryInfo: [String: String]?) -> Bool {
        rememberPeer(peerID, discoveryInfo: discoveryInfo)
        
        let peerUid = discoveryInfo?["uid"] ?? peerUserIds[peerID.displayName]
        let remotePrivacy = User.ListeningPrivacy(rawValue: discoveryInfo?["privacy"] ?? "") ?? peerPrivacy[peerID.displayName] ?? .public_
        
        if remotePrivacy == .private_ {
            return false
        }
        if listeningPrivacy == .friendsOnly || remotePrivacy == .friendsOnly {
            guard let peerUid else { return false }
            return friendIds.contains(peerUid)
        }
        return true
    }
    
    private func shouldShare(with peer: MCPeerID) -> Bool {
        guard isSharingEnabled else { return false }
        return shouldConnect(to: peer, discoveryInfo: [
            "uid": peerUserIds[peer.displayName] ?? "",
            "privacy": peerPrivacy[peer.displayName]?.rawValue ?? User.ListeningPrivacy.public_.rawValue
        ])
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
                    
                    // Only send current song if we're not in simulator
                    #if !targetEnvironment(simulator)
                    if let songData = try? JSONEncoder().encode(makeBroadcast()) {
                        print("📤 Sending current song to newly connected peer")
                        try? session.send(songData, toPeers: [peerID], with: .reliable)
                    }
                    #endif
                }
            case .notConnected:
                print("⚠️ Peer disconnected: \(peerID.displayName)")
                if reconnectionAttempts[peerID] == nil {
                    reconnectionAttempts[peerID] = 0
                }
                Task {
                    await attemptReconnectionWithPeer(peerID)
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
                
                if let broadcast = try? JSONDecoder().decode(NearbySongBroadcast.self, from: data) {
                    print("🎵 Received song update from \(broadcast.username): \(broadcast.song.title)")
                    if let userId = broadcast.userId {
                        peerUserIds[peerID.displayName] = userId
                    }
                    if shouldDisplayNearbyUser(userId: broadcast.userId) {
                        nearbyUsers[peerID.displayName] = NearbyListeningUpdate(
                            userId: broadcast.userId,
                            username: broadcast.username,
                            profileImageUrl: broadcast.profileImageUrl,
                            song: broadcast.song
                        )
                    } else {
                        nearbyUsers.removeValue(forKey: peerID.displayName)
                    }
                } else {
                    let song = try JSONDecoder().decode(Song.self, from: data)
                    print("🎵 Received legacy song update from \(peerID.displayName): \(song.title)")
                    nearbyUsers[peerID.displayName] = NearbyListeningUpdate(
                        userId: nil,
                        username: peerID.displayName,
                        profileImageUrl: nil,
                        song: song
                    )
                }
                updateLastSuccessfulSendTime(for: peerID)
                print("📊 Current nearby users count: \(nearbyUsers.count)")
                print("🎵 Current nearby songs: \(nearbyUsers.map { "\($0.key): \($0.value.song.title)" }.joined(separator: ", "))")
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
        let info = context.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        let accepted = shouldConnect(to: peerID, discoveryInfo: info)
        invitationHandler(accepted, accepted ? session : nil)
        print(accepted ? "✅ Accepted invitation from: \(peerID.displayName)" : "🚫 Rejected invitation from: \(peerID.displayName)")
    }
    
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        print("❌ Failed to start advertising: \(error.localizedDescription)")
    }
}

// MARK: - MCNearbyServiceBrowserDelegate
extension NearbyConnectionManager: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String : String]?) {
        print("✨ Found peer: \(peerID.displayName)")
        guard shouldConnect(to: peerID, discoveryInfo: info) else { return }
        // Only the peer with the lexicographically smaller name invites, so both
        // devices do not invite each other at the same time.
        guard myPeerId.displayName < peerID.displayName else { return }
        print("📨 Sending invitation to peer: \(peerID.displayName)")
        let context = try? JSONEncoder().encode(discoveryInfo() ?? [:])
        browser.invitePeer(peerID, to: session, withContext: context, timeout: 10)
    }
    
    private func shouldDisplayNearbyUser(userId: String?) -> Bool {
        if listeningPrivacy == .friendsOnly {
            guard let userId else { return false }
            return friendIds.contains(userId)
        }
        return true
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