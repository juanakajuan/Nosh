import NoshCore
import SwiftUI

struct LogRequest: Identifiable {
  enum Start { case search, scan, quick, photo }
  let id = UUID()
  var meal: Meal
  var day: Day
  var start: Start
}

@Observable final class AppModel {
  let store: Store
  let catalog: Catalog
  let reminders: Reminders
  let isDemo: Bool
  var day: Day = .today
  var request: LogRequest?
  var undo: UndoNotice?
  var goals: Goals { didSet { defaults.set(try? JSONEncoder().encode(goals), forKey: "goals"); goalsAreSet = true; updateWidget() } }
  /// False until the person changes a goal, while the numbers are only a placeholder.
  private(set) var goalsAreSet: Bool
  var mealsPerDay: Int { didSet { defaults.set(mealsPerDay, forKey: "mealsPerDay"); reminders.limit(to: mealsPerDay) } }
  var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
  var usdaKey: String { didSet { defaults.set(usdaKey, forKey: "usdaKey") } }
  /// Kept in the Keychain, except in a demo, which holds it in memory only.
  var geminiKey: String {
    didSet {
      let trimmed = geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)
      // Setting it again runs this once more, with nothing left to trim.
      if trimmed != geminiKey { geminiKey = trimmed }
      else if !isDemo { Keychain.write(trimmed, for: "geminiKey") }
    }
  }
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

  var estimator: MealEstimator { MealEstimator(key: geminiKey) }

  init() throws {
    let demo = CommandLine.arguments.contains("-seedDemo")
    isDemo = demo
    store = try Store(inMemory: demo)
    catalog = try Catalog(url: Bundle.main.url(forResource: "catalog", withExtension: "sqlite")!)
    defaults = demo ? UserDefaults(suiteName: "demo")! : .standard
    reminders = Reminders(defaults: defaults, isDemo: demo)
    let savedGoals = defaults.data(forKey: "goals").flatMap { try? JSONDecoder().decode(Goals.self, from: $0) }
    goals = savedGoals ?? Goals()
    mealsPerDay = Meal.first(defaults.object(forKey: "mealsPerDay") as? Int ?? 3).count
    goalsAreSet = savedGoals != nil
    appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
    usdaKey = defaults.string(forKey: "usdaKey") ?? ""
    geminiKey = demo ? "" : Keychain.read("geminiKey")
    store.onChange = { [weak self] in self?.updateWidget() }
    updateWidget()
  }

  func updateWidget() {
    guard !isDemo else { return }
    WidgetFeed.push(log: store.log(.today), goals: goals)
  }

  /// Meals to choose from on a day: those shown, plus one more.
  func mealChoices(on day: Day) -> [Meal] { Meal.first(store.log(day).meals(usual: mealsPerDay).count + 1) }

  func startLogging(_ start: LogRequest.Start = .search, meal: Meal? = nil) {
    request = LogRequest(meal: meal ?? store.log(day).nextMeal(usual: mealsPerDay), day: day, start: start)
  }

  func quickAdd(_ lines: [FoodLine], to meal: Meal, on day: Day, label: String? = nil) {
    guard !lines.isEmpty else { return }
    let added = withAnimation(.snappy) { store.add(lines, to: meal, on: day) }
    let description = label ?? (added.count == 1 ? added[0].line.food.name : "\(added.count) foods")
    let target = day == .today ? meal.name : "\(meal.name), \(day.title)"
    offerUndo("Added \(description) to \(target)") { [store] in store.delete(added) }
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

  /// nosh://log, nosh://scan, nosh://quick and nosh://photo, optionally with ?meal=2.
  func open(_ url: URL) {
    guard url.scheme?.lowercased() == "nosh" else { return }
    let start: LogRequest.Start
    switch url.host() {
    case "log": start = .search
    case "scan": start = .scan
    case "quick": start = .quick
    case "photo": start = .photo
    default: return
    }
    let meal = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
      .first { $0.name == "meal" }?.value.flatMap { Meal(key: $0) }
    day = .today
    startLogging(start, meal: meal)
  }
}
