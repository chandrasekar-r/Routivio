import SwiftUI

@main
struct RoutivioApp: App {
    @UIApplicationDelegateAdaptor(SavedLineAlerts.self) private var alerts

    var body: some Scene {
        WindowGroup { Atlas().environmentObject(alerts) }
    }
}
