//
//  HealthKitManager.swift
//  serpent-health
//
//  Created by Codex.
//

import Foundation
import HealthKit
import Observation
import SwiftData
import WorkoutKit

@MainActor
@Observable
final class HealthKitManager {
    struct Snapshot {
        var steps: Int = 0
        var activeEnergy: String = "--"
        var restingHeartRate: String = "--"
        var sleep: String = "--"
        var weeklyWorkoutCount: Int = 0
        var weeklyWorkoutDuration: String = "--"
        var weeklyWorkoutEnergy: String = "--"
        var weeklyWorkoutDistance: String = "--"
    }

    struct WorkoutRecord: Identifiable {
        let id: String
        let title: String
        let endedAt: Date
        let duration: String
        let energy: String
        let distance: String
    }

    private struct WorkoutInsights {
        let records: [WorkoutRecord]
        let weeklyWorkoutCount: Int
        let weeklyWorkoutDuration: String
        let weeklyWorkoutEnergy: String
        let weeklyWorkoutDistance: String
    }

    private let healthStore = HKHealthStore()
    private let calendar = Calendar.current

    var snapshot = Snapshot()
    var isAuthorized = false
    var isLoading = false
    var errorMessage: String?
    var lastUpdated: Date?
    var lastImportSummary: String?
    var recentWorkouts: [WorkoutRecord] = []
    var workoutSchedulingSupported = false
    var workoutSchedulingAuthorized = false
    var lastWorkoutPlanDate: Date?

    var canRequestAuthorization: Bool {
        HKHealthStore.isHealthDataAvailable() && !isLoading && !isAuthorized
    }

    var canRefresh: Bool {
        HKHealthStore.isHealthDataAvailable() && !isLoading && isAuthorized
    }

    var supportsClinicalRecords: Bool {
        HKHealthStore.isHealthDataAvailable() && healthStore.supportsHealthRecords()
    }

    var workoutSchedulingStatusTitle: String {
        guard workoutSchedulingSupported else {
            return "Workout scheduling unavailable"
        }

        return workoutSchedulingAuthorized ? "Workout scheduling connected" : "Workout scheduling not connected"
    }

    var workoutSchedulingStatusMessage: String {
        guard workoutSchedulingSupported else {
            return "WorkoutKit scheduling is not supported on this device."
        }

        if workoutSchedulingAuthorized {
            return "You can open a suggested workout in Workout and schedule it for Apple Watch."
        }

        return "Authorize workout scheduling to place suggested sessions in Workout on Apple Watch."
    }

    var statusTitle: String {
        if !HKHealthStore.isHealthDataAvailable() {
            return "Health data unavailable"
        }

        if isLoading {
            return "Working with Apple Health"
        }

        if isAuthorized {
            return supportsClinicalRecords ? "Health and records connected" : "Health connected"
        }

        return "Apple Health not connected"
    }

    var statusMessage: String {
        if !HKHealthStore.isHealthDataAvailable() {
            return "This device does not provide a writable HealthKit store."
        }

        if isLoading {
            return "Refreshing metrics, syncing vitals, or importing clinical records."
        }

        if isAuthorized {
            if supportsClinicalRecords {
                return "Local meds, procedures, and appointments stay in the app. Supported vitals sync to HealthKit, and clinical records can be imported from Apple Health."
            }

            return "Supported vitals can sync to Apple Health. Clinical records are not available on this device."
        }

        return "Authorize Apple Health to read dashboard metrics, import clinical records when available, and save supported vitals."
    }

    var statusSymbol: String {
        if !HKHealthStore.isHealthDataAvailable() {
            return "exclamationmark.triangle.fill"
        }

        if isLoading {
            return "arrow.triangle.2.circlepath.circle.fill"
        }

        if isAuthorized {
            return "cross.case.fill"
        }

        return "lock.circle.fill"
    }

