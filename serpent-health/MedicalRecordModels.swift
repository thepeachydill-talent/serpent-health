//
//  MedicalRecordModels.swift
//  serpent-health
//
//  Created by Codex.
//

import Foundation
import SwiftData

enum VitalKind: String, CaseIterable, Identifiable {
    case bloodPressure
    case heartRate
    case oxygenSaturation
    case respiratoryRate
    case bodyTemperature
    case bodyMass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bloodPressure:
            return "Blood Pressure"
        case .heartRate:
            return "Heart Rate"
        case .oxygenSaturation:
            return "Oxygen Saturation"
        case .respiratoryRate:
            return "Respiratory Rate"
        case .bodyTemperature:
            return "Body Temperature"
        case .bodyMass:
            return "Weight"
        }
    }

    var unitLabel: String {
        switch self {
        case .bloodPressure:
            return "mmHg"
        case .heartRate:
            return "bpm"
        case .oxygenSaturation:
            return "%"
        case .respiratoryRate:
            return "breaths/min"
        case .bodyTemperature:
            return "deg F"
        case .bodyMass:
            return "lb"
        }
    }

    var usesSecondaryValue: Bool {
        self == .bloodPressure
    }
}

enum RecordSyncState: String, CaseIterable {
    case localOnly
    case pending
    case synced
    case importOnly
    case failed
}

@Model
final class MedicationEntry {
    var name: String
    var dosage: String
    var schedule: String
    var startDate: Date
    var notes: String
    var source: String
    var createdAt: Date

    init(
        name: String,
        dosage: String,
        schedule: String,
        startDate: Date,
        notes: String = "",
        source: String = "Local",
        createdAt: Date = .now
    ) {
        self.name = name
        self.dosage = dosage
        self.schedule = schedule
        self.startDate = startDate
        self.notes = notes
        self.source = source
        self.createdAt = createdAt
    }
}

@Model
final class VitalEntry {
    var kindRawValue: String
    var primaryValue: Double
    var secondaryValue: Double?
    var unit: String
    var recordedAt: Date
    var notes: String
    var syncStateRawValue: String
    var createdAt: Date

    init(
        kind: VitalKind,
        primaryValue: Double,
        secondaryValue: Double? = nil,
        recordedAt: Date,
        notes: String = "",
        syncState: RecordSyncState = .localOnly,
        createdAt: Date = .now
    ) {
        self.kindRawValue = kind.rawValue
        self.primaryValue = primaryValue
        self.secondaryValue = secondaryValue
        self.unit = kind.unitLabel
        self.recordedAt = recordedAt
        self.notes = notes
        self.syncStateRawValue = syncState.rawValue
        self.createdAt = createdAt
    }

    var kind: VitalKind {
        get { VitalKind(rawValue: kindRawValue) ?? .heartRate }
        set {
            kindRawValue = newValue.rawValue
            unit = newValue.unitLabel
        }
    }

    var syncState: RecordSyncState {
        get { RecordSyncState(rawValue: syncStateRawValue) ?? .localOnly }
        set { syncStateRawValue = newValue.rawValue }
    }
}

@Model
final class ProcedureEntry {
    var title: String
    var performedOn: Date
    var facility: String
    var notes: String
    var source: String
    var createdAt: Date

    init(
        title: String,
        performedOn: Date,
        facility: String = "",
        notes: String = "",
        source: String = "Local",
        createdAt: Date = .now
    ) {
        self.title = title
        self.performedOn = performedOn
        self.facility = facility
        self.notes = notes
        self.source = source
        self.createdAt = createdAt
    }
}

@Model
final class AllergyEntry {
    var allergen: String
    var reaction: String
    var severity: String
    var diagnosedOn: Date
    var notes: String
    var source: String
    var createdAt: Date

    init(
        allergen: String,
        reaction: String = "",
        severity: String = "",
        diagnosedOn: Date,
        notes: String = "",
        source: String = "Local",
        createdAt: Date = .now
    ) {
        self.allergen = allergen
        self.reaction = reaction
        self.severity = severity
        self.diagnosedOn = diagnosedOn
        self.notes = notes
        self.source = source
        self.createdAt = createdAt
    }
}

@Model
final class AppointmentEntry {
    var title: String
    var scheduledFor: Date
    var clinician: String
    var location: String
    var notes: String
    var source: String
    var calendarTitle: String
    var calendarEventIdentifier: String?
    var syncStateRawValue: String
    var createdAt: Date

    init(
        title: String,
        scheduledFor: Date,
        clinician: String = "",
        location: String = "",
        notes: String = "",
        source: String = "Local",
        calendarTitle: String = "",
        calendarEventIdentifier: String? = nil,
        syncState: RecordSyncState = .localOnly,
        createdAt: Date = .now
    ) {
        self.title = title
        self.scheduledFor = scheduledFor
        self.clinician = clinician
        self.location = location
        self.notes = notes
        self.source = source
        self.calendarTitle = calendarTitle
        self.calendarEventIdentifier = calendarEventIdentifier
        self.syncStateRawValue = syncState.rawValue
        self.createdAt = createdAt
    }

    var syncState: RecordSyncState {
        get { RecordSyncState(rawValue: syncStateRawValue) ?? .localOnly }
        set { syncStateRawValue = newValue.rawValue }
    }
}

@Model
final class AppointmentHistoryEntry {
    var title: String
    var occurredAt: Date
    var clinician: String
    var location: String
    var notes: String
    var source: String
    var calendarTitle: String
    var calendarEventIdentifier: String?
    var createdAt: Date

    init(
        title: String,
        occurredAt: Date,
        clinician: String = "",
        location: String = "",
        notes: String = "",
        source: String = "Calendar",
        calendarTitle: String = "",
        calendarEventIdentifier: String? = nil,
        createdAt: Date = .now
    ) {
        self.title = title
        self.occurredAt = occurredAt
        self.clinician = clinician
        self.location = location
        self.notes = notes
        self.source = source
        self.calendarTitle = calendarTitle
        self.calendarEventIdentifier = calendarEventIdentifier
        self.createdAt = createdAt
    }
}

@Model
final class ClinicalRecordEntry {
    var category: String
    var title: String
    var source: String
    var importedAt: Date
    var summary: String

    init(
        category: String,
        title: String,
        source: String,
        importedAt: Date,
        summary: String = ""
    ) {
        self.category = category
        self.title = title
        self.source = source
        self.importedAt = importedAt
        self.summary = summary
    }
}

@Model
final class DoctorEntry {
    var name: String
    var specialty: String
    var hospital: String
    var officeAddress: String
    var phoneNumber: String
    var emailAddress: String
    var notes: String
    var createdAt: Date

    init(
        name: String,
        specialty: String = "",
        hospital: String = "",
        officeAddress: String = "",
        phoneNumber: String = "",
        emailAddress: String = "",
        notes: String = "",
        createdAt: Date = .now
    ) {
        self.name = name
        self.specialty = specialty
        self.hospital = hospital
        self.officeAddress = officeAddress
        self.phoneNumber = phoneNumber
        self.emailAddress = emailAddress
        self.notes = notes
        self.createdAt = createdAt
    }
}
