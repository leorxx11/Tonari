import SwiftUI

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

/// `24 首 · 字幕 24`, `12 张图片`.
func fileSummary(_ counts: [String: Int]) -> String {
    let parts: [(String, (Int) -> String)] = [
        ("audio", { "\($0) 首" }), ("subtitle", { "字幕 \($0)" }), ("image", { "\($0) 张图片" }),
        ("text", { "\($0) 个文本" }), ("document", { "\($0) 个文档" }), ("video", { "\($0) 个视频" }),
        ("other", { "\($0) 个其他文件" }),
    ]
    return parts.compactMap { kind, text in counts[kind].map(text) }.joined(separator: " · ")
}
