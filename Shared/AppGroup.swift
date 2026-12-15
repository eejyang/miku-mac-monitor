import Foundation
import Security

enum AppGroup {
    // Local builds can retain the group used by an earlier signed installation.
    static let identifier: String = {
        if let task = SecTaskCreateFromSelf(nil),
           let groups = SecTaskCopyValueForEntitlement(
               task, "com.apple.security.application-groups" as CFString, nil
           ) as? [String], let first = groups.first(where: { !$0.isEmpty }) {
            return first
        }
        return "25X5LNW6BS.local.mikutools.monitor"
    }()

    static let defaults = UserDefaults(suiteName: identifier)
}
