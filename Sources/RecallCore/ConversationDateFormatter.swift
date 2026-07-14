import Foundation

public enum ConversationDateFormatter {
    public static func date(from value: String?) -> Date? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty
        else { return nil }

        if let seconds = TimeInterval(value) {
            return Date(timeIntervalSince1970: seconds)
        }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    public static func relativeDescription(
        for value: String?,
        relativeTo referenceDate: Date = Date(),
        locale: Locale = .current
    ) -> String? {
        guard let date = date(from: value) else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(for: date, relativeTo: referenceDate)
    }

    public static func absoluteDescription(
        for value: String?,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        guard let date = date(from: value) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
