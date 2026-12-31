import Foundation
import Security
import UserNotifications

@MainActor
final class CommandCompletionAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CommandCompletionAlerts()
    nonisolated static let enabledKey = "commandCompletionAlerts"
    nonisolated static let thresholdKey = "commandCompletionAlertThreshold"
    nonisolated static let defaultThreshold = 30

    private struct Target: Hashable {
        let pane: UUID
        let session: UUID
    }

    private static let prefix = "newterm.command-completion."
    private var center: UNUserNotificationCenter?
    private var issued = [Target: String]()
    var onOpen: ((UUID, UUID) -> Void)?
    #if NEWTERM_SMOKE
        var testDelivery: ((UNNotificationRequest) -> Void)?
    #endif

    nonisolated static func shouldNotify(elapsed: TimeInterval, isAway: Bool, enabled: Bool, threshold: Int)
        -> Bool
    {
        enabled && isAway && elapsed.isFinite && elapsed >= Double(max(0, threshold))
    }

    func start() {
        guard center == nil, Self.isSignedApplication else { return }
        let center = UNUserNotificationCenter.current()
        self.center = center
        center.delegate = self
        Task { [weak self] in
            let delivered = await center.deliveredNotifications()
            let pending = await center.pendingNotificationRequests()
            guard let self else { return }
            // A new process cannot reopen an earlier process's panes.
            let active = Set(self.issued.values)
            let obsolete = (delivered.map(\.request.identifier) + pending.map(\.identifier)).filter {
                $0.hasPrefix(Self.prefix) && !active.contains($0)
            }
            self.remove(obsolete)
        }
    }

    func requestPermission() async -> Bool {
        start()
        guard let center else { return false }
        return (try? await center.requestAuthorization(options: [.alert])) == true
    }

    func authorized() async -> Bool {
        start()
        guard let center else { return false }
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    func completed(
        paneID: UUID, sessionID: UUID, elapsed: TimeInterval, status: Int, isAway: Bool, enabled: Bool,
        threshold: Int, tabNumber: Int? = nil, paneNumber: Int? = nil
    ) {
        guard Self.shouldNotify(elapsed: elapsed, isAway: isAway, enabled: enabled, threshold: threshold)
        else { return }
        #if !NEWTERM_SMOKE
            guard let center else { return }
        #endif
        let target = Target(pane: paneID, session: sessionID)
        if let previous = issued[target] { remove([previous]) }
        let id = Self.prefix + UUID().uuidString
        issued[target] = id

        let content = UNMutableNotificationContent()
        content.title = status == 0 ? "Terminal command completed" : "Terminal command failed"
        let duration = Duration.seconds(elapsed).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .narrow))
        if let tabNumber, let paneNumber {
            content.body = "Tab \(tabNumber), pane \(paneNumber) · \(duration)"
        } else {
            content.body = "Finished after \(duration). Open NewTerm to view the terminal."
        }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        #if NEWTERM_SMOKE
            testDelivery?(request)
        #else
            center.add(request) { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    if self.issued[target] != id || error != nil {
                        self.remove([id])
                        if self.issued[target] == id { self.issued.removeValue(forKey: target) }
                    }
                }
            }
        #endif
    }

    func invalidate(paneID: UUID, sessionID: UUID) {
        let target = Target(pane: paneID, session: sessionID)
        if let id = issued.removeValue(forKey: target) { remove([id]) }
    }

    func disable() {
        let ids = Array(issued.values)
        issued.removeAll()
        remove(ids)
    }

    private func remove(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center?.removePendingNotificationRequests(withIdentifiers: ids)
        center?.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private static var isSignedApplication: Bool {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            return false
        }
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], nil) == errSecSuccess
    }

    // The opaque request ID only resolves while its originating shell exists.
    func open(requestID: String) {
        guard let target = issued.first(where: { $0.value == requestID })?.key else { return }
        invalidate(paneID: target.pane, sessionID: target.session)
        onOpen?(target.pane, target.session)
    }

    private func foregroundOptions(for requestID: String) -> UNNotificationPresentationOptions {
        guard issued.values.contains(requestID) else { return [] }
        return [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await open(requestID: response.notification.request.identifier)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        await foregroundOptions(for: notification.request.identifier)
    }
}
