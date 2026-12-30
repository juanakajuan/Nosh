import Foundation

/// Latest today totals shared with the widget extension.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
  public static let appGroup = "group.app.nosh.ios"
  private static let key = "snapshot"

  public var dayKey: Int
  public var calories: Double
  public var protein: Double
  public var carbs: Double
  public var fat: Double
  public var goals: Goals

  public init(dayKey: Int, calories: Double, protein: Double, carbs: Double, fat: Double, goals: Goals) {
    self.dayKey = dayKey
    self.calories = calories
    self.protein = protein
    self.carbs = carbs
    self.fat = fat
    self.goals = goals
  }

  public func asOf(_ day: Day) -> WidgetSnapshot {
    guard dayKey < day.key else { return self }
    return WidgetSnapshot(dayKey: day.key, calories: 0, protein: 0, carbs: 0, fat: 0, goals: goals)
  }

  public static func read() -> WidgetSnapshot? {
    guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: key) else { return nil }
    return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
  }

  public func write() {
    guard let defaults = UserDefaults(suiteName: Self.appGroup),
      let data = try? JSONEncoder().encode(self)
    else { return }
    defaults.set(data, forKey: Self.key)
  }
}
