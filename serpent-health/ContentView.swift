//
//  ContentView.swift
//  serpent-health
//
//  Created by Dillon Gonzalez on 3/24/26.
//

import SwiftData
import SwiftUI
import MapKit
import LocalAuthentication
import UIKit
import Combine

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @Query(sort: \MedicationEntry.startDate, order: .reverse) private var medications: [MedicationEntry]
    @Query(sort: \VitalEntry.recordedAt, order: .reverse) private var vitals: [VitalEntry]
    @Query(sort: \ProcedureEntry.performedOn, order: .reverse) private var procedures: [ProcedureEntry]
    @Query(sort: \AllergyEntry.diagnosedOn, order: .reverse) private var allergies: [AllergyEntry]
    @Query(sort: \DoctorEntry.name, order: .forward) private var doctors: [DoctorEntry]
    @Query(sort: \AppointmentEntry.scheduledFor, order: .forward) private var appointments: [AppointmentEntry]
    @Query(sort: \AppointmentHistoryEntry.occurredAt, order: .reverse) private var appointmentHistory: [AppointmentHistoryEntry]
    @State private var healthKitManager = HealthKitManager()
    @State private var eventKitManager = EventKitManager()
    @State private var suggestedWorkoutDate = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @State private var selectedRecordSection: RecordSection = .medications
    @State private var editingMedication: MedicationEntry?
    @State private var editingVital: VitalEntry?
    @State private var editingProcedure: ProcedureEntry?
    @State private var editingAllergy: AllergyEntry?
    @State private var editingDoctor: DoctorEntry?
    @State private var editingAppointment: AppointmentEntry?
    @State private var isUnlocked = false
    @State private var isAuthenticating = false
    @State private var authenticationErrorMessage: String?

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
            await authenticateIfNeeded()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                Task {
                    await authenticateIfNeeded()
                }
            case .background, .inactive:
                isUnlocked = false
                isAuthenticating = false
            @unknown default:
                break
            }
        }
        .overlay {
            if !isUnlocked {
                AppLockOverlay(
                    isAuthenticating: isAuthenticating,
                    errorMessage: authenticationErrorMessage,
                    unlockAction: {
                        Task {
                            await authenticateIfNeeded(forcePrompt: true)
                        }
                    }
                )
            }
        }
    }

    @MainActor
    private func authenticateIfNeeded(forcePrompt: Bool = false) async {
        guard forcePrompt || (!isUnlocked && !isAuthenticating) else {
            return
        }

        #if targetEnvironment(simulator)
        isUnlocked = true
        authenticationErrorMessage = nil
        return
        #else
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            isUnlocked = true
            authenticationErrorMessage = nil
            return
        }

        isAuthenticating = true
        authenticationErrorMessage = nil

        let context = LAContext()
        context.localizedCancelTitle = "Not Now"
        let reason = "Unlock Serpent Health to view your medical records."

        do {
            let success = try await context.evaluateDeviceOwnerAuthentication(reason: reason)
            isUnlocked = success
            if !success {
                authenticationErrorMessage = "Serpent Health remains locked."
            }
        } catch {
            isUnlocked = false
            authenticationErrorMessage = error.localizedDescription
        }

        isAuthenticating = false
        #endif
    }

    private var upcomingAppointments: [AppointmentEntry] {
        appointments.filter { $0.scheduledFor >= .now }
    }

    private var shouldShowPermissionsOverview: Bool {
        healthKitManager.shouldShowHealthAuthorizationButton ||
        !eventKitManager.hasFullAccess
    }

    private var dashboardTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if shouldShowPermissionsOverview {
                        heroCard
                        syncCard
                    }
                    metricGrid
                    fitnessCard
                    recentSummaryCard
                    calendarHistoryCard
                }
                .frame(maxWidth: dashboardContentMaxWidth)
                .padding(dashboardContentPadding)
            }
            .background(Color.appDashboardBackground)
            .navigationTitle("My Chart")
            .refreshable {
                await refreshDashboard()
            }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Personal Health Record")
                .font(.title.bold())

            Text("Track medications, vitals, procedures, appointments, and workout data in one place.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if healthKitManager.shouldShowHealthAuthorizationButton {
                Button {
                    Task {
                        await healthKitManager.requestAuthorization()
                    }
                } label: {
                    Label("Connect Apple Health", systemImage: "heart.text.square.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!healthKitManager.canRequestAuthorization)
            } else {
                Label("Connected to Apple Health", systemImage: "checkmark.circle.fill")
                    .font(.headline)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: heroGradientColors,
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

            HStack {
                Button("Refresh Metrics") {
                    Task {
                        await refreshDashboard()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!healthKitManager.canRefresh && !eventKitManager.hasFullAccess)
            }

            HStack {
                if !eventKitManager.hasFullAccess {
                    Button("Connect Calendar") {
                        Task {
                            await eventKitManager.requestFullAccess(into: modelContext)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var metricGrid: some View {
        LazyVGrid(columns: metricsGridColumns, spacing: 16) {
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

            LazyVGrid(columns: fitnessGridColumns, spacing: 12) {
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

        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func refreshDashboard() async {
        await healthKitManager.refresh()
        await eventKitManager.refreshCalendar(into: modelContext)
    }

    private var recentSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record Summary")
                .font(.headline)

            SummaryRow(title: "Medications", value: "\(medications.count)")
            SummaryRow(title: "Vitals", value: "\(vitals.count)")
            SummaryRow(title: "Procedures", value: "\(procedures.count)")
            SummaryRow(title: "Allergies", value: "\(allergies.count)")
            SummaryRow(title: "Doctors", value: "\(doctors.count)")
            SummaryRow(title: "Appointments", value: "\(appointments.count)")
            SummaryRow(title: "Appointment History", value: "\(appointmentHistory.count)")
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
        .background(Color.appCardBackground)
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
        .background(Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var recordsTab: some View {
        NavigationStack {
            List {
                Section {
                    LazyVGrid(columns: recordsGridColumns, spacing: 12) {
                        ForEach(RecordSection.allCases) { section in
                            RecordSelectionCard(
                                title: section.title,
                                count: count(for: section),
                                systemImage: section.systemImage,
                                isSelected: selectedRecordSection == section
                            )
                            .onTapGesture {
                                selectedRecordSection = section
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                selectedRecordsSection

                Section("Appointments") {
                    if upcomingAppointments.isEmpty {
                        Text("No upcoming appointments yet.")
                            .foregroundStyle(.secondary)
                    } else {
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
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingAppointment = appointment
                            }
                        }
                        .onDelete(perform: deleteAppointments)
                    }
                }
            }
            .navigationTitle("Records")
            .sheet(item: $editingMedication) { medication in
                MedicationEditorView(medication: medication)
            }
            .sheet(item: $editingVital) { vital in
                VitalEditorView(vital: vital, healthKitManager: healthKitManager)
            }
            .sheet(item: $editingProcedure) { procedure in
                ProcedureEditorView(procedure: procedure)
            }
            .sheet(item: $editingAllergy) { allergy in
                AllergyEditorView(allergy: allergy)
            }
            .sheet(item: $editingDoctor) { doctor in
                DoctorEditorView(doctor: doctor)
            }
            .sheet(item: $editingAppointment) { appointment in
                AppointmentEditorView(appointment: appointment, eventKitManager: eventKitManager)
            }
        }
    }

    @ViewBuilder
    private var selectedRecordsSection: some View {
        switch selectedRecordSection {
        case .medications:
            Section(selectedRecordSection.title) {
                if medications.isEmpty {
                    emptyRecordsState
                } else {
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
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editingMedication = medication
                        }
                    }
                    .onDelete(perform: deleteMedications)
                }
            }
        case .vitals:
            Section(selectedRecordSection.title) {
                if vitals.isEmpty {
                    emptyRecordsState
                } else {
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
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editingVital = vital
                        }
                    }
                    .onDelete(perform: deleteVitals)
                }
            }
        case .procedures:
            Section(selectedRecordSection.title) {
                if procedures.isEmpty {
                    emptyRecordsState
                } else {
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
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editingProcedure = procedure
                        }
                    }
                    .onDelete(perform: deleteProcedures)
                }
            }
        case .allergies:
            Section(selectedRecordSection.title) {
                if allergies.isEmpty {
                    emptyRecordsState
                } else {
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
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editingAllergy = allergy
                        }
                    }
                    .onDelete(perform: deleteAllergies)
                }
            }
        case .doctors:
            Section(selectedRecordSection.title) {
                if doctors.isEmpty {
                    emptyRecordsState
                } else {
                    ForEach(doctors) { doctor in
                        DoctorRecordCard(doctor: doctor)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                editingDoctor = doctor
                            }
                    }
                    .onDelete(perform: deleteDoctors)
                }
            }
        case .appointmentHistory:
            Section(selectedRecordSection.title) {
                if appointmentHistory.isEmpty {
                    emptyRecordsState
                } else {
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
        }
    }

    private var emptyRecordsState: some View {
        Text("No entries yet.")
            .foregroundStyle(.secondary)
    }

    private func count(for section: RecordSection) -> Int {
        switch section {
        case .medications:
            return medications.count
        case .vitals:
            return vitals.count
        case .procedures:
            return procedures.count
        case .allergies:
            return allergies.count
        case .doctors:
            return doctors.count
        case .appointmentHistory:
            return appointmentHistory.count
        }
    }

    private var dashboardContentPadding: CGFloat {
        horizontalSizeClass == .regular ? 28 : 20
    }

    private var dashboardContentMaxWidth: CGFloat {
        horizontalSizeClass == .regular ? 980 : .infinity
    }

    private var metricsGridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 16)]
        }

        return [GridItem(.flexible()), GridItem(.flexible())]
    }

    private var fitnessGridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 12)]
        }

        return [GridItem(.flexible()), GridItem(.flexible())]
    }

    private var recordsGridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 12)]
        }

        return [GridItem(.flexible()), GridItem(.flexible())]
    }

    private var heroGradientColors: [Color] {
        if colorScheme == .dark {
            return [Color.appHeroStart, Color.appHeroEnd]
        }

        return [Color.green.opacity(0.95), Color.teal.opacity(0.75)]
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

    private func deleteDoctors(offsets: IndexSet) {
        deleteItems(offsets, from: doctors)
    }

    private func deleteAppointments(offsets: IndexSet) {
        deleteItems(offsets, from: upcomingAppointments)
    }

    private func deleteAppointmentHistory(offsets: IndexSet) {
        deleteItems(offsets, from: appointmentHistory)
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
        .background(Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private enum RecordSection: CaseIterable, Identifiable {
    case medications
    case vitals
    case procedures
    case allergies
    case doctors
    case appointmentHistory

    var id: Self { self }

    var title: String {
        switch self {
        case .medications:
            return "Medications"
        case .vitals:
            return "Vitals"
        case .procedures:
            return "Procedures"
        case .allergies:
            return "Allergies"
        case .doctors:
            return "Doctors"
        case .appointmentHistory:
            return "Appointment History"
        }
    }

    var systemImage: String {
        switch self {
        case .medications:
            return "pills.fill"
        case .vitals:
            return "waveform.path.ecg"
        case .procedures:
            return "cross.case.fill"
        case .allergies:
            return "exclamationmark.shield.fill"
        case .doctors:
            return "stethoscope"
        case .appointmentHistory:
            return "clock.arrow.circlepath"
        }
    }
}

private struct RecordSelectionCard: View {
    let title: String
    let count: Int
    let systemImage: String
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(isSelected ? .white : .green)

            Text(title)
                .font(.headline)
                .foregroundStyle(isSelected ? .white : .primary)

            Text("\(count)")
                .font(.title3.weight(.semibold))
                .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
        .padding(16)
        .background(isSelected ? Color.green : Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        .background(Color.appSecondaryCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private extension Color {
    static let appDashboardBackground = Color(uiColor: .systemGroupedBackground)
    static let appCardBackground = Color(uiColor: .secondarySystemBackground)
    static let appSecondaryCardBackground = Color(uiColor: .tertiarySystemBackground)
    static let appHeroStart = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.50, blue: 0.34, alpha: 1.0)
                : UIColor.systemGreen
        }
    )
    static let appHeroEnd = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.08, green: 0.40, blue: 0.42, alpha: 1.0)
                : UIColor.systemTeal
        }
    )
}

