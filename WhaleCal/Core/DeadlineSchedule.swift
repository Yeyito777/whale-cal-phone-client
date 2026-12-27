import Foundation

enum DeadlineSchedule {
    static func targets(_ displayed: [Occurrence], selected: Set<String>, completed: Bool) -> [Occurrence] {
        displayed.filter { selected.contains($0.id) && $0.isComplete != completed }
    }
    private static func scheduledStart(_ base: Date, rule: RecurrenceRule, index: Int) -> Date {
        let amount = max(1, rule.interval) * index
        switch rule.frequency {
        case "daily": return Dates.add(amount, to: base)
        case "weekly": return Dates.add(amount * 7, to: base)
        case "monthly": return Dates.add(amount, .month, to: base)
        case "yearly": return Dates.add(amount, .year, to: base)
        default: return base
        }
    }

    /// Evaluate replacements independently. A date outside the window or even
    /// beyond the checklist horizon can move into it, including before the series.
    private static func replacements(_ series: CalEvent) -> [Occurrence] {
        guard let rule = series.recurrence, let exceptions = series.exceptions else { return [] }
        let base = Dates.date(series.startDate, time: "12:00")
        let duration = Dates.calendar.dateComponents([.day], from: base, to: Dates.date(series.endDate, time: "12:00")).day ?? 0
        return exceptions.compactMap { original, patch in
            guard let patch, original >= series.startDate, original <= (rule.until ?? "9999-12-31") else { return nil }
            let date = Dates.date(original, time: "12:00")
            let periods: Int
            switch rule.frequency {
            case "daily", "weekly":
                let days = Dates.calendar.dateComponents([.day], from: base, to: date).day ?? 0
                periods = rule.frequency == "weekly" ? days / 7 : days
            case "monthly", "yearly":
                // Count calendar periods, not full months between clamped dates.
                let years = Dates.calendar.component(.year, from: date) - Dates.calendar.component(.year, from: base)
                periods = rule.frequency == "yearly" ? years : years * 12 + Dates.calendar.component(.month, from: date) - Dates.calendar.component(.month, from: base)
            default: return nil
            }
            let index = periods / max(1, rule.interval)
            guard index >= 0, index < (rule.count ?? 100_000),
                  Dates.key(scheduledStart(base, rule: rule, index: index)) == original else { return nil }

            var event = series
            event.exceptions = nil
            event.kind = patch["kind"] ?? series.kind
            event.calendarId = patch["calendarId", default: nil] ?? series.calendarId
            event.title = patch["title", default: nil] ?? series.title
            event.startDate = patch["startDate", default: nil] ?? original
            event.endDate = patch["endDate", default: nil] ?? Dates.key(Dates.add(duration, to: date))
            event.startTime = patch["startTime"] ?? series.startTime
            event.endTime = patch["endTime"] ?? series.endTime
            event.location = patch["location"] ?? series.location
            event.notes = patch["notes"] ?? series.notes
            return Occurrence(id: index == 0 ? event.id : "\(event.id)@\(original)", event: event,
                              startDate: event.startDate, endDate: event.endDate, occurrenceIndex: index, occurrenceDate: original)
        }
    }

    /// Calendar arithmetic is anchored to the original date, matching cald's
    /// month-end clamping and per-occurrence IDs/completion semantics.
    static func expand(_ events: [CalEvent], from: String, through: String) -> [Occurrence] {
        var result: [Occurrence] = []
        for series in events {
            result += replacements(series).filter { $0.startDate <= through && $0.endDate >= from }
            // The snapshot already stores the full series. Avoid copying the
            // entire exception table into every cached occurrence.
            var event = series
            event.exceptions = nil
            let base = Dates.date(event.startDate, time: "12:00")
            let duration = max(0, Dates.calendar.dateComponents([.day], from: base, to: Dates.date(event.endDate, time: "12:00")).day ?? 0)
            let count = event.recurrence.map { min(max(0, $0.count ?? 100_000), 100_000) } ?? 1
            for index in 0..<count {
                let date = event.recurrence.map { scheduledStart(base, rule: $0, index: index) } ?? base
                let start = Dates.key(date)
                if start > through || event.recurrence?.until.map({ start > $0 }) == true { break }
                if series.exceptions?.keys.contains(start) == true { continue }
                let end = Dates.key(Dates.add(duration, to: date))
                if end >= from {
                    result.append(Occurrence(id: index == 0 ? event.id : "\(event.id)@\(start)", event: event, startDate: start, endDate: end, occurrenceIndex: index))
                }
            }
        }
        return result
    }

    static func all(_ events: [CalEvent], now: Date = Date()) -> [Occurrence] {
        let horizon = Dates.key(Dates.add(12, .month, to: now))
        return events.flatMap { event -> [Occurrence] in
            if !event.isDeadline {
                return replacements(event).filter { $0.event.isDeadline && $0.startDate <= horizon }
            }
            return expand([event], from: "0001-01-01", through: event.recurrence == nil ? event.endDate : horizon)
                .filter { $0.event.isDeadline }
        }.sorted {
            if $0.isComplete != $1.isComplete { return !$0.isComplete }
            let a = due($0), b = due($1)
            if a != b { return a < b }
            if $0.event.title != $1.event.title { return $0.event.title < $1.event.title }
            return $0.id < $1.id
        }
    }
    static func due(_ item: Occurrence) -> Date {
        item.event.startTime.map { Dates.date(item.startDate, time: $0) } ?? Dates.add(1, to: Dates.date(item.startDate))
    }
    static func section(_ item: Occurrence, now: Date) -> String {
        if item.isComplete { return "Completed" }
        if item.isOverdue(at: now) { return "Overdue" }
        let today = Dates.key(now)
        if item.startDate == today { return "Today" }
        if item.startDate == Dates.key(Dates.add(1, to: now)) { return "Tomorrow" }
        if item.startDate < Dates.key(Dates.add(7, to: now)) { return "Next seven days" }
        return Dates.date(item.startDate).formatted(.dateTime.month(.wide).year())
    }
    static func dueLabel(_ item: Occurrence, now: Date) -> String {
        if item.startDate == Dates.key(now) { return "Today" }
        if item.startDate == Dates.key(Dates.add(1, to: now)) { return "Tomorrow" }
        let date = Dates.date(item.startDate)
        return date.formatted(item.startDate.prefix(4) == Dates.key(now).prefix(4) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
}
