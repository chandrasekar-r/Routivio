import SwiftUI

@main
struct RoutivioApp: App {
    @UIApplicationDelegateAdaptor(SavedLineAlerts.self) private var alerts

    init() {
        // Berlin radar decode runs in the Blood RoutivioRadar module (see Blood/).
        RadarCoreBridge.decode = RadarBlood.decode
    }

    var body: some Scene {
        WindowGroup { Atlas().environmentObject(alerts) }
    }
}
