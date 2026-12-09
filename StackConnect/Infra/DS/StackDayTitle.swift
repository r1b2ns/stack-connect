import Foundation

/// The header of one day in a list grouped by day, newest first: "Today",
/// "Yesterday", else the date ("Monday, December 7"). Shared by Today's All
/// activity and code navigation's commits.
enum StackDayTitle {

    static func title(_ day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) {
            return String(localized: "today.allActivity.day.today", defaultValue: "Today",
                          comment: "A list grouped by day (All activity, commits): header of today's items.")
        }
        if calendar.isDateInYesterday(day) {
            return String(localized: "today.allActivity.day.yesterday", defaultValue: "Yesterday",
                          comment: "A list grouped by day (All activity, commits): header of yesterday's items.")
        }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(.app))
    }
}