private enum AddRecordKind: String, CaseIterable, Identifiable {
    case medication
    case vital
    case procedure
    case appointment
    case allergy
    case doctor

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
        case .doctor:
            return "Doctors"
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
                    case .doctor:
                        DoctorFormView()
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
    @State private var doseAmount = ""
    @State private var doseUnit: MedicationDoseUnit = .mg
    @State private var timesTaken = 1
    @State private var frequency: MedicationFrequency = .daily
    @State private var startDate = Date()
    @State private var notes = ""

    var body: some View {
        TextField("Medication", text: $name)
        TextField("Dose Amount", text: $doseAmount)
            .keyboardType(.decimalPad)
        Picker("Unit", selection: $doseUnit) {
            ForEach(MedicationDoseUnit.allCases) { unit in
                Text(unit.rawValue).tag(unit)
            }
        }
        Stepper(value: $timesTaken, in: 1...12) {
            Text("\(timesTaken) \(timesTaken == 1 ? "time" : "times")")
        }
        Picker("Frequency", selection: $frequency) {
            ForEach(MedicationFrequency.allCases) { option in
                Text(option.rawValue).tag(option)
            }
        }
        DatePicker("Start", selection: $startDate, displayedComponents: .date)
        TextField("Notes", text: $notes, axis: .vertical)

        centeredSaveButton("Save Medication") {
            Button("Save Medication") {
                let entry = MedicationEntry(
                    name: name,
                    dosage: formattedDose,
                    schedule: formattedSchedule,
                    startDate: startDate,
                    notes: notes
                )
                modelContext.insert(entry)
                try? modelContext.save()
                dismissKeyboard()
                reset()
            }
            .disabled(
                name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                doseAmount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        }
    }

    private var formattedDose: String {
        "\(doseAmount.trimmingCharacters(in: .whitespacesAndNewlines)) \(doseUnit.rawValue)"
    }

    private var formattedSchedule: String {
        "\(timesTaken) \(timesTaken == 1 ? "time" : "times") \(frequency.rawValue)"
    }

    private func reset() {
        name = ""
        doseAmount = ""
        doseUnit = .mg
        timesTaken = 1
        frequency = .daily
        startDate = .now
        notes = ""
    }
}

private enum MedicationDoseUnit: String, CaseIterable, Identifiable {
    case mg
    case mcg
    case cc
    case oz

