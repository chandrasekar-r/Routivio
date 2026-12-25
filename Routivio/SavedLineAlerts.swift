import Foundation
import Security
import SwiftUI
import UIKit
import UserNotifications

struct AlertWatchList: Codable {
    let stop: String
    let lines: [String]
}

@MainActor
final class SavedLineAlerts: NSObject, ObservableObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private static let endpointKey = "savedAlertEndpoint"
    private static let watchKey = "savedAlertWatch"
    private var registration: Task<Void, Never>?
    private var token: String?
    private var registrationFailed = false

    @Published var watch: AlertWatchList?
    @Published var endpoint = ""
    @Published private(set) var busy = false
    @Published var status = ""

    override init() {
        super.init()
        endpoint = UserDefaults.standard.string(forKey: Self.endpointKey) ?? ""
        watch = UserDefaults.standard.data(forKey: Self.watchKey)
            .flatMap { try? JSONDecoder().decode(AlertWatchList.self, from: $0) }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        if watch != nil { application.registerForRemoteNotifications() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
        // Refresh active enrollment after token rotation or app relaunch.
        if let watch, registration == nil {
            registration = Task {
                defer { registration = nil }
                do { try await put(watch, code: nil) }
                catch { status = error.localizedDescription }
            }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        registrationFailed = true
        if registration == nil { status = "This build could not register for push notifications." }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func enable(endpoint address: String, watchList: AlertWatchList, setupCode: String) {
        guard registration == nil else { return }
        guard Self.url(address) != nil else { status = "Enter the HTTPS address of the alerts Worker."; return }
        guard !watchList.lines.isEmpty else { status = "Choose at least one saved line."; return }
        if watch != nil && endpoint != address {
            status = "Turn off this watch list before changing the server."
            return
        }
        let previousEndpoint = endpoint
        let code = setupCode.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        status = "Registering for notifications…"
        endpoint = address
        registrationFailed = false
        registration = Task {
            defer { registration = nil; busy = false }
            do {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                    throw AlertError.message("Allow notifications in Settings to use saved-line alerts.")
                }
                if token == nil {
                    UIApplication.shared.registerForRemoteNotifications()
                    for _ in 0..<32 {
                        if token != nil || registrationFailed { break }
                        try await Task.sleep(for: .milliseconds(250))
                    }
                }
                guard token != nil else {
                    throw AlertError.message("Push registration is unavailable. Check your connection and the app’s push capability.")
                }
                try await put(watchList, code: code.isEmpty ? nil : code)
                watch = watchList
                UserDefaults.standard.set(endpoint, forKey: Self.endpointKey)
                UserDefaults.standard.set(try JSONEncoder().encode(watchList), forKey: Self.watchKey)
                status = "Watching for cancellations and delays of five minutes or more."
            } catch {
                endpoint = previousEndpoint
                status = error.localizedDescription
            }
        }
    }

    func disable() {
        guard registration == nil, watch != nil else { return }
        busy = true
        registration = Task {
            defer { registration = nil; busy = false }
            do {
                try await send(method: "DELETE", payload: ["id": try Self.deviceID()])
                watch = nil
                UserDefaults.standard.removeObject(forKey: Self.watchKey)
                status = "Saved-line alerts are off."
            } catch { status = error.localizedDescription }
        }
    }

    private func put(_ list: AlertWatchList, code: String?) async throws {
        guard let token else { throw AlertError.message("Push token unavailable.") }
        var body: [String: Any] = ["id": try Self.deviceID(), "token": token, "stop": list.stop, "lines": list.lines]
        if let code { body["code"] = code }
        try await send(method: "PUT", payload: body)
    }

    private func send(method: String, payload: [String: Any]) async throws {
        guard let url = Self.url(endpoint) else { throw AlertError.message("Alerts server unavailable.") }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (_, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 204: return
        case 403: throw AlertError.message("The alerts server rejected the setup code.")
        case 429: throw AlertError.message("This alerts beta has reached capacity.")
        case 503: throw AlertError.message("The server has not been configured for push delivery.")
        default: throw AlertError.message("The alerts server could not save your request.")
        }
    }

    private static func url(_ address: String) -> URL? {
        guard var url = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              ["", "/", "/v1/subscription"].contains(url.path), url.query == nil, url.fragment == nil else { return nil }
        url.path = "/v1/subscription"
        return url.url
    }

    private static func deviceID() throws -> String {
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Routivio.PushAlerts",
            kSecAttrAccount as String: "subscription"
        ]
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let read = SecItemCopyMatching(query as CFDictionary, &result)
        if read == errSecSuccess, let bytes = result as? Data, let id = String(data: bytes, encoding: .utf8) { return id }
        guard read == errSecItemNotFound else { throw AlertError.message("Could not read the saved alert subscription.") }
        var bytes = [UInt8](repeating: 0, count: 24)
        let count = bytes.count
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw AlertError.message("Could not create an alert subscription.")
        }
        let id = bytes.map { String(format: "%02x", $0) }.joined()
        var write = item
        write[kSecValueData as String] = Data(id.utf8)
        write[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(write as CFDictionary, nil) == errSecSuccess else {
            throw AlertError.message("Could not save the alert subscription.")
        }
        return id
    }

    private enum AlertError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
    }
}

struct SavedLineAlertSettings: View {
    @EnvironmentObject private var alerts: SavedLineAlerts
    @Environment(\.dismiss) private var dismiss
    let stops: [NearbyStop]
    let lines: [TransitLine]
    @State private var endpoint = ""
    @State private var code = ""
    @State private var stopID = ""
    @State private var selected = Set<String>()

    private var eligible: [NearbyStop] { stops.filter { $0.id.matchesVBBStationID } }
    private var names: [String] {
        Array(Set(lines.filter { $0.product != .unknown }
            .map { $0.displayName.uppercased() })).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Watch list") {
                    Picker("Saved Berlin stop", selection: $stopID) {
                        Text("Choose a stop").tag("")
                        ForEach(eligible) { Text($0.name).tag($0.id) }
                    }
                    ForEach(names, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { selected.contains(name) }, set: {
                            if $0 { selected.insert(name) } else { selected.remove(name) }
                        }))
                    }
                    if eligible.isEmpty || names.isEmpty { Text("Save a Berlin stop and a line first.") }
                }
                Section("Push setup") {
                    TextField("Alerts Worker HTTPS address", text: $endpoint)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Setup code", text: $code)
                    Button(alerts.watch == nil ? "Turn on alerts" : "Update watch list") {
                        alerts.enable(endpoint: endpoint,
                                      watchList: AlertWatchList(stop: stopID, lines: selected.sorted()),
                                      setupCode: code)
                        code = ""
                    }.disabled(alerts.busy || !eligible.contains { $0.id == stopID } || selected.isEmpty || selected.count > 10)
                    if alerts.watch != nil {
                        Button("Turn off alerts", role: .destructive) { alerts.disable() }
                            .disabled(alerts.busy)
                    }
                    if !alerts.status.isEmpty { Text(alerts.status).font(.footnote) }
                }
            }
            .navigationTitle("Saved-line alerts")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear {
            endpoint = alerts.endpoint
            stopID = alerts.watch?.stop ?? eligible.first?.id ?? ""
            selected = Set(alerts.watch?.lines ?? []).intersection(names)
        }
    }
}
