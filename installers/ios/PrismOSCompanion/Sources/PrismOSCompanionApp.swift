import SwiftUI

@main
struct PrismOSCompanionApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section("PrismOS v0.1.0 — Zero Ads") {
                        Label("OS-Level AdBlock: Local DNS Sinkhole", systemImage: "shield.checkmark.fill")
                        Label("OpenHarmony (.hap) Registry", systemImage: "shippingbox.fill")
                        Label("Android / iOS / PC App Bridges", systemImage: "square.grid.2x2.fill")
                    }
                    Section("Run Full PrismOS ISO on iPhone") {
                        Text("Import prismos-0.1.0-hybrid.iso into UTM with StikJIT (x86_64, 512 MB RAM) to boot the full Linux 7.0 PrismOS kernel locally.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("PrismOS")
            }
        }
    }
}
