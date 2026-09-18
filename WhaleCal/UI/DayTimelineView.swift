import SwiftUI

struct DayTimelineView: View {
    @Environment(\.whaleTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: CalendarConnectionModel
    let date: Date
    let now: Date
    let onSelect: (Occurrence) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var minimumHeight = 64.0

    private var day: String { Dates.key(date) }
    private var items: [Occurrence] { model.items(on: date) }
    private var minute: Int? { DaySchedule.availability(items, day: day, now: now).minute }

    var body: some View {
        let layout = DayTimelineLayout(items: items, day: day, minimumHeight: minimumHeight,
                                       laneLimit: typeSize.isAccessibilitySize ? 1 : 2)
        VStack(alignment: .leading, spacing: 10) {
            let markers = items.filter { DaySchedule.timedInterval($0, day: day) == nil }
            if !markers.isEmpty {
                Text("Due & notes").font(.caption).foregroundStyle(theme.muted)
                ForEach(markers) { item in
                    Button { onSelect(item) } label: { EventRow(item: item, calendar: model.calendar(item.event.calendarId), now: now) }.buttonStyle(.plain)
                }
                if markers.contains(where: { !$0.isComplete && !$0.event.isDeadline && $0.event.startTime != nil && $0.event.endTime == nil }) {
                    Text("Events without end times don’t block availability.").font(.caption).foregroundStyle(theme.muted)
                }
            }
            GeometryReader { geometry in
                // The axis uses small fixed-size labels. Scaling its empty
                // gutter with Dynamic Type would steal space from event text.
                let axis = 40.0
                let available = max(1, geometry.size.width - axis)
                HStack(alignment: .top, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        ForEach(layout.spans, id: \.start) { span in
                            Text(Dates.clock(span.start)).font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.muted)
                                .offset(y: layout.y(span.start))
                        }
                        Text("24:00").font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.muted).offset(y: layout.height)
                    }.frame(width: axis, height: layout.height + 20, alignment: .topLeading)
                    timeline(layout, width: available)
                }
            }.frame(height: layout.height + 20)
            if !model.connected {
                Text("Based on the saved schedule").font(.caption).foregroundStyle(theme.warning)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("Day timeline")
    }

