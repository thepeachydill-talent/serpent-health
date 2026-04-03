//
//  serpent_healthApp.swift
//  serpent-health
//
//  Created by Dillon Gonzalez on 3/24/26.
//

import SwiftData
import SwiftUI

@main
struct serpent_healthApp: App {
    private var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Item.self,
            MedicationEntry.self,
            VitalEntry.self,
            ProcedureEntry.self,
            AllergyEntry.self,
            AppointmentEntry.self,
            AppointmentHistoryEntry.self,
            ClinicalRecordEntry.self,
            DoctorEntry.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(nil)
        }
        .modelContainer(sharedModelContainer)
    }
}
