import SwiftUI

/// The files page and remote browser row: a tinted type symbol (or a cloud
/// service's own app icon), the name and a detail line, with an optional
/// trailing accessory.
struct FileRow<Accessory: View>: View {
    enum Icon {
        case symbol(String, Color)
        /// An asset catalog image, drawn as an app icon.
        case logo(String)
    }

    let icon: Icon
    let title: String
    let detail: String
    let accessory: Accessory

    init(icon: String, tint: Color, title: String, detail: String, @ViewBuilder accessory: () -> Accessory) {
        self.init(icon: .symbol(icon, tint), title: title, detail: detail, accessory: accessory)
    }

    init(logo: String, title: String, detail: String, @ViewBuilder accessory: () -> Accessory) {
        self.init(icon: .logo(logo), title: title, detail: detail, accessory: accessory)
    }

    private init(icon: Icon, title: String, detail: String, @ViewBuilder accessory: () -> Accessory) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 12) {
            switch icon {
            case .symbol(let name, let tint):
                Image(systemName: name)
                    .font(.body)
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.12), in: .rect(cornerRadius: 8))
            case .logo(let name):
                ServiceLogo(name: name, size: 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline).lineLimit(3)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            accessory
        }
    }
}

/// A cloud service's own app icon from the asset catalog. The icons are
/// white-backed, so a hairline keeps their shape on a white row.
struct ServiceLogo: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(name)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.235))
            .overlay(RoundedRectangle(cornerRadius: size * 0.235).strokeBorder(.separator, lineWidth: 0.5))
    }
}

extension FileRow where Accessory == EmptyView {
    init(icon: String, tint: Color, title: String, detail: String) {
        self.init(icon: icon, tint: tint, title: title, detail: detail) { EmptyView() }
    }
}

/// Symbol and color per file kind (`audio`, `subtitle`, ... or `folder`).
func fileIcon(_ kind: String) -> (String, Color) {
    switch kind {
    case "folder": ("folder.fill", .blue)
    case "audio": ("music.note", .pink)
    case "image": ("photo", .green)
    case "subtitle": ("captions.bubble", .cyan)
    case "text": ("doc.text", .orange)
    case "document": ("doc.richtext", .red)
    case "video": ("film", .purple)
    default: ("doc", .gray)
    }
}
