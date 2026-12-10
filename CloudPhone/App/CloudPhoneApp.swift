import SwiftUI

@main
struct CloudPhoneApp: App {
    @StateObject private var store = SessionStore()

    var body: some Scene {
        WindowGroup {
            if store.token == nil {
                LoginView().environmentObject(store)
            } else {
                DeviceListView().environmentObject(store)
            }
        }
    }
}