    var id: String { rawValue }
}

private enum MedicationFrequency: String, CaseIterable, Identifiable {
    case daily = "Daily"
    case weekly = "Weekly"
    case monthly = "Monthly"
    case asNeeded = "As Needed"

    var id: String { rawValue }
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

        centeredSaveButton("Save Vital") {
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

                dismissKeyboard()
                reset()
            }
            .disabled(primaryValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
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

        centeredSaveButton("Save Procedure") {
            Button("Save Procedure") {
                let entry = ProcedureEntry(
                    title: title,
                    performedOn: performedOn,
                    facility: facility,
                    notes: notes
                )
                modelContext.insert(entry)
                try? modelContext.save()
                dismissKeyboard()
                reset()
            }
            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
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

        centeredSaveButton("Save Allergy") {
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
                dismissKeyboard()
                reset()
            }
            .disabled(allergen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func reset() {
        allergen = ""
        reaction = ""
        severity = ""
        diagnosedOn = .now
        notes = ""
    }
}

private struct DoctorFormView: View {
    @Environment(\.modelContext) private var modelContext

    @StateObject private var addressSearch = AddressSearchCompleter()
    @State private var name = ""
    @State private var specialty = ""
    @State private var hospital = ""
    @State private var officeAddress = ""
    @State private var phoneNumber = ""
    @State private var emailAddress = ""
    @State private var notes = ""

    var body: some View {
        TextField("Doctor Name", text: $name)
        TextField("Specialty", text: $specialty)
        TextField("Hospital", text: $hospital)
        TextField("Office Address", text: $officeAddress, axis: .vertical)
            .onChange(of: officeAddress) { _, _ in
                addressSearch.clear()
            }
        Button {
            dismissKeyboard()
            addressSearch.search(query: officeAddress)
        } label: {
            Label("Search Address", systemImage: "magnifyingglass")
        }
        .buttonStyle(.bordered)
        .disabled(officeAddressSearchQuery.isEmpty)
        if !addressSearch.results.isEmpty {
            ForEach(addressSearch.results, id: \.self) { completion in
                Button {
                    officeAddress = addressSearch.combinedAddress(for: completion)
                    addressSearch.clear()
                    dismissKeyboard()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(completion.title)
                            .foregroundStyle(.primary)
                        if !completion.subtitle.isEmpty {
                            Text(completion.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        DoctorAddressMap(address: officeAddress)
        TextField("Phone Number", text: $phoneNumber)
            .keyboardType(.phonePad)
        TextField("Email", text: $emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        TextField("Notes", text: $notes, axis: .vertical)

        centeredSaveButton("Save Doctor") {
            Button("Save Doctor") {
                let entry = DoctorEntry(
                    name: name,
                    specialty: specialty,
                    hospital: hospital,
                    officeAddress: officeAddress,
                    phoneNumber: phoneNumber,
                    emailAddress: emailAddress,
                    notes: notes
                )
                modelContext.insert(entry)
                try? modelContext.save()
                dismissKeyboard()
                reset()
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func reset() {
        name = ""
        specialty = ""
        hospital = ""
        officeAddress = ""
        phoneNumber = ""
        emailAddress = ""
        notes = ""
        addressSearch.clear()
    }

    private var officeAddressSearchQuery: String {
        officeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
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

        centeredSaveButton("Save Appointment") {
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

                dismissKeyboard()
                reset()
            }
            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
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

private struct MedicationEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let medication: MedicationEntry

    @State private var name: String
    @State private var doseAmount: String
    @State private var doseUnit: MedicationDoseUnit
    @State private var timesTaken: Int
    @State private var frequency: MedicationFrequency
    @State private var startDate: Date
    @State private var notes: String

    init(medication: MedicationEntry) {
        self.medication = medication
        _name = State(initialValue: medication.name)
        _doseAmount = State(initialValue: parseMedicationDoseAmount(medication.dosage))
        _doseUnit = State(initialValue: parseMedicationDoseUnit(medication.dosage))
        _timesTaken = State(initialValue: parseMedicationTimesTaken(medication.schedule))
        _frequency = State(initialValue: parseMedicationFrequency(medication.schedule))
        _startDate = State(initialValue: medication.startDate)
        _notes = State(initialValue: medication.notes)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Medication", text: $name)
                TextField("Dose Amount", text: $doseAmount)
                    .keyboardType(.decimalPad)
                Picker("Unit", selection: $doseUnit) {
                    ForEach(MedicationDoseUnit.allCases) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }
                Stepper(value: $timesTaken, in: 1...12) {
                    Text("\(timesTaken) \(timesTaken == 1 ? "time" : "times")")
                }
                Picker("Frequency", selection: $frequency) {
                    ForEach(MedicationFrequency.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                DatePicker("Start", selection: $startDate, displayedComponents: .date)
                TextField("Notes", text: $notes, axis: .vertical)

                centeredSaveButton("Update Medication") {
                    Button("Update Medication") {
                        medication.name = name
                        medication.dosage = "\(doseAmount.trimmingCharacters(in: .whitespacesAndNewlines)) \(doseUnit.rawValue)"
                        medication.schedule = "\(timesTaken) \(timesTaken == 1 ? "time" : "times") \(frequency.rawValue)"
                        medication.startDate = startDate
                        medication.notes = notes
                        try? modelContext.save()
                        dismissKeyboard()
                        dismiss()
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        doseAmount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
            .navigationTitle("Edit Medication")
        }
    }
}

private struct VitalEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let vital: VitalEntry
    let healthKitManager: HealthKitManager

    @State private var kind: VitalKind
    @State private var primaryValue: String
    @State private var secondaryValue: String
    @State private var recordedAt: Date
    @State private var notes: String
    @State private var syncToHealth: Bool

    init(vital: VitalEntry, healthKitManager: HealthKitManager) {
        self.vital = vital
        self.healthKitManager = healthKitManager
        _kind = State(initialValue: vital.kind)
        _primaryValue = State(initialValue: String(vital.primaryValue))
        _secondaryValue = State(initialValue: vital.secondaryValue.map { String($0) } ?? "")
        _recordedAt = State(initialValue: vital.recordedAt)
        _notes = State(initialValue: vital.notes)
        _syncToHealth = State(initialValue: vital.syncState != .localOnly)
    }

    var body: some View {
        NavigationStack {
            Form {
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

                centeredSaveButton("Update Vital") {
                    Button("Update Vital") {
                        guard let first = Double(primaryValue) else {
                            return
                        }

                        vital.kind = kind
                        vital.primaryValue = first
                        vital.secondaryValue = kind.usesSecondaryValue ? Double(secondaryValue) : nil
                        vital.recordedAt = recordedAt
                        vital.notes = notes
                        vital.syncState = syncToHealth ? .pending : .localOnly
                        try? modelContext.save()

                        if syncToHealth {
                            Task {
                                await healthKitManager.syncVital(vital)
                                try? modelContext.save()
                            }
                        }

                        dismissKeyboard()
                        dismiss()
                    }
                    .disabled(primaryValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Edit Vital")
        }
    }
}

private struct ProcedureEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let procedure: ProcedureEntry

    @State private var title: String
    @State private var performedOn: Date
    @State private var facility: String
    @State private var notes: String

    init(procedure: ProcedureEntry) {
        self.procedure = procedure
        _title = State(initialValue: procedure.title)
        _performedOn = State(initialValue: procedure.performedOn)
        _facility = State(initialValue: procedure.facility)
        _notes = State(initialValue: procedure.notes)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Procedure", text: $title)
                DatePicker("Date", selection: $performedOn, displayedComponents: .date)
                TextField("Facility", text: $facility)
                TextField("Notes", text: $notes, axis: .vertical)

                centeredSaveButton("Update Procedure") {
                    Button("Update Procedure") {
                        procedure.title = title
                        procedure.performedOn = performedOn
                        procedure.facility = facility
                        procedure.notes = notes
                        try? modelContext.save()
                        dismissKeyboard()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Edit Procedure")
        }
    }
}

private struct AllergyEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let allergy: AllergyEntry

    @State private var allergen: String
    @State private var reaction: String
    @State private var severity: String
    @State private var diagnosedOn: Date
    @State private var notes: String

    init(allergy: AllergyEntry) {
        self.allergy = allergy
        _allergen = State(initialValue: allergy.allergen)
        _reaction = State(initialValue: allergy.reaction)
        _severity = State(initialValue: allergy.severity)
        _diagnosedOn = State(initialValue: allergy.diagnosedOn)
        _notes = State(initialValue: allergy.notes)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Allergen", text: $allergen)
                TextField("Reaction", text: $reaction)
                TextField("Severity", text: $severity)
                DatePicker("Diagnosed", selection: $diagnosedOn, displayedComponents: .date)
                TextField("Notes", text: $notes, axis: .vertical)

                centeredSaveButton("Update Allergy") {
                    Button("Update Allergy") {
                        allergy.allergen = allergen
                        allergy.reaction = reaction
                        allergy.severity = severity
                        allergy.diagnosedOn = diagnosedOn
                        allergy.notes = notes
                        try? modelContext.save()
                        dismissKeyboard()
                        dismiss()
                    }
                    .disabled(allergen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Edit Allergy")
        }
    }
}

private struct DoctorEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let doctor: DoctorEntry

    @StateObject private var addressSearch = AddressSearchCompleter()
    @State private var name: String
    @State private var specialty: String
    @State private var hospital: String
    @State private var officeAddress: String
    @State private var phoneNumber: String
    @State private var emailAddress: String
    @State private var notes: String

    init(doctor: DoctorEntry) {
        self.doctor = doctor
        _name = State(initialValue: doctor.name)
        _specialty = State(initialValue: doctor.specialty)
        _hospital = State(initialValue: doctor.hospital)
        _officeAddress = State(initialValue: doctor.officeAddress)
        _phoneNumber = State(initialValue: doctor.phoneNumber)
        _emailAddress = State(initialValue: doctor.emailAddress)
        _notes = State(initialValue: doctor.notes)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Doctor Name", text: $name)
                TextField("Specialty", text: $specialty)
                TextField("Hospital", text: $hospital)
                TextField("Office Address", text: $officeAddress, axis: .vertical)
                    .onChange(of: officeAddress) { _, _ in
                        addressSearch.clear()
                    }
                Button {
                    dismissKeyboard()
                    addressSearch.search(query: officeAddress)
                } label: {
                    Label("Search Address", systemImage: "magnifyingglass")
                }
                .buttonStyle(.bordered)
                .disabled(officeAddressSearchQuery.isEmpty)
                if !addressSearch.results.isEmpty {
                    ForEach(addressSearch.results, id: \.self) { completion in
                        Button {
                            officeAddress = addressSearch.combinedAddress(for: completion)
                            addressSearch.clear()
                            dismissKeyboard()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(completion.title)
                                    .foregroundStyle(.primary)
                                if !completion.subtitle.isEmpty {
                                    Text(completion.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                DoctorAddressMap(address: officeAddress)
                TextField("Phone Number", text: $phoneNumber)
                    .keyboardType(.phonePad)
                TextField("Email", text: $emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Notes", text: $notes, axis: .vertical)

                centeredSaveButton("Update Doctor") {
                    Button("Update Doctor") {
                        doctor.name = name
                        doctor.specialty = specialty
                        doctor.hospital = hospital
                        doctor.officeAddress = officeAddress
                        doctor.phoneNumber = phoneNumber
                        doctor.emailAddress = emailAddress
                        doctor.notes = notes
                        try? modelContext.save()
                        dismissKeyboard()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Edit Doctor")
        }
    }

    private var officeAddressSearchQuery: String {
        officeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct AppointmentEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let appointment: AppointmentEntry
    let eventKitManager: EventKitManager

    @State private var title: String
    @State private var scheduledFor: Date
    @State private var clinician: String
    @State private var location: String
    @State private var notes: String
    @State private var syncToCalendar: Bool

    init(appointment: AppointmentEntry, eventKitManager: EventKitManager) {
        self.appointment = appointment
        self.eventKitManager = eventKitManager
        _title = State(initialValue: appointment.title)
        _scheduledFor = State(initialValue: appointment.scheduledFor)
        _clinician = State(initialValue: appointment.clinician)
        _location = State(initialValue: appointment.location)
        _notes = State(initialValue: appointment.notes)
        _syncToCalendar = State(initialValue: appointment.syncState != .localOnly)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Appointment", text: $title)
                DatePicker("Scheduled", selection: $scheduledFor)
                TextField("Clinician", text: $clinician)
                TextField("Location", text: $location)
                TextField("Notes", text: $notes, axis: .vertical)
                Toggle("Sync to Calendar", isOn: $syncToCalendar)

                centeredSaveButton("Update Appointment") {
                    Button("Update Appointment") {
                        appointment.title = title
                        appointment.scheduledFor = scheduledFor
                        appointment.clinician = clinician
                        appointment.location = location
                        appointment.notes = notes
                        appointment.syncState = syncToCalendar ? .pending : .localOnly
                        try? modelContext.save()

                        if syncToCalendar {
                            Task {
                                await eventKitManager.createOrUpdateEvent(for: appointment, in: modelContext)
                            }
                        }

                        dismissKeyboard()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Edit Appointment")
        }
    }
}

private struct DoctorRecordCard: View {
    let doctor: DoctorEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(doctor.name)
                .font(.headline)

            if !doctor.specialty.isEmpty {
                Text(doctor.specialty)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if !doctor.hospital.isEmpty {
                Label(doctor.hospital, systemImage: "building.2")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !doctor.officeAddress.isEmpty {
                Label(doctor.officeAddress, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                DoctorAddressMap(address: doctor.officeAddress)
            }

            if !doctor.phoneNumber.isEmpty {
                Label(doctor.phoneNumber, systemImage: "phone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !doctor.emailAddress.isEmpty {
                Label(doctor.emailAddress, systemImage: "envelope")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DoctorAddressMap: View {
    let address: String

    @State private var position: MapCameraPosition = .automatic
    @State private var coordinate: CLLocationCoordinate2D?

    var body: some View {
        Group {
            if let coordinate {
                Map(position: $position) {
                    Marker(address, coordinate: coordinate)
                }
                .frame(height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if !trimmedAddress.isEmpty {
                ContentUnavailableView {
                    Label("Map Unavailable", systemImage: "map")
                } description: {
                    Text("The address could not be located.")
                }
            }
        }
        .task(id: trimmedAddress) {
            await geocodeAddress()
        }
    }

    private var trimmedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func geocodeAddress() async {
        guard !trimmedAddress.isEmpty else {
            coordinate = nil
            position = .automatic
            return
        }

        guard let request = MKGeocodingRequest(addressString: trimmedAddress) else {
            coordinate = nil
            return
        }

        let mapItems = await request.mapItems()
        if let location = mapItems.first?.location.coordinate {
            coordinate = location
            position = .region(
                MKCoordinateRegion(
                    center: location,
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                )
            )
        } else {
            coordinate = nil
        }
    }
}

private extension MKGeocodingRequest {
    func mapItems() async -> [MKMapItem] {
        await withCheckedContinuation { continuation in
            getMapItems { items, _ in
                continuation.resume(returning: items ?? [])
            }
        }
    }
}

@MainActor
private final class AddressSearchCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var results: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
    }

    func search(query: String) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery.isEmpty {
            clear()
            return
        }

        completer.queryFragment = trimmedQuery
    }

    func clear() {
        results = []
        completer.queryFragment = ""
    }

    func combinedAddress(for completion: MKLocalSearchCompletion) -> String {
        [completion.title, completion.subtitle]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor in
            results = completer.results
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            results = []
        }
    }
}

private struct AppLockOverlay: View {
    let isAuthenticating: Bool
    let errorMessage: String?
    let unlockAction: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.tint)

                Text("Serpent Health Locked")
                    .font(.title3.weight(.semibold))

                Text("Use Face ID, Touch ID, or your device passcode to open your records.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button(isAuthenticating ? "Unlocking..." : "Unlock") {
                    unlockAction()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isAuthenticating)
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(24)
        }
    }
}

private extension LAContext {
    func evaluateDeviceOwnerAuthentication(reason: String) async throws -> Bool {
        var authError: NSError?
        guard canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            throw authError ?? LAError(.biometryNotAvailable)
        }

        return try await withCheckedThrowingContinuation { continuation in
            evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: success)
                }
            }
        }
    }
}

private func parseMedicationDoseAmount(_ dosage: String) -> String {
    dosage.split(separator: " ").first.map(String.init) ?? ""
}

private func parseMedicationDoseUnit(_ dosage: String) -> MedicationDoseUnit {
    guard let rawValue = dosage.split(separator: " ").dropFirst().first else {
        return .mg
    }

    return MedicationDoseUnit(rawValue: String(rawValue)) ?? .mg
}

private func parseMedicationTimesTaken(_ schedule: String) -> Int {
    Int(schedule.split(separator: " ").first ?? "") ?? 1
}

private func parseMedicationFrequency(_ schedule: String) -> MedicationFrequency {
    MedicationFrequency.allCases.first(where: { schedule.contains($0.rawValue) }) ?? .daily
}

private func centeredSaveButton<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
    HStack {
        Spacer()
        content()
        Spacer()
    }
    .id(id)
}

private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
            ClinicalRecordEntry.self,
            DoctorEntry.self
        ], inMemory: true)
}
