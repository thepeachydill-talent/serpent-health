//
//  EventKitManager.swift
//  serpent-health
//
//  Created by Codex.
//

import EventKit
import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class EventKitManager {
    private let eventStore = EKEventStore()

    var authorizationStatus = EKEventStore.authorizationStatus(for: .event)
    var isLoading = false
    var errorMessage: String?
    var importedSummary: String?
    var lastSyncedAt: Date?

    var hasFullAccess: Bool {
        authorizationStatus == .fullAccess
    }

    var shouldRequestAccessOnLaunch: Bool {
        authorizationStatus == .notDetermined
    }

    var statusTitle: String {
        switch authorizationStatus {
        case .fullAccess:
            return "Calendar connected"
        case .writeOnly:
            return "Calendar write-only access"
        case .denied, .restricted:
            return "Calendar access unavailable"
        case .notDetermined:
            return "Calendar access not requested"
        @unknown default:
            return "Calendar status unknown"
        }
    }

    var statusMessage: String {
        switch authorizationStatus {
        case .fullAccess:
            return "Appointments can sync to Calendar and historical calendar events can be imported into the app."
        case .writeOnly:
            return "The app can create calendar events, but it cannot read appointment history without full access."
        case .denied, .restricted:
            return "Calendar access is unavailable. Enable it in Settings to sync appointments."
        case .notDetermined:
            return "Grant full calendar access to create, read, and sync appointments."
        @unknown default:
            return "Calendar authorization could not be determined."
        }
    }

    func loadIfPossible(into modelContext: ModelContext) async {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)

        if shouldRequestAccessOnLaunch {
            await requestFullAccess(into: modelContext)
        } else if hasFullAccess {
            await refreshCalendar(into: modelContext)
        }
    }

    func requestFullAccess(into modelContext: ModelContext) async {
        isLoading = true
        errorMessage = nil

        do {
            let granted = try await requestFullAccess()
            authorizationStatus = EKEventStore.authorizationStatus(for: .event)

            if granted {
                await refreshCalendar(into: modelContext)
            }
        } catch {
            authorizationStatus = EKEventStore.authorizationStatus(for: .event)
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    func refreshCalendar(into modelContext: ModelContext) async {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)

        guard hasFullAccess else {
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            let startDate = Calendar.current.date(byAdding: .month, value: -6, to: .now) ?? .now
            let endDate = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
            guard let primaryCalendar = eventStore.defaultCalendarForNewEvents else {
                throw EventKitError.noWritableCalendar
            }

            let predicate = eventStore.predicateForEvents(
                withStart: startDate,
                end: endDate,
                calendars: [primaryCalendar]
            )
            let events = eventStore.events(matching: predicate).sorted { $0.startDate < $1.startDate }

            let imported = try sync(events: events, into: modelContext)
            importedSummary = "\(imported.upcoming) upcoming appointments, \(imported.history) history records synced from \(primaryCalendar.title)"
            lastSyncedAt = .now
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    func createOrUpdateEvent(for appointment: AppointmentEntry, in modelContext: ModelContext) async {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)

        if !hasFullAccess {
            await requestFullAccess(into: modelContext)
        }

        guard hasFullAccess else {
            appointment.syncState = .failed
            return
        }

        do {
            let event = existingEvent(for: appointment) ?? EKEvent(eventStore: eventStore)
            event.title = appointment.title
            event.startDate = appointment.scheduledFor
            event.endDate = appointment.scheduledFor.addingTimeInterval(60 * 60)
            event.location = appointment.location
            event.notes = appointmentNotes(for: appointment)
            event.calendar = event.calendar ?? eventStore.defaultCalendarForNewEvents

            guard event.calendar != nil else {
                throw EventKitError.noWritableCalendar
            }

            try eventStore.save(event, span: .thisEvent)

            appointment.calendarEventIdentifier = event.eventIdentifier
            appointment.calendarTitle = event.calendar.title
            appointment.source = "Calendar"
            appointment.syncState = .synced
            try modelContext.save()

            if appointment.scheduledFor < .now {
                try upsertHistory(from: event, into: modelContext)
            }

            lastSyncedAt = .now
        } catch {
            appointment.syncState = .failed
            errorMessage = error.localizedDescription
            try? modelContext.save()
        }
    }

    private func requestFullAccess() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            eventStore.requestFullAccessToEvents { granted, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    private func existingEvent(for appointment: AppointmentEntry) -> EKEvent? {
        guard let identifier = appointment.calendarEventIdentifier else {
            return nil
        }

        return eventStore.event(withIdentifier: identifier)
    }

    private func appointmentNotes(for appointment: AppointmentEntry) -> String {
        [appointment.clinician, appointment.notes]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }

    private func sync(events: [EKEvent], into modelContext: ModelContext) throws -> (upcoming: Int, history: Int) {
        let appointments = try modelContext.fetch(FetchDescriptor<AppointmentEntry>())
        let historyEntries = try modelContext.fetch(FetchDescriptor<AppointmentHistoryEntry>())
        var upcomingCount = 0
        var historyCount = 0

        for event in events {
            if event.endDate >= .now {
                if try upsertUpcoming(event: event, existingAppointments: appointments, modelContext: modelContext) {
                    upcomingCount += 1
                }
            } else if try upsertHistory(from: event, existingHistory: historyEntries, into: modelContext) {
                historyCount += 1
            }
        }

        try modelContext.save()
        return (upcomingCount, historyCount)
    }

    private func upsertUpcoming(
        event: EKEvent,
        existingAppointments: [AppointmentEntry],
        modelContext: ModelContext
    ) throws -> Bool {
        if let appointment = existingAppointments.first(where: { $0.calendarEventIdentifier == event.eventIdentifier }) {
            appointment.title = event.title
            appointment.scheduledFor = event.startDate
            appointment.location = event.location ?? ""
            appointment.notes = event.notes ?? ""
            appointment.calendarTitle = event.calendar.title
            appointment.source = "Calendar"
            appointment.syncState = .synced
            return false
        }

        let appointment = AppointmentEntry(
            title: event.title,
            scheduledFor: event.startDate,
            clinician: "",
            location: event.location ?? "",
            notes: event.notes ?? "",
            source: "Calendar",
            calendarTitle: event.calendar.title,
            calendarEventIdentifier: event.eventIdentifier,
            syncState: .importOnly
        )
        modelContext.insert(appointment)
        return true
    }

    private func upsertHistory(from event: EKEvent, into modelContext: ModelContext) throws {
        let historyEntries = try modelContext.fetch(FetchDescriptor<AppointmentHistoryEntry>())
        _ = try upsertHistory(from: event, existingHistory: historyEntries, into: modelContext)
    }

    private func upsertHistory(
        from event: EKEvent,
        existingHistory: [AppointmentHistoryEntry],
        into modelContext: ModelContext
    ) throws -> Bool {
        if let history = existingHistory.first(where: { $0.calendarEventIdentifier == event.eventIdentifier }) {
            history.title = event.title
            history.occurredAt = event.startDate
            history.location = event.location ?? ""
            history.notes = event.notes ?? ""
            history.calendarTitle = event.calendar.title
            return false
        }

        let history = AppointmentHistoryEntry(
            title: event.title,
            occurredAt: event.startDate,
            clinician: "",
            location: event.location ?? "",
            notes: event.notes ?? "",
            source: "Calendar",
            calendarTitle: event.calendar.title,
            calendarEventIdentifier: event.eventIdentifier
        )
        modelContext.insert(history)
        return true
    }
}

private enum EventKitError: LocalizedError {
    case noWritableCalendar

    var errorDescription: String? {
        switch self {
        case .noWritableCalendar:
            return "No writable calendar is available for saving events."
        }
    }
}
