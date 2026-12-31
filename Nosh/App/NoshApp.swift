import SwiftUI
import UserNotifications

@main struct NoshApp: App {
  @State private var app: AppModel?
  @State private var failure: String?
  @State private var pendingURL: URL?
  private let reminderTaps = ReminderDelegate()

  init() {
    UNUserNotificationCenter.current().delegate = reminderTaps
    // The system's segmented gray leans blue. These keep it neutral.
    UISegmentedControl.appearance().backgroundColor = UIColor(named: "Surface")
    UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(named: "Segment")
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if let app {
          RootView().environment(app).preferredColorScheme(app.appearance.scheme)
            .onReceive(NotificationCenter.default.publisher(for: ShortcutRoute.notification)) { _ in
              if let url = ShortcutRoute.consume() { app.open(url) }
            }
        } else if let failure {
          ContentUnavailableView("Nosh could not open your diary", systemImage: "exclamationmark.triangle", description: Text(failure))
        } else {
          Color.canvas.ignoresSafeArea()
        }
      }
      .onOpenURL { url in
        if let app { app.open(url) } else { pendingURL = url }
      }
      .tint(.ink)
      .task {
        guard app == nil else { return }
        do {
          let model = try AppModel()
          await DemoSeed.fillIfAsked(model)
          app = model
          DemoSeed.openIfAsked(model)
          if let url = pendingURL {
            pendingURL = nil
            model.open(url)
          }
          if let url = ShortcutRoute.consume() { model.open(url) }
        } catch { failure = String(describing: error) }
      }
    }
  }
}
