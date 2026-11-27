import SwiftUI
import EventKit
import Foundation
import AppKit

@MainActor final class AgendaModel: ObservableObject {
    @Published var events: [EKEvent] = []
    @Published var day = Date()
    @Published var connected = false
    @Published var message = "Connect to see upcoming events."
    private let store = EKEventStore()
    var lookAheadDays = 1
    func connect() {
        Task {
            do { connected = try await store.requestFullAccessToEvents(); refresh() }
            catch { message = "Calendar access was not granted." }
        }
    }
    func select(_ date: Date) { day = date; refresh() }
    func refresh() {
        connected = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard connected else { return }
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: lookAheadDays, to: start)!
        events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.endDate > Date() || !Calendar.current.isDateInToday(day) }
            .sorted { $0.startDate < $1.startDate }
    }
}

struct AgendaView: View {
    var compact = false
    @StateObject private var agenda = AgendaModel()
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            Label("AGENDA", systemImage: "calendar").font(.system(size: 10, weight: .bold)).foregroundStyle(.mint)
            if !compact { HStack(spacing: 4) {
                ForEach(0..<7) { offset in
                    let date = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
                    Button { agenda.select(date) } label: {
                        VStack(spacing: 4) {
                            Text(date, format: .dateTime.weekday(.narrow)).font(.system(size: 9))
                            Text(date, format: .dateTime.day()).font(.system(size: 12, weight: .semibold))
                        }.frame(maxWidth: .infinity).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Calendar.current.isDate(date, inSameDayAs: agenda.day) ? Color.blue.opacity(0.4) : .clear))
                    }.buttonStyle(.plain)
                }
            }
            }
            if !agenda.connected {
                Text(compact ? "Calendar disconnected" : agenda.message).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if !compact { Button("Connect Calendar") { agenda.connect() }.buttonStyle(.bordered) }
            } else if agenda.events.isEmpty {
                Text("Nothing scheduled").font(.system(size: 14, weight: .medium))

            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(agenda.events.prefix(compact ? 1 : 5), id: \.eventIdentifier) { event in
                            HStack(alignment: .top, spacing: 8) {
                                RoundedRectangle(cornerRadius: 2).fill(.mint).frame(width: 3)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(event.title ?? "Event").font(.system(size: 12, weight: .semibold)).lineLimit(2)
                                    Text(event.startDate, format: .dateTime.hour().minute()).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                                    if let url = event.url, ["https", "http"].contains(url.scheme ?? "") {
                                        Link("Open event link", destination: url).font(.system(size: 11))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }.onAppear { agenda.refresh() }
    }
}

struct HUDCalendarView: View {
    @StateObject private var agenda = AgendaModel()
    var body: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 0) {
                Text(agenda.events.first?.startDate ?? agenda.day, format: .dateTime.month(.abbreviated)).font(.system(size: 11)).foregroundStyle(.secondary)
                Text(agenda.events.first?.startDate ?? agenda.day, format: .dateTime.day()).font(.system(size: 22, weight: .semibold)).monospacedDigit()
            }
            Capsule().fill(Color(red: 94/255, green: 92/255, blue: 230/255)).frame(width: 3, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                if !agenda.connected {
                    Button("Connect Calendar") { agenda.connect() }.buttonStyle(.plain)
                } else if let event = agenda.events.first {
                    Menu {
                        Text(event.title ?? "Event")
                        Text(eventTime(event, includeDate: true))
                        if let location = event.location, !location.isEmpty { Text(location) }
                        if let notes = event.notes, !notes.isEmpty {
                            Divider()
                            ForEach(Array(notes.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                                Text(String(line))
                            }
                        }
                        ForEach(meetingLinks(event), id: \.self) { url in
                            Button("Open " + (url.host ?? "link")) { NSWorkspace.shared.open(url) }
                        }
                    } label: {
                        Text(event.title ?? "Event").fontWeight(.semibold).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                        .accessibilityLabel("Details for " + (event.title ?? "event"))
                    Text(eventTime(event, includeDate: false))
                        .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .minimumScaleFactor(0.75)

                } else {
                    Text("No events in the next 30 days").foregroundStyle(.secondary).lineLimit(1)
                }
            }.font(.system(size: 11))
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { agenda.lookAheadDays = 30; agenda.select(Date()) }
    }
    private func eventTime(_ event: EKEvent, includeDate: Bool) -> String {
        if event.isAllDay { return "All day" }
        let time = Date.FormatStyle.dateTime.hour().minute()
        let datedTime = time.month(.abbreviated).day()
        let differentDays = !Calendar.current.isDate(event.startDate, inSameDayAs: event.endDate)
        let start = event.startDate.formatted(includeDate ? datedTime : time)
        let end = event.endDate.formatted(differentDays ? datedTime : time)
        return start + "–" + end
    }

    private func meetingLinks(_ event: EKEvent) -> [URL] {
        let text = [event.notes, event.location].compactMap { $0 }.joined(separator: "\n")
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let detected = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        var seen = Set<URL>()
        return ([event.url].compactMap { $0 } + detected).filter {
            ["https", "http"].contains($0.scheme ?? "") && seen.insert($0).inserted
        }
    }

}
