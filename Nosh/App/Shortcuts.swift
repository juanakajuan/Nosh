import AppIntents
import Foundation

/// In-app relay used by AppIntents so custom nosh:// routes run without a system confirmation prompt.
enum ShortcutRoute {
  static let notification = Notification.Name("nosh.shortcutURL")
  @MainActor static var pendingURL: URL?

  @MainActor static func post(_ url: URL) {
    pendingURL = url
    NotificationCenter.default.post(name: notification, object: url)
  }

  @MainActor static func consume() -> URL? {
    defer { pendingURL = nil }
    return pendingURL
  }
}

struct LogFoodIntent: AppIntent {
  static let title: LocalizedStringResource = "Log food"
  static let description = IntentDescription("Open Nosh to search and log food.")
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    ShortcutRoute.post(URL(string: "nosh://log")!)
    return .result()
  }
}

struct ScanBarcodeIntent: AppIntent {
  static let title: LocalizedStringResource = "Scan barcode"
  static let description = IntentDescription("Open Nosh directly to the barcode scanner.")
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    ShortcutRoute.post(URL(string: "nosh://scan")!)
    return .result()
  }
}

struct QuickAddCaloriesIntent: AppIntent {
  static let title: LocalizedStringResource = "Quick add calories"
  static let description = IntentDescription("Open Nosh to quickly add calories.")
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    ShortcutRoute.post(URL(string: "nosh://quick")!)
    return .result()
  }
}

struct NoshShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: LogFoodIntent(),
      phrases: [
        "Log food in \(.applicationName)",
        "Add a meal in \(.applicationName)",
      ],
      shortTitle: "Log food",
      systemImageName: "plus")
    AppShortcut(
      intent: ScanBarcodeIntent(),
      phrases: [
        "Scan barcode in \(.applicationName)",
        "Scan food with \(.applicationName)",
      ],
      shortTitle: "Scan barcode",
      systemImageName: "barcode.viewfinder")
    AppShortcut(
      intent: QuickAddCaloriesIntent(),
      phrases: [
        "Quick add calories in \(.applicationName)",
        "Quick add in \(.applicationName)",
      ],
      shortTitle: "Quick add",
      systemImageName: "bolt.fill")
  }
}