    func loadIfPossible() async {
        await refreshWorkoutSchedulingStatus()

        guard HKHealthStore.isHealthDataAvailable() else {
            return
        }

        do {
            let status = try await healthStore.statusForAuthorizationRequest(
                toShare: shareTypes,
                read: readTypes
            )

            if status == .unnecessary {
                isAuthorized = true
                await refresh()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            try await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
            isAuthorized = true
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    func refresh() async {
        guard HKHealthStore.isHealthDataAvailable(), isAuthorized else {
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            async let steps = fetchTodayStepCount()
            async let activeEnergy = fetchTodayActiveEnergy()
            async let restingHeartRate = fetchLatestRestingHeartRate()
            async let sleep = fetchLatestSleepSession()
            async let workoutInsightsTask = fetchWorkoutInsights()

            let workoutInsights = try await workoutInsightsTask

            snapshot = Snapshot(
                steps: try await steps,
                activeEnergy: try await activeEnergy,
                restingHeartRate: try await restingHeartRate,
                sleep: try await sleep,
                weeklyWorkoutCount: workoutInsights.weeklyWorkoutCount,
                weeklyWorkoutDuration: workoutInsights.weeklyWorkoutDuration,
                weeklyWorkoutEnergy: workoutInsights.weeklyWorkoutEnergy,
                weeklyWorkoutDistance: workoutInsights.weeklyWorkoutDistance
            )
            recentWorkouts = workoutInsights.records
            lastUpdated = .now
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    func syncVital(_ vital: VitalEntry) async {
        guard HKHealthStore.isHealthDataAvailable() else {
            vital.syncState = .failed
            errorMessage = "HealthKit is unavailable on this device."
            return
        }

        if !isAuthorized {
            await requestAuthorization()
        }

        guard isAuthorized else {
            vital.syncState = .failed
            return
        }

        do {
            let sample = try sampleForVital(vital)
            _ = try await healthStore.save(sample)
            vital.syncState = .synced
            lastUpdated = .now
        } catch {
            vital.syncState = .failed
            errorMessage = error.localizedDescription
        }
    }

    func importClinicalRecords(into modelContext: ModelContext) async {
        guard supportsClinicalRecords else {
            errorMessage = "Clinical records are not available on this device."
            return
        }

        if !isAuthorized {
            await requestAuthorization()
        }

        guard isAuthorized else {
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            let importedMedicationCount = try await importMedicationRecords(into: modelContext)
            let importedProcedureCount = try await importProcedureRecords(into: modelContext)
            let importedVitalCount = try await importVitalSignRecords(into: modelContext)

            lastImportSummary = "\(importedMedicationCount) meds, \(importedProcedureCount) procedures, \(importedVitalCount) clinical vitals imported"
            lastUpdated = .now
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    func requestWorkoutSchedulingAuthorization() async {
        guard #available(iOS 17.0, *), WorkoutScheduler.isSupported else {
            errorMessage = "Workout scheduling is unavailable on this device."
            workoutSchedulingSupported = false
            workoutSchedulingAuthorized = false
            return
        }

        let status = await WorkoutScheduler.shared.requestAuthorization()
        workoutSchedulingSupported = true
        workoutSchedulingAuthorized = status == .authorized

        if status != .authorized {
            errorMessage = "Workout scheduling permission was not granted."
        }
    }

    func scheduleSuggestedWorkout(at date: Date) async {
        guard #available(iOS 17.0, *), WorkoutScheduler.isSupported else {
            errorMessage = "Workout scheduling is unavailable on this device."
            workoutSchedulingSupported = false
            workoutSchedulingAuthorized = false
            return
        }

        if !workoutSchedulingAuthorized {
            await requestWorkoutSchedulingAuthorization()
        }

        guard workoutSchedulingAuthorized else {
            return
        }

        do {
            let plan = try suggestedWorkoutPlan()
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            await WorkoutScheduler.shared.schedule(plan, at: components)
            lastWorkoutPlanDate = date
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.restingHeartRate),
            HKCategoryType(.sleepAnalysis),
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
            HKQuantityType(.oxygenSaturation),
            HKQuantityType(.respiratoryRate),
            HKQuantityType(.bodyTemperature),
            HKQuantityType(.bodyMass),
            HKQuantityType(.bloodPressureSystolic),
            HKQuantityType(.bloodPressureDiastolic)
        ]

        if let medicationType = HKObjectType.clinicalType(forIdentifier: .medicationRecord) {
            types.insert(medicationType)
        }

        if let procedureType = HKObjectType.clinicalType(forIdentifier: .procedureRecord) {
            types.insert(procedureType)
        }

        if let vitalType = HKObjectType.clinicalType(forIdentifier: .vitalSignRecord) {
            types.insert(vitalType)
        }

        return types
    }

    private var shareTypes: Set<HKSampleType> {
        [
            HKQuantityType(.heartRate),
            HKQuantityType(.oxygenSaturation),
            HKQuantityType(.respiratoryRate),
            HKQuantityType(.bodyTemperature),
            HKQuantityType(.bodyMass),
            HKQuantityType(.bloodPressureSystolic),
            HKQuantityType(.bloodPressureDiastolic)
        ]
    }

    private func fetchTodayStepCount() async throws -> Int {
        let type = HKQuantityType(.stepCount)
        let predicate = HKSamplePredicate.quantitySample(type: type, predicate: todayPredicate)
        let descriptor = HKStatisticsQueryDescriptor(predicate: predicate, options: .cumulativeSum)
        let value = try await descriptor.result(for: healthStore)?
            .sumQuantity()?
            .doubleValue(for: .count()) ?? 0

        return Int(value.rounded())
    }

    private func fetchTodayActiveEnergy() async throws -> String {
        let type = HKQuantityType(.activeEnergyBurned)
        let predicate = HKSamplePredicate.quantitySample(type: type, predicate: todayPredicate)
        let descriptor = HKStatisticsQueryDescriptor(predicate: predicate, options: .cumulativeSum)
        let value = try await descriptor.result(for: healthStore)?
            .sumQuantity()?
            .doubleValue(for: .largeCalorie()) ?? 0

        return value.formatted(.number.precision(.fractionLength(0))) + " kcal"
    }

    private func fetchLatestRestingHeartRate() async throws -> String {
        let type = HKQuantityType(.restingHeartRate)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )

        guard let sample = try await descriptor.result(for: healthStore).first else {
            return "--"
        }

        let value = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        return value.formatted(.number.precision(.fractionLength(0))) + " bpm"
    }

    private func fetchLatestSleepSession() async throws -> String {
        let type = HKCategoryType(.sleepAnalysis)
        let startDate = calendar.date(byAdding: .day, value: -7, to: .now)
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: .now, options: [.strictEndDate])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 20
        )

        let samples = try await descriptor.result(for: healthStore)
        let asleepSample = samples.first(where: Self.isAsleepSample)

        guard let asleepSample else {
            return "--"
        }

        let duration = asleepSample.endDate.timeIntervalSince(asleepSample.startDate) / 3600
        return duration.formatted(.number.precision(.fractionLength(1))) + " hr"
    }

    private func fetchWorkoutInsights() async throws -> WorkoutInsights {
        let startDate = calendar.date(byAdding: .day, value: -30, to: .now)
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: .now, options: [.strictStartDate])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 30
        )

