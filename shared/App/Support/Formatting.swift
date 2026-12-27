import Foundation

enum Formatting {
    /// `2023-09-10`. Release dates are stored at local midnight, so the
    /// day is read in the local zone, not ISO 8601's default UTC.
    static func date(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))
    }

    /// `2021/02/18` as FANZA writes dates, in `timeZone`.
    static func slashDate(_ date: Date, in timeZone: TimeZone = .current) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)/\(month: .twoDigits)/\(day: .twoDigits)",
            timeZone: timeZone, calendar: Calendar(identifier: .gregorian)
        ))
    }

    /// `12,345`
    static func count(_ n: Int) -> String {
        n.formatted(.number.grouping(.automatic))
    }

    /// `01:23:45`
    static func clock(ms: Int) -> String {
        let seconds = ms / 1000
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    /// `3:05` or `1:02:03`
    static func trackTime(ms: Int) -> String {
        Duration.milliseconds(ms).formatted(.time(pattern: ms >= 3_600_000 ? .hourMinuteSecond : .minuteSecond))
    }

    /// `2.5h` / `45m` for card footers.
    static func hours(ms: Int) -> String {
        let minutes = ms / 60_000
        return minutes >= 60 ? String(format: "%.1fh", Double(minutes) / 60) : "\(minutes)m"
    }

    /// `45 分钟` / `3 小时` / `3 小时 12 分`, as the stats pages word it.
    static func listening(ms: Int) -> String {
        let minutes = ms / 60_000
        guard minutes >= 60 else { return "\(minutes) 分钟" }
        return minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(minutes % 60) 分"
    }

    /// `+0.3 秒`, how far a subtitle is shifted.
    static func offset(ms: Int) -> String {
        ms == 0 ? "0 秒" : String(format: "%+.1f 秒", Double(ms) / 1000)
    }

    static func bytes(_ n: Int) -> String {
        Int64(n).formatted(.byteCount(style: .file))
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
