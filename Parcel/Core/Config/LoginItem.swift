import ServiceManagement

/// Needs no extra permission. Registration is tied to the bundle path, so from `build/Debug/`
/// it may show `.requiresApproval` or drop after a rebuild.
enum LoginItem {
    /// `.requiresApproval` and `.notFound` count as disabled.
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Throws for e.g. an unsigned bundle or invalid path.
    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