    private func timeline(_ layout: DayTimelineLayout, width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(layout.spans, id: \.start) { span in
                Rectangle().fill(theme.muted.opacity(0.12)).frame(height: 1).offset(y: span.top)
            }
            ForEach(layout.gaps) { gap in
                freeTime(gap, compact: true).frame(width: width, alignment: .leading).offset(y: layout.y(gap.start) + 10)
            }
            ForEach(layout.alignedCards) { card in
                let spacing = 4.0
                let laneWidth = (width - Double(card.lanes - 1) * spacing) / Double(card.lanes)
                let height = layout.y(card.interval.end) - layout.y(card.interval.start) - 6
                Group {
                    if let item = card.item {
                        eventCard(item, interval: card.interval)
                            .frame(width: laneWidth, height: height, alignment: .topLeading)
                    } else {
                        freeTime(card.interval).frame(width: laneWidth, height: height, alignment: .topLeading).padding(.top, 10)
                    }
                }.offset(x: Double(card.lane) * (laneWidth + spacing), y: layout.y(card.interval.start))
            }
            ForEach(layout.overflowGroups) { group in
                overlapLanes(group, width: width)
                    .offset(y: layout.y(group.interval.start))
            }
            if let minute {
                HStack(spacing: 4) {
                    Text("Now \(Dates.clock(minute))").font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 4).background(theme.background)
                    Rectangle().frame(height: 1)
                }.foregroundStyle(theme.accent).frame(width: width).offset(y: layout.y(minute))
                    .allowsHitTesting(false).accessibilityIdentifier("Current time")
            }
        }.frame(width: width, height: layout.height + 20, alignment: .topLeading)
    }

    private func overlapLanes(_ group: DayTimelineLayout.OverflowGroup, width: Double) -> some View {
        // Two readable lanes plus a peek of the next one; large text gets one
        // wide lane plus a peek. No page-wide horizontal scroll or frozen ruler.
        let spacing = 6.0
        let laneWidth = typeSize.isAccessibilitySize ? max(1, width - 24) : max(120, (width - 28) / 2)
        let contentWidth = Double(group.lanes) * (laneWidth + spacing) - spacing
        return ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                ForEach(group.cards) { card in
                    Group {
                        if let item = card.item {
                            eventCard(item, interval: card.interval)
                        } else {
                            freeTime(card.interval)
                        }
                    }
                    .frame(width: laneWidth,
                           height: group.y(card.interval.end) - group.y(card.interval.start) - 4,
                           alignment: .topLeading)
                    .offset(x: Double(card.lane) * (laneWidth + spacing), y: group.y(card.interval.start))
                }
            }
            .frame(width: contentWidth, height: group.height, alignment: .topLeading)
            .padding(.bottom, 12)
        }
        .frame(width: width, height: group.height + 16)
        .scrollIndicators(.visible)
        .id("\(day)-\(group.interval.start)")
        .accessibilityIdentifier("Concurrent event lanes")
        .accessibilityLabel("Concurrent events")
        .accessibilityHint("Swipe horizontally for more events. Each card includes its start and end time.")
    }

    private func eventCard(_ item: Occurrence, interval: FreeGap) -> some View {
        let color = item.isComplete ? theme.muted : Color(hex: model.calendar(item.event.calendarId)?.color ?? "#1d9bf0")
        let active = !item.isComplete && (minute.map { interval.contains($0) } ?? false)
        return Button { onSelect(item) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text((item.isComplete ? "✓ " : "") + item.event.title)
                    .font(.system(.footnote, design: .default, weight: .medium))
                    .strikethrough(item.isComplete).foregroundStyle(item.isComplete ? theme.muted : theme.text)
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text("\(Dates.clock(interval.start))–\(Dates.clock(interval.end))")
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(color)
                        .lineLimit(1).layoutPriority(1)
                    if active {
                        Circle().fill(theme.accent).frame(width: 4, height: 4).accessibilityLabel("Now")
                    }
                }
                Spacer(minLength: 0)
            }.padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(color.opacity(item.isComplete ? 0.025 : 0.05), in: RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(color.opacity(0.7)).frame(width: 2) }
                .contentShape(Rectangle()).clipped()
        }.buttonStyle(.plain)
            .accessibilityLabel("\(item.event.title), \(Dates.clock(interval.start)) to \(Dates.clock(interval.end)), \(model.calendar(item.event.calendarId)?.name ?? "Calendar")\(item.isComplete ? ", completed history; does not reserve time" : "")\(active ? ", happening now" : "")")
            .accessibilityIdentifier("Timeline event \(item.id)")
    }

    private func freeTime(_ gap: FreeGap, compact: Bool = false) -> some View {
        let current = minute.map { gap.contains($0) } ?? false
        return ViewThatFits(in: .horizontal) {
            if compact && !typeSize.isAccessibilitySize {
                HStack(spacing: 6) {
                    Text("Free \(Dates.clock(gap.start))–\(Dates.clock(gap.end))")
                    Spacer(minLength: 4)
                    Text(current ? "\(Dates.duration(gap.end - (minute ?? gap.start))) left" : Dates.duration(gap.duration))
                }.font(.system(.caption2, design: .monospaced))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Free \(Dates.clock(gap.start))–\(Dates.clock(gap.end))").font(.system(.caption2, design: .monospaced))
                Text(current ? "\(Dates.duration(gap.end - (minute ?? gap.start))) left" : Dates.duration(gap.duration)).font(.caption2)
            }
        }.foregroundStyle(theme.green).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine).accessibilityIdentifier(current ? "Current free time" : "Free time block")
    }
}