        let workouts = try await descriptor.result(for: healthStore)
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: .now) ?? .distantPast
        let weeklyWorkouts = workouts.filter { $0.endDate >= weekAgo }
        let weeklyDurationHours = weeklyWorkouts.reduce(0.0) { $0 + ($1.duration / 3600) }
        let weeklyEnergy = weeklyWorkouts.reduce(0.0) { partialResult, workout in
            partialResult + (Self.workoutEnergyQuantity(for: workout)?.doubleValue(for: .largeCalorie()) ?? 0)
        }
        let weeklyDistance = weeklyWorkouts.reduce(0.0) { partialResult, workout in
            partialResult + (workout.totalDistance?.doubleValue(for: .mile()) ?? 0)
        }

        let records = workouts.prefix(8).map { workout in
            WorkoutRecord(
                id: "\(workout.uuid.uuidString)-\(workout.endDate.timeIntervalSinceReferenceDate)",
                title: Self.workoutTitle(for: workout.workoutActivityType),
                endedAt: workout.endDate,
                duration: Self.formattedWorkoutDuration(workout.duration),
                energy: Self.formattedWorkoutEnergy(Self.workoutEnergyQuantity(for: workout)),
                distance: Self.formattedWorkoutDistance(workout.totalDistance)
            )
        }

        return WorkoutInsights(
            records: records,
            weeklyWorkoutCount: weeklyWorkouts.count,
            weeklyWorkoutDuration: weeklyDurationHours > 0 ? weeklyDurationHours.formatted(.number.precision(.fractionLength(1))) + " hr" : "--",
            weeklyWorkoutEnergy: weeklyEnergy > 0 ? weeklyEnergy.formatted(.number.precision(.fractionLength(0))) + " kcal" : "--",
            weeklyWorkoutDistance: weeklyDistance > 0 ? weeklyDistance.formatted(.number.precision(.fractionLength(1))) + " mi" : "--"
        )
    }

    private func importMedicationRecords(into modelContext: ModelContext) async throws -> Int {
        guard let type = HKObjectType.clinicalType(forIdentifier: .medicationRecord) else {
            return 0
        }

        let descriptor = HKSampleQueryDescriptor(
            predicates: [.clinicalRecord(type: type)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 25
        )

        let records = try await descriptor.result(for: healthStore)
        let existing = try modelContext.fetch(FetchDescriptor<ClinicalRecordEntry>())
        var imported = 0

        for record in records where !containsRecord(record.displayName, source: record.sourceRevision.source.name, within: existing) {
            let clinicalEntry = ClinicalRecordEntry(
                category: "Medication",
                title: record.displayName,
                source: record.sourceRevision.source.name,
                importedAt: record.startDate,
                summary: "Imported from Apple Health clinical records."
            )
            modelContext.insert(clinicalEntry)

            let medicationEntry = MedicationEntry(
                name: record.displayName,
                dosage: "",
                schedule: "",
                startDate: record.startDate,
                notes: "Imported from Apple Health clinical records.",
                source: "Apple Health"
            )
            modelContext.insert(medicationEntry)
            imported += 1
        }

        try modelContext.save()
        return imported
    }

    private func importProcedureRecords(into modelContext: ModelContext) async throws -> Int {
        guard let type = HKObjectType.clinicalType(forIdentifier: .procedureRecord) else {
            return 0
        }

        let descriptor = HKSampleQueryDescriptor(
            predicates: [.clinicalRecord(type: type)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 25
        )

        let records = try await descriptor.result(for: healthStore)
        let existing = try modelContext.fetch(FetchDescriptor<ClinicalRecordEntry>())
        var imported = 0

        for record in records where !containsRecord(record.displayName, source: record.sourceRevision.source.name, within: existing) {
            let clinicalEntry = ClinicalRecordEntry(
                category: "Procedure",
                title: record.displayName,
                source: record.sourceRevision.source.name,
                importedAt: record.startDate,
                summary: "Imported from Apple Health clinical records."
            )
            modelContext.insert(clinicalEntry)

            let procedureEntry = ProcedureEntry(
                title: record.displayName,
                performedOn: record.startDate,
                facility: record.sourceRevision.source.name,
                notes: "Imported from Apple Health clinical records.",
                source: "Apple Health"
            )
            modelContext.insert(procedureEntry)
            imported += 1
        }

        try modelContext.save()
        return imported
    }

    private func importVitalSignRecords(into modelContext: ModelContext) async throws -> Int {
        guard let type = HKObjectType.clinicalType(forIdentifier: .vitalSignRecord) else {
            return 0
        }

        let descriptor = HKSampleQueryDescriptor(
            predicates: [.clinicalRecord(type: type)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 25
        )

        let records = try await descriptor.result(for: healthStore)
        let existing = try modelContext.fetch(FetchDescriptor<ClinicalRecordEntry>())
        var imported = 0

        for record in records where !containsRecord(record.displayName, source: record.sourceRevision.source.name, within: existing) {
            let clinicalEntry = ClinicalRecordEntry(
                category: "Vital Sign",
                title: record.displayName,
                source: record.sourceRevision.source.name,
                importedAt: record.startDate,
                summary: "Imported from Apple Health clinical records."
            )
            modelContext.insert(clinicalEntry)
            imported += 1
        }

        try modelContext.save()
        return imported
    }

    private func containsRecord(_ title: String, source: String, within existing: [ClinicalRecordEntry]) -> Bool {
        existing.contains { $0.title == title && $0.source == source }
    }

    @available(iOS 17.0, *)
    private func suggestedWorkoutPlan() throws -> WorkoutPlan {
        let goal = WorkoutGoal.time(30, .minutes)

        guard SingleGoalWorkout.supportsGoal(goal, activity: .walking, location: .outdoor) else {
            throw WorkoutPlanningError.unsupportedGoal
        }

        let workout = SingleGoalWorkout(activity: .walking, location: .outdoor, goal: goal)
        return WorkoutPlan(.goal(workout))
    }

    private func refreshWorkoutSchedulingStatus() async {
        guard #available(iOS 17.0, *), WorkoutScheduler.isSupported else {
            workoutSchedulingSupported = false
            workoutSchedulingAuthorized = false
            return
        }

        workoutSchedulingSupported = true
        workoutSchedulingAuthorized = await WorkoutScheduler.shared.authorizationState == .authorized
    }

    private func sampleForVital(_ vital: VitalEntry) throws -> HKSample {
        let startDate = vital.recordedAt
        let endDate = vital.recordedAt

        switch vital.kind {
        case .bloodPressure:
            guard let diastolic = vital.secondaryValue else {
                throw VitalSyncError.missingSecondaryValue
            }

            let systolicSample = HKQuantitySample(
                type: HKQuantityType(.bloodPressureSystolic),
                quantity: HKQuantity(unit: HKUnit.millimeterOfMercury(), doubleValue: vital.primaryValue),
                start: startDate,
                end: endDate
            )
            let diastolicSample = HKQuantitySample(
                type: HKQuantityType(.bloodPressureDiastolic),
                quantity: HKQuantity(unit: HKUnit.millimeterOfMercury(), doubleValue: diastolic),
                start: startDate,
                end: endDate
            )

            return HKCorrelation(
                type: HKCorrelationType(.bloodPressure),
                start: startDate,
                end: endDate,
                objects: [systolicSample, diastolicSample]
            )

        case .heartRate:
            return HKQuantitySample(
                type: HKQuantityType(.heartRate),
                quantity: HKQuantity(
                    unit: HKUnit.count().unitDivided(by: .minute()),
                    doubleValue: vital.primaryValue
                ),
                start: startDate,
                end: endDate
            )

        case .oxygenSaturation:
            return HKQuantitySample(
                type: HKQuantityType(.oxygenSaturation),
                quantity: HKQuantity(unit: .percent(), doubleValue: vital.primaryValue / 100),
                start: startDate,
                end: endDate
            )

        case .respiratoryRate:
            return HKQuantitySample(
                type: HKQuantityType(.respiratoryRate),
                quantity: HKQuantity(
                    unit: HKUnit.count().unitDivided(by: .minute()),
                    doubleValue: vital.primaryValue
                ),
                start: startDate,
                end: endDate
            )

        case .bodyTemperature:
            return HKQuantitySample(
                type: HKQuantityType(.bodyTemperature),
                quantity: HKQuantity(unit: .degreeFahrenheit(), doubleValue: vital.primaryValue),
                start: startDate,
                end: endDate
            )

        case .bodyMass:
            return HKQuantitySample(
                type: HKQuantityType(.bodyMass),
                quantity: HKQuantity(unit: .pound(), doubleValue: vital.primaryValue),
                start: startDate,
                end: endDate
            )
        }
    }

    private var todayPredicate: NSPredicate {
        let startOfDay = calendar.startOfDay(for: .now)
        return HKQuery.predicateForSamples(withStart: startOfDay, end: .now, options: [.strictStartDate])
    }

    private static func formattedWorkoutDuration(_ duration: TimeInterval) -> String {
        let hours = duration / 3600
        return hours.formatted(.number.precision(.fractionLength(1))) + " hr"
    }

    private static func formattedWorkoutEnergy(_ quantity: HKQuantity?) -> String {
        guard let quantity else {
            return "--"
        }

        let value = quantity.doubleValue(for: .largeCalorie())
        return value.formatted(.number.precision(.fractionLength(0))) + " kcal"
    }

    private static func formattedWorkoutDistance(_ quantity: HKQuantity?) -> String {
        guard let quantity else {
            return "--"
        }

        let value = quantity.doubleValue(for: .mile())
        return value.formatted(.number.precision(.fractionLength(1))) + " mi"
    }

    private static func workoutEnergyQuantity(for workout: HKWorkout) -> HKQuantity? {
        workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()
    }

    private static func workoutTitle(for activityType: HKWorkoutActivityType) -> String {
        switch activityType {
        case .walking:
            return "Walking"
        case .running:
            return "Running"
        case .cycling:
            return "Cycling"
        case .hiking:
            return "Hiking"
        case .traditionalStrengthTraining:
            return "Strength Training"
        case .functionalStrengthTraining:
            return "Functional Strength"
        case .yoga:
            return "Yoga"
        case .swimming:
            return "Swimming"
        default:
            return "Workout"
        }
    }

    private static func isAsleepSample(_ sample: HKCategorySample) -> Bool {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: sample.value) else {
            return false
        }

        switch value {
        case .asleep, .asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified:
            return true
        default:
            return false
        }
    }
}

private enum VitalSyncError: LocalizedError {
    case missingSecondaryValue

    var errorDescription: String? {
        switch self {
        case .missingSecondaryValue:
            return "Blood pressure requires both systolic and diastolic values."
        }
    }
}

private enum WorkoutPlanningError: LocalizedError {
    case unsupportedGoal

    var errorDescription: String? {
        switch self {
        case .unsupportedGoal:
            return "This device does not support the suggested workout goal."
        }
    }
}
