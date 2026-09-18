import Foundation

/// Shared time geometry for overlaps. Only crowded groups scroll horizontally;
/// their cards retain their time positions instead of becoming an agenda list.
/// Completed cards are history; free spans never reserve time.
struct DayTimelineLayout {
    struct Card: Identifiable {
        let id: String
        let item: Occurrence?
        let interval: FreeGap
        var lane: Int = 0
        var lanes: Int = 1
        var group: Int = 0
    }
    struct Span {
        let start: Int
        let end: Int
        let top: Double
        let height: Double
    }
    struct OverflowGroup: Identifiable {
        let id: Int
        let cards: [Card]
        let interval: FreeGap
        let spans: [Span]
        var height: Double { (spans.last?.top ?? 0) + (spans.last?.height ?? 0) }
        var lanes: Int { cards.first?.lanes ?? 1 }

        func y(_ minute: Int) -> Double {
            guard minute < interval.end else { return height }
            guard let span = spans.first(where: { $0.start <= minute && minute < $0.end }) else { return 0 }
            return span.top + Double(minute - span.start) / Double(span.end - span.start) * span.height
        }
    }
    let cards: [Card]
    let gaps: [FreeGap]
    let overflowGroups: [OverflowGroup]
    let spans: [Span]
    let height: Double
    var maxLanes: Int { cards.map(\.lanes).max() ?? 1 }
    var alignedCards: [Card] { cards.filter { card in !overflowGroups.contains { $0.id == card.group } } }

    init(items: [Occurrence], day: String, minimumHeight: Double = 64, laneLimit: Int = 2) {
        let timed = items.compactMap { item -> Card? in
            DaySchedule.timedInterval(item, day: day).map { Card(id: item.id, item: item, interval: $0) }
        }
        let free = DaySchedule.gaps(items, day: day)
        let besideHistory = free.filter { gap in
            timed.contains { $0.item?.isComplete == true && $0.interval.start < gap.end && $0.interval.end > gap.start }
        }
        gaps = free.filter { !besideHistory.contains($0) }
        var blocks = timed + besideHistory.map { Card(id: "free-\($0.start)", item: nil, interval: $0) }
        blocks.sort {
            if $0.interval.start != $1.interval.start { return $0.interval.start < $1.interval.start }
            if ($0.item == nil) != ($1.item == nil) { return $0.item == nil }
            if $0.interval.end != $1.interval.end { return $0.interval.end > $1.interval.end }
            return $0.id < $1.id
        }
        var group = -1, groupEnd = -1, laneEnds: [Int] = [], members: [Int] = []
        for index in blocks.indices {
            if blocks[index].interval.start >= groupEnd {
                for member in members { blocks[member].lanes = laneEnds.count }
                group += 1; groupEnd = -1; laneEnds = []; members = []
            }
            let interval = blocks[index].interval
            let lane = laneEnds.firstIndex { $0 <= interval.start } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(interval.end) } else { laneEnds[lane] = interval.end }
            groupEnd = max(groupEnd, interval.end)
            blocks[index].lane = lane; blocks[index].group = group
            members.append(index)
        }
        for member in members { blocks[member].lanes = laneEnds.count }
        cards = blocks
        let crowded = Dictionary(grouping: blocks, by: \.group).values
            .filter { ($0.first?.lanes ?? 1) > max(1, laneLimit) }
            .map { group in
                OverflowGroup(id: group[0].group, cards: group,
                      interval: FreeGap(start: group.map(\.interval.start).min()!,
                                        end: group.map(\.interval.end).max()!),
                              spans: Self.compactSpans(group, minimumHeight: minimumHeight))
            }.sorted { $0.interval.start < $1.interval.start }
        overflowGroups = crowded

        let ticks = stride(from: 60, to: 1440, by: 60).filter { minute in
            timed.contains { $0.interval.start < minute && minute < $0.interval.end }
        }
        let boundaries = Set([0, 1440] + ticks + blocks.flatMap { [$0.interval.start, $0.interval.end] })
            .filter { minute in !crowded.contains { $0.interval.start < minute && minute < $0.interval.end } }
            .sorted()
        var top = 0.0, result: [Span] = []
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            let busy = timed.contains { $0.interval.start < end && $0.interval.end > start }
            let overflow = crowded.first { $0.interval.start == start }
            let height: Double
            if let overflow {
                height = overflow.height + 16 // Space for the local scroll indicator.
            } else {
                height = busy ? max(minimumHeight, Double(end - start) * minimumHeight / 60)
                    : max(40, minimumHeight * (laneLimit == 1 ? 1 : 0.625))
            }
            result.append(Span(start: start, end: end, top: top, height: height))
            top += height
        }
        spans = result; height = top
    }

    func y(_ minute: Int) -> Double {
        if minute >= 1440 { return height }
        guard let span = spans.first(where: { $0.start <= minute && minute < $0.end }) else { return 0 }
        if let group = overflowGroups.first(where: { $0.interval.contains(minute) }) {
            return span.top + group.y(minute)
        }
        return span.top + Double(minute - span.start) / Double(span.end - span.start) * span.height
    }

    /// Stretch only where a card needs room for its text, not at every shared
    /// boundary. Equal-time events remain aligned and ordinary half-hours don't
    /// each become a full-height row. Empty stretches alongside history compress.
    private static func compactSpans(_ cards: [Card], minimumHeight: Double) -> [Span] {
        let boundaries = Set(cards.flatMap { [$0.interval.start, $0.interval.end] }).sorted()
        guard let first = boundaries.first else { return [] }
        var positions: [Int: Double] = [first: 0]
        var result: [Span] = []
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            let top = positions[start] ?? 0
            let timed = cards.contains { $0.item != nil && $0.interval.start < end && $0.interval.end > start }
            var bottom = top + (timed ? max(4, Double(end - start) * minimumHeight / 60) : max(40, minimumHeight))
            for card in cards where card.interval.end == end {
                bottom = max(bottom, (positions[card.interval.start] ?? 0) + minimumHeight + 4)
            }
            positions[end] = bottom
            result.append(Span(start: start, end: end, top: top, height: bottom - top))
        }
        return result
    }
}
