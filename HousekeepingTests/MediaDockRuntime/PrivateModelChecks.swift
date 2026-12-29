import Foundation
import SwiftUI

/// Isolated generic diagnostic privacy; no media-source requests, account data, or command execution.
@main struct PrivateModelChecks {
    @MainActor static func main() {
        let suite = "MediaStudio-generic-fixture-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        let model = AppModel(defaults: defaults, allowMachineProbes: false)
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "PASS" : "FAIL") \(name)")
            if !ok { failures += 1 }
        }
        let marker = "QA-synthetic-profile"
        model.browserProfileDirectory = marker
        model.refreshDependencies()
        model.refreshBrowserAccess()
        let summary = model.diagnosticSummary()
        check("diagnostic excludes synthetic profile and app filesystem path", !summary.contains(marker) && !summary.contains(Bundle.main.bundleURL.path))
        check("isolated model did not probe browser or dependencies", model.browserAccessState == nil && !model.isScanning)
        defaults.removePersistentDomain(forName: suite)
        exit(failures == 0 ? 0 : 1)
    }
}
