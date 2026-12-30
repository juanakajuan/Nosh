import NoshCore
import SwiftUI

@main struct NoshApp: App {
  @State private var app: AppModel?
  @State private var failure: String?

  var body: some Scene {
    WindowGroup {
      Group {
        if let app {
          RootView().environment(app).preferredColorScheme(app.appearance.scheme).onOpenURL { app.open($0) }
        } else if let failure {
          ContentUnavailableView("Nosh could not open your diary", systemImage: "exclamationmark.triangle", description: Text(failure))
        } else {
          Color.canvas.ignoresSafeArea()
        }
      }
      .tint(.ink)
      .task {
        guard app == nil else { return }
        do {
          let model = try AppModel()
          await DemoSeed.fillIfAsked(model)
          app = model
          DemoSeed.openIfAsked(model)
        } catch { failure = String(describing: error) }
      }
    }
  }
}
