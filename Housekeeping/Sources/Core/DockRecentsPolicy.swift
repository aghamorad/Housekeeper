import Foundation

/// Pure rule for keeping a menu-bar-only app out of the Dock's "Recent
/// Applications" list.
///
/// macOS records every launched app there independently of its activation
/// policy, so the app's own tile has to be filtered out of the Dock's
/// `recent-apps` preference. The filtering is kept separate from the
/// preference write so it can be covered by a unit test.
enum DockRecentsPolicy {
    static func filteredRecentApps(
        _ tiles: [[String: Any]],
        bundleIdentifier: String,
        appPath: String
    ) -> [[String: Any]] {
        let wanted = URL(fileURLWithPath: appPath)
            .resolvingSymlinksInPath().standardizedFileURL.path
        return tiles.filter { tile in
            let data = tile["tile-data"] as? [String: Any] ?? [:]
            if (data["bundle-identifier"] as? String) == bundleIdentifier { return false }
            if let file = data["file-data"] as? [String: Any],
               let raw = file["_CFURLString"] as? String,
               let url = URL(string: raw) {
                let normalized = url.standardizedFileURL.resolvingSymlinksInPath()
                if normalized.path == wanted { return false }
            }
            return true
        }
    }
}
