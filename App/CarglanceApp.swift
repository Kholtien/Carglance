import SwiftUI
import CarglanceCore

@main
struct CarglanceApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        let model = self.model
        WindowGroup {
            RootView(model:model)
                .onOpenURL { model.open($0) }
        }
        .backgroundTask(.appRefresh(AppModel.refreshIdentifier)) {
            await model.backgroundRefresh()
        }
    }
}
