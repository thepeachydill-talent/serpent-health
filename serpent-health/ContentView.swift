//
//  ContentView.swift
//  serpent-health
//
//  Created by Dillon Gonzalez on 3/24/26.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \MedicationEntry.startDate, order: .reverse) private var medications: [MedicationEntry]
    @Query(sort: \VitalEntry.recordedAt, order: .reverse) private var vitals: [VitalEntry]
    @Query(sort: \ProcedureEntry.performedOn, order: .reverse) private var procedures: [ProcedureEntry]
    @Query(sort: \AllergyEntry.diagnosedOn, order: .reverse) private var allergies: [AllergyEntry]
    @Query(sort: \AppointmentEntry.scheduledFor, order: .forward) private var appointments: [AppointmentEntry]
    @Query(sort: \AppointmentHistoryEntry.occurredAt, order: .reverse) private var appointmentHistory: [AppointmentHistoryEntry]
    @Query(sort: \ClinicalRecordEntry.importedAt, order: .reverse) private var clinicalRecords: [ClinicalRecordEntry]

    @State private var healthKitManager = HealthKitManager()
    @State private var eventKitManager = EventKitManager()
    @State private var suggestedWorkoutDate = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now

    var body: some View {
        TabView {
            dashboardTab
                .tabItem {
                    Label("Dashboard", systemImage: "cross.case")
                }

            recordsTab
                .tabItem {
                    Label("Records", systemImage: "list.bullet.rectangle")
                }

            AddRecordView(healthKitManager: healthKitManager, eventKitManager: eventKitManager)
                .tabItem {
                    Label("Add", systemImage: "plus.circle")
                }
        }
        .task {
            await healthKitManager.loadIfPossible()
            await eventKitManager.loadIfPossible(into: modelContext)
        }
    }

    private var upcomingAppointments: [AppointmentEntry] {
        appointments.filter { $0.scheduledFor >= .now }
    }

    private var dashboardTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroCard
                    syncCard
                    metricGrid
                    fitnessCard
                    recentSummaryCard
                    calendarHistoryCard
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("My Chart")
            .refreshable {
                await healthKitManager.refresh()
            }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Personal Health Record")
                .font(.title.bold())

            Text("Track medications, vitals, procedures, appointments, and imported clinical records in one place.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Button {
                Task {
                    await healthKitManager.requestAuthorization()
                }
            } label: {
                Label(
                    healthKitManager.isAuthorized ? "Connected to Apple Health" : "Connect Apple Health",
                    systemImage: healthKitManager.isAuthorized ? "checkmark.circle.fill" : "heart.text.square.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!healthKitManager.canRequestAuthorization)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [.green.opacity(0.95), .teal.opacity(0.75)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(healthKitManager.statusTitle, systemImage: healthKitManager.statusSymbol)
                .font(.headline)

            Text(healthKitManager.statusMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let lastUpdated = healthKitManager.lastUpdated {
                Text("Last updated \(lastUpdated, format: .dateTime.month().day().hour().minute())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let lastImportSummary = healthKitManager.lastImportSummary {
                Text(lastImportSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage = healthKitManager.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            Label(eventKitManager.statusTitle, systemImage: "calendar")
                .font(.headline)

            Text(eventKitManager.statusMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let lastSyncedAt = eventKitManager.lastSyncedAt {
                Text("Calendar synced \(lastSyncedAt, format: .dateTime.month().day().hour().minute())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let importedSummary = eventKitManager.importedSummary {
                Text(importedSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage = eventKitManager.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            Label(healthKitManager.workoutSchedulingStatusTitle, systemImage: "figure.run")
                .font(.headline)

            Text(healthKitManager.workoutSchedulingStatusMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let lastWorkoutPlanDate = healthKitManager.lastWorkoutPlanDate {
                Text("Suggested workout scheduled for \(lastWorkoutPlanDate, format: .dateTime.month().day().hour().minute())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Refresh Metrics") {
                    Task {
                        await healthKitManager.refresh()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!healthKitManager.canRefresh)

                Button("Import Clinical Records") {
                    Task {
                        await healthKitManager.importClinicalRecords(into: modelContext)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!healthKitManager.isAuthorized || !healthKitManager.supportsClinicalRecords)
            }

            HStack {
                Button("Connect Calendar") {
                    Task {
                        await eventKitManager.requestFullAccess(into: modelContext)
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Refresh Calendar") {
                    Task {
                        await eventKitManager.refreshCalendar(into: modelContext)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!eventKitManager.hasFullAccess)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var metricGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
            DashboardMetricCard(
                title: "Steps Today",
                value: healthKitManager.snapshot.steps.formatted(.number.grouping(.automatic)),
                detail: "Apple Health",
                systemImage: "figure.walk"
            )

            DashboardMetricCard(
                title: "Active Energy",
                value: healthKitManager.snapshot.activeEnergy,
                detail: "Apple Health",
                systemImage: "flame.fill"
            )

            DashboardMetricCard(
                title: "Resting HR",
                value: healthKitManager.snapshot.restingHeartRate,
                detail: "Apple Health",
                systemImage: "heart.fill"
            )

            DashboardMetricCard(
                title: "Recent Sleep",
                value: healthKitManager.snapshot.sleep,
                detail: "Apple Health",
                systemImage: "bed.double.fill"
            )
        }
    }

    private var fitnessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Fitness")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                SummaryTile(title: "Workouts This Week", value: "\(healthKitManager.snapshot.weeklyWorkoutCount)", systemImage: "figure.mixed.cardio")
                SummaryTile(title: "Workout Time", value: healthKitManager.snapshot.weeklyWorkoutDuration, systemImage: "timer")
                SummaryTile(title: "Energy Burned", value: healthKitManager.snapshot.weeklyWorkoutEnergy, systemImage: "flame")
                SummaryTile(title: "Distance", value: healthKitManager.snapshot.weeklyWorkoutDistance, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
            }

            if healthKitManager.recentWorkouts.isEmpty {
                Text("No recent workouts were found in Apple Health yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(healthKitManager.recentWorkouts.prefix(4)) { workout in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(workout.title)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(workout.duration)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        Text(workout.endedAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text([workout.energy, workout.distance].filter { $0 != "--" }.joined(separator: " • "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if workout.id != healthKitManager.recentWorkouts.prefix(4).last?.id {
                        Divider()
                    }
                }
            }

            Divider()

            DatePicker("Suggested workout", selection: $suggestedWorkoutDate)

            Button("Schedule Workout") {
                Task {
                    await healthKitManager.scheduleSuggestedWorkout(at: suggestedWorkoutDate)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!healthKitManager.workoutSchedulingSupported)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var recentSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record Summary")
                .font(.headline)

            SummaryRow(title: "Medications", value: "\(medications.count)")
            SummaryRow(title: "Vitals", value: "\(vitals.count)")
            SummaryRow(title: "Procedures", value: "\(procedures.count)")
            SummaryRow(title: "Allergies", value: "\(allergies.count)")
            SummaryRow(title: "Appointments", value: "\(appointments.count)")
            SummaryRow(title: "Appointment History", value: "\(appointmentHistory.count)")
            SummaryRow(title: "Clinical Imports", value: "\(clinicalRecords.count)")

            if let nextAppointment = upcomingAppointments.first {
                Divider()
                Text("Next appointment")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(nextAppointment.title)
                    .font(.headline)
                Text(nextAppointment.scheduledFor, format: .dateTime.month().day().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var calendarHistoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Appointment History")
                .font(.headline)

            if appointmentHistory.isEmpty {
                Text("No past calendar appointments have been imported yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(appointmentHistory.prefix(3))) { history in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(history.title)
                            .font(.subheadline.weight(.semibold))
                        Text(history.occurredAt, format: .dateTime.month().day().year().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !history.calendarTitle.isEmpty {
                            Text(history.calendarTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if history.id != appointmentHistory.prefix(3).last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var recordsTab: some View {
        NavigationStack {
            List {
                if !medications.isEmpty {
                    Section("Medications") {
                        ForEach(medications) { medication in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(medication.name)
                                    .font(.headline)
                                Text([medication.dosage, medication.schedule].filter { !$0.isEmpty }.joined(separator: " • "))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(medication.startDate, format: .dateTime.month().day().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete(perform: deleteMedications)
                    }
                }

                if !vitals.isEmpty {
                    Section("Vitals") {
                        ForEach(vitals) { vital in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(vital.kind.title)
                                    .font(.headline)
                                Text(vitalValueText(vital))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(syncLabel(for: vital.syncState))
                                    .font(.caption)
                                    .foregroundStyle(vital.syncState == .failed ? .red : .secondary)
                            }
                        }
                        .onDelete(perform: deleteVitals)
                    }
                }

                if !procedures.isEmpty {
                    Section("Procedures") {
                        ForEach(procedures) { procedure in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(procedure.title)
                                    .font(.headline)
                                Text(procedure.facility)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(procedure.performedOn, format: .dateTime.month().day().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete(perform: deleteProcedures)
                    }
                }

                if !allergies.isEmpty {
                    Section("Allergies") {
                        ForEach(allergies) { allergy in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(allergy.allergen)
                                    .font(.headline)
                                Text([allergy.reaction, allergy.severity].filter { !$0.isEmpty }.joined(separator: " • "))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(allergy.diagnosedOn, format: .dateTime.month().day().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete(perform: deleteAllergies)
                    }
                }

                if !upcomingAppointments.isEmpty {
                    Section("Appointments") {
                        ForEach(upcomingAppointments) { appointment in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(appointment.title)
                                    .font(.headline)
                                Text([appointment.clinician, appointment.location, appointment.calendarTitle].filter { !$0.isEmpty }.joined(separator: " • "))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(appointment.scheduledFor, format: .dateTime.month().day().year().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(syncLabel(for: appointment.syncState))
                                    .font(.caption)
                                    .foregroundStyle(appointment.syncState == .failed ? .red : .secondary)
                            }
                        }
                        .onDelete(perform: deleteAppointments)
                    }
                }

                if !appointmentHistory.isEmpty {
                    Section("Appointment History") {
                        ForEach(appointmentHistory) { history in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(history.title)
                                    .font(.headline)
                                Text([history.location, history.calendarTitle].filter { !$0.isEmpty }.joined(separator: " • "))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(history.occurredAt, format: .dateTime.month().day().year().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete(perform: deleteAppointmentHistory)
                    }
                }

                if !clinicalRecords.isEmpty {
                    Section("Imported Clinical Records") {
                        ForEach(clinicalRecords) { record in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.title)
                                    .font(.headline)
                                Text("\(record.category) • \(record.source)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(record.importedAt, format: .dateTime.month().day().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete(perform: deleteClinicalRecords)
                    }
                }
            }
            .navigationTitle("Records")
        }
    }

    private func vitalValueText(_ vital: VitalEntry) -> String {
        if vital.kind == .bloodPressure, let diastolic = vital.secondaryValue {
            return "\(Int(vital.primaryValue))/\(Int(diastolic)) \(vital.unit)"
        }

        return vital.primaryValue.formatted(.number.precision(.fractionLength(vital.kind == .bodyTemperature ? 1 : 0))) + " \(vital.unit)"
    }

    private func syncLabel(for state: RecordSyncState) -> String {
        switch state {
        case .localOnly:
            return "Stored locally"
        case .pending:
            return "Pending Apple Health sync"
        case .synced:
            return "Synced to Apple Health"
        case .importOnly:
            return "Imported from Apple Health"
        case .failed:
            return "Apple Health sync failed"
        }
    }

    private func deleteMedications(offsets: IndexSet) {
        deleteItems(offsets, from: medications)
    }

    private func deleteVitals(offsets: IndexSet) {
        deleteItems(offsets, from: vitals)
    }

    private func deleteProcedures(offsets: IndexSet) {
        deleteItems(offsets, from: procedures)
    }

    private func deleteAllergies(offsets: IndexSet) {
        deleteItems(offsets, from: allergies)
    }

    private func deleteAppointments(offsets: IndexSet) {
        deleteItems(offsets, from: upcomingAppointments)
    }

    private func deleteAppointmentHistory(offsets: IndexSet) {
        deleteItems(offsets, from: appointmentHistory)
    }

    private func deleteClinicalRecords(offsets: IndexSet) {
        deleteItems(offsets, from: clinicalRecords)
    }

    private func deleteItems<Model>(_ offsets: IndexSet, from collection: [Model]) where Model: PersistentModel {
        for index in offsets {
            modelContext.delete(collection[index])
        }

        try? modelContext.save()
    }
}

private struct DashboardMetricCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.green)

            Text(title)
                .font(.headline)

            Text(value)
                .font(.title3.weight(.semibold))

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct SummaryRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.semibold)
        }
    }
}

private struct SummaryTile: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(value)
                .font(.headline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private enum AddRecordKind: String, CaseIterable, Identifiable {
    case medication
    case vital
    case procedure
    case appointment
    case allergy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .medication:
            return "Medication"
        case .vital:
            return "Vitals"
        case .procedure:
            return "Procedures"
        case .appointment:
            return "Appointments"
        case .allergy:
            return "Allergies"
        }
    }
}

private struct AddRecordView: View {
    let healthKitManager: HealthKitManager
    let eventKitManager: EventKitManager

    @State private var selectedKind: AddRecordKind = .medication

    var body: some View {
        NavigationStack {
            Form {
                Section("Record Type") {
                    Picker("Select", selection: $selectedKind) {
                        ForEach(AddRecordKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(selectedKind.title) {
                    switch selectedKind {
                    case .medication:
                        MedicationFormView()
                    case .vital:
                        VitalFormView(healthKitManager: healthKitManager)
                    case .procedure:
                        ProcedureFormView()
                    case .appointment:
                        AppointmentFormView(eventKitManager: eventKitManager)
                    case .allergy:
                        AllergyFormView()
                    }
                }
            }
            .navigationTitle("Add Record")
        }
    }
}

private struct MedicationFormView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var name = ""
    @State private var dosage = ""
    @State private var schedule = ""
    @State private var startDate = Date()
    @State private var notes = ""

    var body: some View {
        TextField("Medication", text: $name)
        TextField("Dose", text: $dosage)
        TextField("Schedule", text: $schedule)
        DatePicker("Start", selection: $startDate, displayedComponents: .date)
        TextField("Notes", text: $notes, axis: .vertical)

        Button("Save Medication") {
            let entry = MedicationEntry(
                name: name,
                dosage: dosage,
                schedule: schedule,
                startDate: startDate,
                notes: notes
            )
            modelContext.insert(entry)
            try? modelContext.save()
            reset()
        }
        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func reset() {
        name = ""
        dosage = ""
        schedule = ""
        startDate = .now
        notes = ""
    }
}

private struct VitalFormView: View {
    @Environment(\.modelContext) private var modelContext

    let healthKitManager: HealthKitManager

    @State private var kind: VitalKind = .bloodPressure
    @State private var primaryValue = ""
    @State private var secondaryValue = ""
    @State private var recordedAt = Date()
    @State private var notes = ""
    @State private var syncToHealth = true

    var body: some View {
        Picker("Type", selection: $kind) {
            ForEach(VitalKind.allCases) { option in
                Text(option.title).tag(option)
            }
        }

        TextField(kind == .bloodPressure ? "Systolic" : "Value", text: $primaryValue)
            .keyboardType(.decimalPad)

        if kind.usesSecondaryValue {
            TextField("Diastolic", text: $secondaryValue)
                .keyboardType(.decimalPad)
        }

        DatePicker("Recorded", selection: $recordedAt)
        TextField("Notes", text: $notes, axis: .vertical)
        Toggle("Sync to Apple Health", isOn: $syncToHealth)

        Button("Save Vital") {
            guard let first = Double(primaryValue) else {
                return
            }

            let second = Double(secondaryValue)
            let entry = VitalEntry(
                kind: kind,
                primaryValue: first,
                secondaryValue: second,
                recordedAt: recordedAt,
                notes: notes,
                syncState: syncToHealth ? .pending : .localOnly
            )

            modelContext.insert(entry)
            try? modelContext.save()

            if syncToHealth {
                Task {
                    await healthKitManager.syncVital(entry)
                    try? modelContext.save()
                }
            }

            reset()
        }
        .disabled(primaryValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func reset() {
        kind = .bloodPressure
        primaryValue = ""
        secondaryValue = ""
        recordedAt = .now
        notes = ""
        syncToHealth = true
    }
}

private struct ProcedureFormView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var title = ""
    @State private var performedOn = Date()
    @State private var facility = ""
    @State private var notes = ""

    var body: some View {
        TextField("Procedure", text: $title)
        DatePicker("Date", selection: $performedOn, displayedComponents: .date)
        TextField("Facility", text: $facility)
        TextField("Notes", text: $notes, axis: .vertical)

        Button("Save Procedure") {
            let entry = ProcedureEntry(
                title: title,
                performedOn: performedOn,
                facility: facility,
                notes: notes
            )
            modelContext.insert(entry)
            try? modelContext.save()
            reset()
        }
        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func reset() {
        title = ""
        performedOn = .now
        facility = ""
        notes = ""
    }
}

private struct AllergyFormView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var allergen = ""
    @State private var reaction = ""
    @State private var severity = ""
    @State private var diagnosedOn = Date()
    @State private var notes = ""

    var body: some View {
        TextField("Allergen", text: $allergen)
        TextField("Reaction", text: $reaction)
        TextField("Severity", text: $severity)
        DatePicker("Diagnosed", selection: $diagnosedOn, displayedComponents: .date)
        TextField("Notes", text: $notes, axis: .vertical)

        Button("Save Allergy") {
            let entry = AllergyEntry(
                allergen: allergen,
                reaction: reaction,
                severity: severity,
                diagnosedOn: diagnosedOn,
                notes: notes
            )
            modelContext.insert(entry)
            try? modelContext.save()
            reset()
        }
        .disabled(allergen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func reset() {
        allergen = ""
        reaction = ""
        severity = ""
        diagnosedOn = .now
        notes = ""
    }
}

private struct AppointmentFormView: View {
    @Environment(\.modelContext) private var modelContext

    let eventKitManager: EventKitManager

    @State private var title = ""
    @State private var scheduledFor = Date()
    @State private var clinician = ""
    @State private var location = ""
    @State private var notes = ""
    @State private var syncToCalendar = true

    var body: some View {
        TextField("Appointment", text: $title)
        DatePicker("Scheduled", selection: $scheduledFor)
        TextField("Clinician", text: $clinician)
        TextField("Location", text: $location)
        TextField("Notes", text: $notes, axis: .vertical)
        Toggle("Sync to Calendar", isOn: $syncToCalendar)

        Button("Save Appointment") {
            let entry = AppointmentEntry(
                title: title,
                scheduledFor: scheduledFor,
                clinician: clinician,
                location: location,
                notes: notes,
                syncState: syncToCalendar ? .pending : .localOnly
            )
            modelContext.insert(entry)
            try? modelContext.save()

            if syncToCalendar {
                Task {
                    await eventKitManager.createOrUpdateEvent(for: entry, in: modelContext)
                }
            }

            reset()
        }
        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func reset() {
        title = ""
        scheduledFor = .now
        clinician = ""
        location = ""
        notes = ""
        syncToCalendar = true
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [
            MedicationEntry.self,
            VitalEntry.self,
            ProcedureEntry.self,
            AllergyEntry.self,
            AppointmentEntry.self,
            AppointmentHistoryEntry.self,
            ClinicalRecordEntry.self
        ], inMemory: true)
}
