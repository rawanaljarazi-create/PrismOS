import SwiftUI

// PrismOS iOS Sideload Companion (AltStore / SideStore / StikJIT)
// Honest sandbox note: iOS does not allow one app to boot a second kernel or run other apps' binaries.
// This companion connects to a PrismOS Linux node or local FOSS/emulated library with zero ads.
@main
struct VesperCompanionApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text("PrismOS Mobile OS")
                    .font(.title2.bold())
                Text("iOS Companion Shell • Zero Ads • Owned & FOSS Games Only")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Divider()
                Label("OS-Level AdBlock: Local DNS Sinkhole", systemImage: "shield.checkmark")
                Label("OpenHarmony (.hap) Registry", systemImage: "shippingbox")
                Label("Owned PC / Android / FOSS Library", systemImage: "gamecontroller")
            }
            .padding()
        }
    }
}
