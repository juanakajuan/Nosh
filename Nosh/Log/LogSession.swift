import NoshCore
import SwiftUI

/// One visit to the food picker. Adding is immediate, and tapping again takes it back.
@Observable final class LogSession {
  enum Destination {
    case diary
    /// Collects ingredients for a recipe or saved meal instead of logging them.
    case collect(([FoodLine]) -> Void)
  }

  let store: Store
  let destination: Destination
  var meal: Meal
  var day: Day
  private var logged: [String: [Entry]] = [:]
  private var collected: [(key: String, lines: [FoodLine])] = []

  init(store: Store, meal: Meal, day: Day, destination: Destination = .diary) {
    self.store = store
    self.meal = meal
    self.day = day
    self.destination = destination
  }

  var isDiary: Bool { if case .diary = destination { true } else { false } }
  var count: Int { logged.values.map(\.count).reduce(0, +) + collected.map(\.lines.count).reduce(0, +) }
  var calories: Double {
    (logged.values.flatMap { $0.map(\.nutrients) } + collected.flatMap { $0.lines.map(\.nutrients) }).total().calories
  }
  func isAdded(_ key: String) -> Bool { logged[key] != nil || collected.contains { $0.key == key } }

  func add(_ lines: [FoodLine], key: String, at time: Date? = nil) {
    if isDiary {
      logged[key, default: []] += store.add(lines, to: meal, on: day, at: time ?? defaultTime)
    } else {
      collected.append((key, lines))
    }
  }

  func toggle(_ lines: [FoodLine], key: String) {
    withAnimation(.snappy) {
      if let entries = logged.removeValue(forKey: key) { store.delete(entries) }
      else if collected.contains(where: { $0.key == key }) { collected.removeAll { $0.key == key } }
      else { add(lines, key: key) }
    }
  }

  func finish() {
    if case .collect(let done) = destination, !collected.isEmpty { done(collected.flatMap(\.lines)) }
  }

  /// Now for today. For another day, the usual hour of the meal.
  private var defaultTime: Date {
    guard day != .today else { return Date() }
    let hour = switch meal { case .breakfast: 8; case .lunch: 12; case .dinner: 19; case .snacks: 16 }
    return Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day.date) ?? day.date
  }
}
