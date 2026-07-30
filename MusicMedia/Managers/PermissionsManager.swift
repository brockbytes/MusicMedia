import Foundation
import MediaPlayer
import CoreLocation
import UserNotifications
import AVFoundation
import UIKit
import CoreBluetooth
import Photos
import FirebaseFirestore
import FirebaseAuth

enum PermissionType: String, CaseIterable {
    case music = "Media & Apple Music"
    case location = "Location"
    case notifications = "Notifications"
    case microphone = "Microphone"
    case backgroundRefresh = "Background App Refresh"
    case siri = "Siri & Search"
    case bluetooth = "Bluetooth"
    case localNetwork = "Local Network"
    case photoLibrary = "Photo Library"
}

enum PermissionStatus {
    case granted
    case denied
    case notDetermined
    case restricted
    case limited
}

@MainActor
class PermissionsManager: NSObject, ObservableObject, CLLocationManagerDelegate, CBCentralManagerDelegate {
    @Published private(set) var permissionStatuses: [PermissionType: PermissionStatus] = [:]
    @Published var musicPermission: PermissionStatus = .notDetermined
    @Published var locationPermission: PermissionStatus = .notDetermined
    @Published var notificationPermission: PermissionStatus = .notDetermined
    
    private let locationManager = CLLocationManager()
    private let notificationCenter = UNUserNotificationCenter.current()
    private var bluetoothManager: CBCentralManager?
    private let db = Firestore.firestore()
    private var currentUserId: String?
    private var authStateListener: AuthStateDidChangeListenerHandle?
    
