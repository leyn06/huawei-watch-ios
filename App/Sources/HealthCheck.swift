// Answers one question: does Apple Health work in this install? HealthKit needs
// an entitlement that some sideloading tools drop when they re-sign the app
// (see App/README.md). This only asks for the permission sheet; it writes and
// reads no health data.
//
// Licensed under the GNU Affero General Public License v3.0 or later. See /LICENSE.

import Foundation
import HealthKit

enum HealthCheck {
    private static let store = HKHealthStore()

    /// Calls `report` on the main queue, once per finding.
    static func run(report: @escaping (String) -> Void) {
        report("Apple Santé : \(profileSummary())")
        guard HKHealthStore.isHealthDataAvailable(),
              let steps = HKObjectType.quantityType(forIdentifier: .stepCount),
              let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            report("Apple Santé : indisponible sur cet appareil")
            return
        }
        store.requestAuthorization(toShare: [steps, heartRate], read: nil) { _, error in
            DispatchQueue.main.async {
                if let error {
                    report("Apple Santé : échec, \(error.localizedDescription)")
                } else {
                    report("Apple Santé : accessible (pas : \(describe(steps)), "
                        + "fréquence cardiaque : \(describe(heartRate)))")
                }
            }
        }
    }

    private static func describe(_ type: HKObjectType) -> String {
        switch store.authorizationStatus(for: type) {
        case .sharingAuthorized: return "écriture autorisée"
        case .sharingDenied: return "écriture refusée"
        default: return "non décidé"
        }
    }

    /// Whether the signing profile grants HealthKit. The profile itself is never
    /// logged, since it contains identifiers.
    private static func profileSummary() -> String {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? Data(contentsOf: url) else {
            return "profil de signature introuvable"
        }
        return profile.range(of: Data("com.apple.developer.healthkit".utf8)) == nil
            ? "le profil de signature ne contient pas HealthKit"
            : "le profil de signature contient HealthKit"
    }
}
