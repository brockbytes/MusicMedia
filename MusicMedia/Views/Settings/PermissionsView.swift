import SwiftUI

struct PermissionsView: View {
    @EnvironmentObject var permissionsManager: PermissionsManager
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        List {
            Section {
                ForEach(PermissionType.allCases) { permission in
                    PermissionRow(type: permission)
                }
            } footer: {
                Text("Tap a permission to allow it. After that, tapping it opens MusicMedia in iPhone Settings so you can turn it on or off.")
            }
        }
        .navigationTitle("Permissions")
        .task {
            permissionsManager.updateAllPermissionStatuses()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                permissionsManager.updateAllPermissionStatuses()
            }
        }
    }
}

struct PermissionRow: View {
    @EnvironmentObject var permissionsManager: PermissionsManager
    let type: PermissionType
    
    var body: some View {
        Button(action: handleTap) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(type.rawValue)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(type.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer(minLength: 8)
                
                Text(statusLabel)
                    .font(.subheadline)
                    .foregroundStyle(statusColor)
                
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
    
    private func handleTap() {
        switch status {
        case .notDetermined where type != .localNetwork:
            Task {
                await permissionsManager.requestPermission(type)
            }
        default:
            permissionsManager.openSettings(for: type)
        }
    }
    
    private var status: PermissionStatus {
        permissionsManager.permissionStatuses[type] ?? .notDetermined
    }
    
    private var statusLabel: String {
        if type == .localNetwork {
            return "Manage"
        }
        
        switch status {
        case .notDetermined:
            return "Allow"
        case .granted:
            return "On"
        case .limited:
            return "Limited"
        case .denied:
            return "Off"
        case .restricted:
            return "Restricted"
        }
    }
    
    private var statusColor: Color {
        if type == .localNetwork {
            return .secondary
        }
        
        switch status {
        case .granted, .limited:
            return .green
        case .denied, .restricted:
            return .red
        case .notDetermined:
            return .accentColor
        }
    }
}

#Preview {
    NavigationStack {
        PermissionsView()
            .environmentObject(PermissionsManager())
    }
}
