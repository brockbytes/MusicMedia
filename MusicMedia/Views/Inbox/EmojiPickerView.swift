import SwiftUI

/// Every emoji, grouped and searchable. Opened by the + in the hold menu.
struct EmojiPickerView: View {
    let selectedEmoji: String?
    let onSelect: (String) -> Void
    
    @Environment(\.dismiss) private var dismiss
    @AppStorage("recentReactionEmojis") private var storedRecents = ""
    @State private var searchText = ""
    
    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 4)]
    
    private var recents: [String] {
        storedRecents.split(separator: " ").map(String.init)
    }
    
    private var searchResults: [String] {
        let words = searchText.lowercased().split(separator: " ")
        return EmojiCatalog.sections.flatMap(\.emojis)
            .filter { emoji in words.allSatisfy { emoji.name.contains($0) } }
            .map(\.character)
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 4) {
                    if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        grid(searchResults)
                    } else {
                        if !recents.isEmpty {
                            Section { grid(recents) } header: { header("Recent") }
                        }
                        ForEach(EmojiCatalog.sections) { section in
                            Section {
                                grid(section.emojis.map(\.character))
                            } header: {
                                header(section.title)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .overlay {
                if !searchText.isEmpty, searchResults.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search emojis"
            )
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
    
    private func header(_ title: String) -> some View {
        Text(title)
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
    }
    
    private func grid(_ emojis: [String]) -> some View {
        ForEach(emojis, id: \.self) { emoji in
            Button {
                storedRecents = ([emoji] + recents.filter { $0 != emoji }).prefix(14).joined(separator: " ")
                onSelect(emoji)
                dismiss()
            } label: {
                Text(emoji)
                    .font(.system(size: 32))
                    .frame(width: 44, height: 44)
                    .background(
                        emoji == selectedEmoji ? Color.primary.opacity(0.15) : .clear,
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
        }
    }
}

/// Built from the emoji data in the Swift standard library.
enum EmojiCatalog {
    struct Emoji {
        let character: String
        let name: String
    }
    
    struct Section: Identifiable {
        let title: String
        let emojis: [Emoji]
        var id: String { title }
    }
    
    static let sections: [Section] = {
        let groups: [(String, [ClosedRange<UInt32>])] = [
            ("Smileys", [0x1F600...0x1F644, 0x1F910...0x1F917, 0x1F920...0x1F92F, 0x1F970...0x1F97A,
                         0x1F9D0...0x1F9D0, 0x1FAE0...0x1FAEF, 0x2639...0x263A, 0x1F479...0x1F47B,
                         0x1F47D...0x1F480, 0x1F4A9...0x1F4A9]),
            ("Hearts & Feelings", [0x2763...0x2764, 0x1F493...0x1F49F, 0x1F48B...0x1F48C, 0x1F5A4...0x1F5A4,
                                   0x1F90D...0x1F90E, 0x1F9E1...0x1F9E1, 0x1FA75...0x1FA77, 0x1F4A2...0x1F4A8,
                                   0x1F4AB...0x1F4AF, 0x1F525...0x1F525]),
            ("Music", [0x1F3A4...0x1F3A4, 0x1F3A7...0x1F3A7, 0x1F3B5...0x1F3BC, 0x1F941...0x1F941,
                       0x1FA95...0x1FA98, 0x1F4FB...0x1F4FB, 0x1F483...0x1F483, 0x1F57A...0x1F57A]),
            ("People", [0x1F440...0x1F487, 0x1F574...0x1F575, 0x1F590...0x1F596, 0x1F645...0x1F64F,
                        0x1F90C...0x1F90F, 0x1F918...0x1F91F, 0x1F930...0x1F93E, 0x1F9B5...0x1F9BB,
                        0x1F9CD...0x1F9DF, 0x1FAC0...0x1FAC5, 0x1FAF0...0x1FAFF, 0x261D...0x261D,
                        0x270A...0x270D, 0x1F4AA...0x1F4AA, 0x1F3C2...0x1F3C4, 0x1F3CA...0x1F3CC]),
            ("Animals & Nature", [0x1F400...0x1F43F, 0x1F980...0x1F9AE, 0x1F300...0x1F32C, 0x1F331...0x1F343,
                                  0x1F490...0x1F490, 0x1F577...0x1F578, 0x1FAB0...0x1FABF, 0x2600...0x2604,
                                  0x26C4...0x26C8, 0x2744...0x2744]),
            ("Food & Drink", [0x1F32D...0x1F330, 0x1F344...0x1F37F, 0x1F950...0x1F96F, 0x1F9C0...0x1F9CB,
                              0x1FAD0...0x1FADF, 0x2615...0x2615]),
            ("Activities", [0x1F380...0x1F3D3, 0x1F3F8...0x1F3FA, 0x1F93F...0x1F94F, 0x26BD...0x26BE]),
            ("Travel & Places", [0x1F680...0x1F6FF, 0x1F3D4...0x1F3F0, 0x1F5FA...0x1F5FF, 0x2708...0x2708,
                                 0x26EA...0x26FD]),
            ("Objects", [0x1F451...0x1F4FF, 0x1F507...0x1F5FF, 0x1F9E0...0x1F9FF, 0x1FA70...0x1FAAF,
                         0x231A...0x231B, 0x260E...0x260E, 0x2702...0x2712]),
            ("Symbols", [0x203C...0x3299, 0x1F000...0x1FAFF])
        ]
        
        var used = Set<UInt32>()
        var result = groups.map { title, ranges in
            Section(title: title, emojis: ranges.joined().compactMap { value in
                guard !used.contains(value), let emoji = emoji(for: value) else { return nil }
                used.insert(value)
                return emoji
            })
        }
        result.append(Section(title: "Flags", emojis: flags))
        return result
    }()
    
    private static func emoji(for value: UInt32) -> Emoji? {
        guard let scalar = Unicode.Scalar(value),
              scalar.properties.isEmoji,
              !scalar.properties.isEmojiModifier,
              // Halves of flags, which mean nothing alone.
              !(0x1F1E6...0x1F1FF).contains(value) else { return nil }
        let suffix = scalar.properties.isEmojiPresentation ? "" : "\u{FE0F}"
        return Emoji(
            character: String(Character(scalar)) + suffix,
            name: (scalar.properties.name ?? "").lowercased()
        )
    }
    
    private static var flags: [Emoji] {
        Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy { $0.isASCII && $0.isLetter } }
            .compactMap { code in
                let scalars = code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }
                guard scalars.count == 2 else { return nil }
                let country = Locale.current.localizedString(forRegionCode: code) ?? code
                return Emoji(
                    character: String(String.UnicodeScalarView(scalars)),
                    name: "flag \(country.lowercased())"
                )
            }
            .sorted { $0.name < $1.name }
    }
}
