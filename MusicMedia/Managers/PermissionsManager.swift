import Foundation
import MusicKit
import UserNotifications
import UIKit
import CoreBluetooth
import Photos

enum PermissionType: String, CaseIterable, Identifiable {
    case music = "Apple Music"
    case notifications = "Notifications"
    case bluetooth = "Bluetooth"
    case localNetwork = "Local Network"
    case photoLibrary = "Photos"
    
    var id: String { rawValue }
    
    var explanation: String {
        switch self {
        case .music:
            return "Used to access Apple Music in the app."
        case .notifications:
            return "Used to send alerts from the app."
        case .bluetooth:
            return "Used to connect with nearby devices."
        case .localNetwork:
            return "Used to find nearby devices on the same local network."
        case .photoLibrary:
            return "Used to access photos you choose in the app."
        }
    }
}

enum PermissionStatus {
    case granted
    case denied
    case notDetermined
    case restricted
    case limited
}

@MainActor
final class PermissionsManager: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var permissionStatuses: [PermissionType: PermissionStatus] = [:]
    
    private let notificationCenter = UNUserNotificationCenter.current()
    private var bluetoothManager: CBCentralManager?
    
    override init() {
        super.init()
        updateAllPermissionStatuses()
    }
    
    func updateAllPermissionStatuses() {
        permissionStatuses[.music] = convertMusicAuthorizationStatus(MusicAuthorization.currentStatus)
        permissionStatuses[.bluetooth] = convertBluetoothAuthorization(CBManager.authorization)
        permissionStatuses[.localNetwork] = .notDetermined
        permissionStatuses[.photoLibrary] = convertPHAuthorizationStatus(
            PHPhotoLibrary.authorizationStatus(for: .readWrite)
        )
        
        Task {
            await updateNotificationPermissionStatus()
        }
    }
    
    func requestMusicPermissionIfNeeded() async -> Bool {
        let status = MusicAuthorization.currentStatus
        if status == .notDetermined {
            let newStatus = await MusicAuthorization.request()
            permissionStatuses[.music] = convertMusicAuthorizationStatus(newStatus)
            return newStatus == .authorized
        }
        let mapped = convertMusicAuthorizationStatus(status)
        permissionStatuses[.music] = mapped
        return mapped == .granted
    }
    
    func requestNotificationPermissionIfNeeded() async -> Bool {
        let settings = await notificationCenter.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            do {
                let granted = try await notificationCenter.requestAuthorization(options: [.alert, .badge, .sound])
                await updateNotificationPermissionStatus()
                return granted
            } catch {
                print("Error requesting notification permission: \(error)")
                return false
            }
        }
        await updateNotificationPermissionStatus()
        return settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
    }
    
    func requestPhotoLibraryPermissionIfNeeded() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            permissionStatuses[.photoLibrary] = convertPHAuthorizationStatus(newStatus)
            return newStatus == .authorized || newStatus == .limited
        }
        let mapped = convertPHAuthorizationStatus(status)
        permissionStatuses[.photoLibrary] = mapped
        return mapped == .granted || mapped == .limited
    }
    
    func requestBluetoothPermissionIfNeeded() {
        // Creating CBCentralManager is what triggers the Bluetooth prompt.
        // Keep this lazy so launch does not ask for Bluetooth.
        if bluetoothManager == nil {
            bluetoothManager = CBCentralManager(
                delegate: self,
                queue: .main,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
        permissionStatuses[.bluetooth] = convertBluetoothAuthorization(CBManager.authorization)
    }
    
    func requestPermission(_ type: PermissionType) async {
        switch type {
        case .music:
            _ = await requestMusicPermissionIfNeeded()
        case .notifications:
            _ = await requestNotificationPermissionIfNeeded()
        case .photoLibrary:
            _ = await requestPhotoLibraryPermissionIfNeeded()
        case .bluetooth:
            requestBluetoothPermissionIfNeeded()
        case .localNetwork:
            // iOS shows the local network prompt when MultipeerConnectivity starts.
            break
        }
        updateAllPermissionStatuses()
    }
    
    func openSettings(for type: PermissionType? = nil) {
        let urlString: String
        if type == .notifications, #available(iOS 16.0, *) {
            urlString = UIApplication.openNotificationSettingsURLString
        } else {
            urlString = UIApplication.openSettingsURLString
        }
        
        guard let settingsUrl = URL(string: urlString) else { return }
        UIApplication.shared.open(settingsUrl)
    }
    
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            permissionStatuses[.bluetooth] = convertBluetoothAuthorization(CBManager.authorization)
        }
    }
    
    private func updateNotificationPermissionStatus() async {
        let settings = await notificationCenter.notificationSettings()
        permissionStatuses[.notifications] = convertUNAuthorizationStatus(settings.authorizationStatus)
    }
    
    private func convertMusicAuthorizationStatus(_ status: MusicAuthorization.Status) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
    
    private func convertUNAuthorizationStatus(_ status: UNAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .provisional, .ephemeral: return .limited
        case .denied: return .denied
        @unknown default: return .denied
        }
    }
    
    private func convertBluetoothAuthorization(_ status: CBManagerAuthorization) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .allowedAlways: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
    
    private func convertPHAuthorizationStatus(_ status: PHAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .granted
        case .limited: return .limited
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
}
