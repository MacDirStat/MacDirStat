import AppKit
import SwiftUI

enum DockIcon: String, CaseIterable, Identifiable {
    case classic = "Classic", midnight = "Midnight", retro = "Retro"
    var id: String { rawValue }
    var image: NSImage? {
        Bundle.main.url(forResource: rawValue, withExtension: "icns").flatMap { NSImage(contentsOf: $0) }
    }
}

/// All three icons are included and free. Preserve the previous selection
/// key and leave any legacy supporter records alone.
@MainActor final class IconAppearance: ObservableObject {
    static let shared = IconAppearance()
    private let defaults = UserDefaults.standard
    @Published private(set) var selected = DockIcon(rawValue: UserDefaults.standard.string(forKey: "supporter.icon") ?? "") ?? .classic

    func restore() {
        if let image = selected.image { NSApp.applicationIconImage = image }
    }
    func select(_ icon: DockIcon) {
        guard icon.image != nil else { return }
        selected = icon
        defaults.set(icon.rawValue, forKey: "supporter.icon")
        restore()
    }
}

@MainActor struct MacDirStatSettings: View {
    @ObservedObject private var state = IconAppearance.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Application icon").font(.headline)
                HStack(spacing: 18) {
                    ForEach(DockIcon.allCases) { icon in
                        Button {
                            state.select(icon)
                        } label: {
                            VStack(spacing: 8) {
                                if let image = icon.image {
                                    Image(nsImage: image).resizable().interpolation(.high)
                                        .frame(width: 72, height: 72).accessibilityHidden(true)
                                }
                                Text(icon.rawValue)
                                Image(systemName: state.selected == icon ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(state.selected == icon ? Color.accentColor : Color.secondary)
                            }
                            .frame(width: 114, height: 120)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(icon.image == nil)
                        .accessibilityLabel(icon.rawValue + (state.selected == icon ? ", selected" : ""))
                    }
                }
                Text("Choose the icon shown in the Dock while MacDirStat is running.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Full Disk Access").font(.headline)
                    Spacer()
                    Text("Optional").font(.caption).foregroundStyle(.secondary)
                }
                Text("MacDirStat can scan folders you choose without Full Disk Access. Enable it only if you want startup-disk scans to include protected locations that macOS otherwise keeps private.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("To enable it, open System Settings → Privacy & Security → Full Disk Access and turn on MacDirStat. Quit and reopen the app afterwards.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("macOS does not provide a supported way for MacDirStat to check this permission automatically.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open System Settings…") { FullDiskAccess.openSettings() }
                    .padding(.top, 2)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}
