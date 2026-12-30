import NoshCore
import SwiftUI

struct LogRequest: Identifiable {
  enum Start { case search, scan, quick }
  let id = UUID()
  var meal: Meal
  var day: Day
  var start: Start
}

@Observable final class AppModel {
  let store: Store
  let catalog: Catalog
  let reminders = Reminders()
  var day: Day = .today
  var request: LogRequest?
  var undo: UndoNotice?
  var goals: Goals { didSet { defaults.set(try? JSONEncoder().encode(goals), forKey: "goals"); goalsAreSet = true; updateWidget() } }
  /// False until the person changes a goal, while the numbers are only a placeholder.
  private(set) var goalsAreSet: Bool
  var mealsPerDay: Int { didSet { defaults.set(mealsPerDay, forKey: "mealsPerDay"); reminders.limit(to: mealsPerDay) } }
  var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
  var usdaKey: String { didSet { defaults.set(usdaKey, forKey: "usdaKey") } }
  private let defaults: UserDefaults

  enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var scheme: ColorScheme? { self == .system ? nil : self == .dark ? .dark : .light }
  }

  struct UndoNotice: Identifiable {
    let id = UUID()
    let text: String
    let action: () -> Void
  }

  var lookup: ProductLookup { ProductLookup(usdaKey: usdaKey.isEmpty ? "DEMO_KEY" : usdaKey) }

  init() throws {
    let demo = CommandLine.arguments.contains("-seedDemo")
    store = try Store(inMemory: demo)
    catalog = try Catalog(url: Bundle.main.url(forResource: "catalog", withExtension: "sqlite")!)
    defaults = demo ? UserDefaults(suiteName: "demo")! : .standard
    goals = defaults.data(forKey: "goals").flatMap { try? JSONDecoder().decode(Goals.self, from: $0) } ?? Goals()
    mealsPerDay = Meal.first(defaults.object(forKey: "mealsPerDay") as? Int ?? 3).count
    goalsAreSet = defaults.data(forKey: "goals") != nil
    appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
    usdaKey = defaults.string(forKey: "usdaKey") ?? ""
    store.onChange = { [weak self] in self?.updateWidget() }
    updateWidget()
  }

  func updateWidget() { WidgetFeed.push(log: store.log(.today), goals: goals) }

  /// Meals to choose from on a day: those shown, plus one more.
  func mealChoices(on day: Day) -> [Meal] { Meal.first(store.log(day).meals(usual: mealsPerDay).count + 1) }

  func startLogging(_ start: LogRequest.Start = .search, meal: Meal? = nil) {
    request = LogRequest(meal: meal ?? store.log(day).nextMeal(usual: mealsPerDay), day: day, start: start)
  }

  func delete(_ entries: [Entry]) {
    guard !entries.isEmpty else { return }
    withAnimation(.snappy) { store.delete(entries) }
    offerUndo(entries.count == 1 ? "Deleted \(entries[0].line.food.name)" : "Deleted \(entries.count) foods") {
      self.store.restore(entries)
    }
  }

  func offerUndo(_ text: String, action: @escaping () -> Void) {
    let notice = UndoNotice(text: text, action: action)
    withAnimation(.snappy) { undo = notice }
    Task {
      try? await Task.sleep(for: .seconds(5))
      if undo?.id == notice.id { withAnimation(.snappy) { undo = nil } }
    }
  }

  /// nosh://log, nosh://scan and nosh://quick, optionally with ?meal=2.
  func open(_ url: URL) {
    let meal = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
      .first { $0.name == "meal" }?.value.flatMap { Meal(key: $0) }
    day = .today
    switch url.host() {
    case "log": startLogging(.search, meal: meal)
    case "scan": startLogging(.scan, meal: meal)
    case "quick": startLogging(.quick, meal: meal)
    default: break
    }
  }
}