    override init() {
        super.init()
        locationManager.delegate = self
        bluetoothManager = CBCentralManager(delegate: self, queue: nil)
        updateAllPermissionStatuses()
        
        // Listen for auth state changes to update currentUserId
        authStateListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            self?.currentUserId = user?.uid
            if let userId = user?.uid {
                self?.loadPermissions(userId: userId)
            }
        }
    }
    
    // MARK: - Permission Status Updates
    
    func updateAllPermissionStatuses() {
        Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.updateMusicPermissionStatus() }
                group.addTask { await self.updateLocationPermissionStatus() }
                group.addTask { await self.updateNotificationPermissionStatus() }
                group.addTask { await self.updateMicrophonePermissionStatus() }
                group.addTask { await self.updateSiriPermissionStatus() }
                group.addTask { await self.updateBackgroundRefreshStatus() }
                group.addTask { await self.updateBluetoothStatus() }
                group.addTask { await self.updateLocalNetworkStatus() }
                group.addTask { await self.updatePhotoLibraryStatus() }
            }
        }
    }
    
    private func updateMusicPermissionStatus() async {
        let status = MPMediaLibrary.authorizationStatus()
        await MainActor.run {
            permissionStatuses[.music] = convertMPMediaLibraryAuthorizationStatus(status)
        }
    }
    
    private func updateLocationPermissionStatus() async {
        let status = locationManager.authorizationStatus
        await MainActor.run {
            permissionStatuses[.location] = convertCLAuthorizationStatus(status)
        }
    }
    
    private func updateNotificationPermissionStatus() async {
        let settings = await notificationCenter.notificationSettings()
        await MainActor.run {
            permissionStatuses[.notifications] = convertUNAuthorizationStatus(settings.authorizationStatus)
        }
    }
    
    private func updateMicrophonePermissionStatus() async {
        let status = AVAudioSession.sharedInstance().recordPermission
        await MainActor.run {
            permissionStatuses[.microphone] = convertAVPermission(status)
        }
    }
    
    private func updateSiriPermissionStatus() async {
        // Siri permissions are handled through Info.plist and system settings
        await MainActor.run {
            permissionStatuses[.siri] = .notDetermined
        }
    }
    
    private func updateBackgroundRefreshStatus() async {
        let status = UIApplication.shared.backgroundRefreshStatus
        await MainActor.run {
            permissionStatuses[.backgroundRefresh] = convertUIBackgroundRefreshStatus(status)
        }
    }
    
    private func updateBluetoothStatus() async {
        guard let manager = bluetoothManager else { return }
        await MainActor.run {
            permissionStatuses[.bluetooth] = convertCBManagerState(manager.state)
        }
    }
    
    private func updateLocalNetworkStatus() async {
        // Local network permissions are handled through Info.plist
        // and are requested when the feature is first used
        await MainActor.run {
            permissionStatuses[.localNetwork] = .notDetermined
        }
    }
    
    private func updatePhotoLibraryStatus() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        await MainActor.run {
            permissionStatuses[.photoLibrary] = convertPHAuthorizationStatus(status)
        }
    }
    
    // MARK: - Permission Requests
    
    /// Request music library access. Call this when user tries to access music features.
    func requestMusicPermissionIfNeeded() async -> Bool {
        let status = MPMediaLibrary.authorizationStatus()
        if status == .notDetermined {
            let newStatus = await MPMediaLibrary.requestAuthorization()
            await updateMusicPermissionStatus()
            return newStatus == .authorized
        }
        return status == .authorized
    }
    
    /// Request location access. Call this when user accesses nearby features.
    func requestLocationPermissionIfNeeded() {
        let status = locationManager.authorizationStatus
        if status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }
    
    /// Request notification permissions. Call this during onboarding or when needed.
    func requestNotificationPermissionIfNeeded() async -> Bool {
        let settings = await notificationCenter.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            do {
                return try await notificationCenter.requestAuthorization(options: [.alert, .badge, .sound])
            } catch {
                print("Error requesting notification permission: \(error)")
                return false
            }
        }
        return settings.authorizationStatus == .authorized
    }
    
    /// Request microphone access. Call this when user tries to use audio features.
    func requestMicrophonePermissionIfNeeded() async -> Bool {
        let status = AVAudioSession.sharedInstance().recordPermission
        if status == .undetermined {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
        return status == .granted
    }
    
    /// Request photo library access. Call this when user tries to access photo features.
    func requestPhotoLibraryPermissionIfNeeded() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            await updatePhotoLibraryStatus()
            return newStatus == .authorized
        }
        return status == .authorized
    }
    
    /// Request permission for a specific type
    func requestPermission(_ type: PermissionType) async {
        switch type {
        case .music:
            _ = await requestMusicPermissionIfNeeded()
        case .location:
            requestLocationPermissionIfNeeded()
        case .notifications:
            _ = await requestNotificationPermissionIfNeeded()
        case .microphone:
            _ = await requestMicrophonePermissionIfNeeded()
        case .photoLibrary:
            _ = await requestPhotoLibraryPermissionIfNeeded()
        case .backgroundRefresh:
            // Background refresh permission is not managed by this manager
            break
        case .siri:
            // Siri permission is not managed by this manager
            break
        case .bluetooth:
            // Bluetooth permission is not managed by this manager
            break
        case .localNetwork:
            // Local network permission is not managed by this manager
            break
        }
        updateAllPermissionStatuses()
    }
    
    // MARK: - CLLocationManagerDelegate
    
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            permissionStatuses[.location] = convertCLAuthorizationStatus(manager.authorizationStatus)
        }
    }
    
    // MARK: - CBCentralManagerDelegate
    
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            permissionStatuses[.bluetooth] = convertCBManagerState(central.state)
        }
    }
    
    // MARK: - Helper Functions
    
    private func convertMPMediaLibraryAuthorizationStatus(_ status: MPMediaLibraryAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
    
    private func convertCLAuthorizationStatus(_ status: CLAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorizedWhenInUse, .authorizedAlways: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
    
    private func convertUNAuthorizationStatus(_ status: UNAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized, .provisional, .ephemeral: return .granted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }
    
    private func convertAVPermission(_ status: AVAudioSession.RecordPermission) -> PermissionStatus {
        switch status {
        case .undetermined: return .notDetermined
        case .granted: return .granted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }
    
    private func convertINAuthorizationStatus(_ status: Int) -> PermissionStatus {
        // Since we're not actively managing Siri permissions, we'll return notDetermined
        return .notDetermined
    }
    
    private func convertUIBackgroundRefreshStatus(_ status: UIBackgroundRefreshStatus) -> PermissionStatus {
        switch status {
        case .available: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
    
    private func convertCBManagerState(_ state: CBManagerState) -> PermissionStatus {
        switch state {
        case .unknown, .resetting:
            return .notDetermined
        case .unsupported, .unauthorized:
            return .denied
        case .poweredOff:
            return .restricted
        case .poweredOn:
            return .granted
        @unknown default:
            return .denied
        }
    }
    
    private func convertPHAuthorizationStatus(_ status: PHAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized, .limited: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
    
    /// Opens the app's settings page
    func openSettings() {
        guard let settingsUrl = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(settingsUrl)
    }
    
    private func loadPermissions(userId: String) {
        db.collection("userPermissions").document(userId).getDocument { [weak self] snapshot, error in
            guard let self = self,
                  let data = snapshot?.data(),
                  let permissions = UserPermissions.fromDictionary(data) else {
                // If no permissions exist, create default ones
                self?.createDefaultPermissions(userId: userId)
                return
            }
            
            // Update local permissions based on stored values
            self.musicPermission = permissions.musicAccess ? .granted : .denied
            self.locationPermission = permissions.locationAccess ? .granted : .denied
            self.notificationPermission = permissions.notificationsAccess ? .granted : .denied
        }
    }
    
    private func createDefaultPermissions(userId: String) {
        let defaultPermissions = UserPermissions(userId: userId)
        db.collection("userPermissions").document(userId).setData(defaultPermissions.toDictionary())
    }
    
    func updatePermission(_ permission: PermissionType, status: PermissionStatus) {
        guard let userId = currentUserId else { return }
        
        let permissionsRef = db.collection("userPermissions").document(userId)
        
        switch permission {
        case .music:
            musicPermission = status
            permissionsRef.updateData(["musicAccess": status == .granted])
        case .location:
            locationPermission = status
            permissionsRef.updateData(["locationAccess": status == .granted])
        case .notifications:
            notificationPermission = status
            permissionsRef.updateData(["notificationsAccess": status == .granted])
        case .microphone:
            print("Microphone permission updated to: \(status)")
//            permissionsRef.updateData(["microphoneAccess": status == .granted])
        case .backgroundRefresh:
            print("Background refresh permission updated to: \(status)")
//            permissionsRef.updateData(["backgroundRefreshAccess": status == .granted])
        case .siri:
            print("Siri permission updated to: \(status)")
//            permissionsRef.updateData(["siriAccess": status == .granted])
        case .bluetooth:
            print("Bluetooth permission updated to: \(status)")
//            permissionsRef.updateData(["bluetoothAccess": status == .granted])
        case .localNetwork:
            print("Local network permission updated to: \(status)")
//            permissionsRef.updateData(["localNetworkAccess": status == .granted])
        case .photoLibrary:
            print("Photo library permission updated to: \(status)")
//            permissionsRef.updateData(["photoLibraryAccess": status == .granted])
        }
        
        // Update lastUpdated timestamp
        permissionsRef.updateData(["lastUpdated": Timestamp(date: Date())])
    }
    
    func checkLocationPermission() async -> PermissionStatus {
        let status = locationManager.authorizationStatus
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            return .granted
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    func checkMediaLibraryPermission() async -> PermissionStatus {
        let status = MPMediaLibrary.authorizationStatus()
        switch status {
        case .authorized:
            return .granted
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    func checkNotificationPermission() async -> PermissionStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized:
            return .granted
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        case .provisional:
            return .limited
        case .ephemeral:
            return .limited
        @unknown default:
            return .notDetermined
        }
    }

    func checkCameraPermission() async -> PermissionStatus {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return .granted
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }
} 
