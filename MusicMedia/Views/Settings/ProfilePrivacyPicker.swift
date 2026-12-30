import SwiftUI

/// Side-by-side radio options for the three profile privacy tiers.
struct ProfilePrivacyPicker: View {
    @Binding var selection: User.ListeningPrivacy
    
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(User.ListeningPrivacy.allCases, id: \.self) { option in
                optionButton(option)
            }
        }
        // Keep all three cards as tall as the longest subtitle.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }
    
    private func optionButton(_ option: User.ListeningPrivacy) -> some View {
        let isSelected = selection == option
        return Button {
            guard !isSelected else { return }
            selection = option
        } label: {
            VStack(spacing: 6) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(option.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(option.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(option.title), \(option.subtitle)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private extension User.ListeningPrivacy {
    var title: String {
        switch self {
        case .private_: return "Private"
        case .discoverable: return "Discoverable"
        case .public_: return "Public"
        }
    }
    
    var subtitle: String {
        switch self {
        case .private_: return "friends only"
        case .discoverable: return "friends only, plus you appear in nearby"
        case .public_: return "anyone can see your profile"
        }
    }
}
