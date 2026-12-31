import Foundation

/// A numbered meal of the day, from Meal 1 to Meal 8.
public struct Meal: Hashable, Comparable, Codable, Sendable, Identifiable {
  public static let limit = 8
  public let number: Int
  public var id: Int { number }
  public var name: String { "Meal \(number)" }

  public init(_ number: Int) { self.number = min(max(number, 1), Self.limit) }
  public static func < (a: Meal, b: Meal) -> Bool { a.number < b.number }
  public static func first(_ count: Int) -> [Meal] { (1...min(max(count, 1), limit)).map { Meal($0) } }

  /// The form written to disk and links.
  public var key: String { String(number) }

  /// Also reads the names used before meals had numbers. A snack joins the meal nearest to when it was eaten.
  public init?(key: String, at date: Date = Date(), calendar: Calendar = .current) {
    if let number = Int(key), (1...Self.limit).contains(number) { self.init(number); return }
    switch key {
    case "breakfast": self.init(1)
    case "lunch": self.init(2)
    case "dinner": self.init(3)
    case "snacks":
      let hour = calendar.component(.hour, from: date)
      self.init(hour < 11 ? 1 : hour < 16 ? 2 : 3)
    default: return nil
    }
  }
}

/// A calendar day with no time zone, stored as 20261230.
public struct Day: Hashable, Comparable, Codable, Sendable, Identifiable {
  public let key: Int
  public var id: Int { key }
  public init(key: Int) { self.key = key }
  public init(_ date: Date, calendar: Calendar = .current) {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    key = c.year! * 10_000 + c.month! * 100 + c.day!
  }
  public static var today: Day { Day(Date()) }
  public static func < (a: Day, b: Day) -> Bool { a.key < b.key }

  /// Noon, so that daylight saving changes never move it to another day.
  public var date: Date {
    Calendar.current.date(
      from: DateComponents(year: key / 10_000, month: key / 100 % 100, day: key % 100, hour: 12))!
  }
  public func adding(_ days: Int) -> Day {
    Day(Calendar.current.date(byAdding: .day, value: days, to: date)!)
  }
  /// The `count` days that end on this one, oldest first.
  public func trailing(_ count: Int) -> [Day] { (0..<count).reversed().map { adding(-$0) } }
}

public struct Entry: Codable, Identifiable, Hashable, Sendable {
  public let id: UUID
  public var day: Day
  public var meal: Meal
  public var loggedAt: Date
  public var line: FoodLine
  public init(id: UUID = UUID(), day: Day, meal: Meal, loggedAt: Date = Date(), line: FoodLine) {
    self.id = id
    self.day = day
    self.meal = meal
    self.loggedAt = loggedAt
    self.line = line
  }
  public var nutrients: Nutrients { line.nutrients }
}

public struct DayLog: Hashable, Sendable, Identifiable {
  public let day: Day
  public let entries: [Entry]
  public let total: Nutrients
  public var id: Int { day.key }
  public init(day: Day, entries: [Entry]) {
    self.day = day
    self.entries = entries
    total = entries.map(\.nutrients).total()
  }
  public func entries(in meal: Meal) -> [Entry] { entries.filter { $0.meal == meal } }

  /// The usual number of meals, or more when this day has more.
  public func meals(usual: Int) -> [Meal] { Meal.first(max(usual, entries.map(\.meal.number).max() ?? 1)) }

  /// The meal someone is most likely adding to: the one still being logged, or the next one after a break.
  public func nextMeal(usual: Int, now: Date = Date()) -> Meal {
    guard let last = entries.max(by: { $0.loggedAt < $1.loggedAt }) else { return Meal(1) }
    let highest = entries.map(\.meal.number).max() ?? 1
    if day == Day(now), now.timeIntervalSince(last.loggedAt) < 90 * 60 { return last.meal }
    return Meal(max(min(highest + 1, usual), last.meal.number))
  }
}

public struct Goals: Codable, Hashable, Sendable {
  public var calories: Double
  public var protein: Double
  public var carbs: Double
  public var fat: Double
  public init(calories: Double = 2200, protein: Double = 140, carbs: Double = 240, fat: Double = 75) {
    self.calories = calories
    self.protein = protein
    self.carbs = carbs
    self.fat = fat
  }
  public subscript(macro: Macro) -> Double {
    get {
      switch macro {
      case .protein: protein
      case .carbs: carbs
      case .fat: fat
      }
    }
    set {
      switch macro {
      case .protein: protein = newValue
      case .carbs: carbs = newValue
      case .fat: fat = newValue
      }
    }
  }
  public var macroCalories: Double {
    Macro.allCases.reduce(0) { $0 + self[$1] * $1.caloriesPerGram }
  }
}

/// Averages over a period. Days with nothing logged are left out, so a missed day does not look like a fast.
public struct Trend: Sendable {
  public let days: [DayLog]
  public let logged: [DayLog]
  public let average: Nutrients
  public let streak: Int
  public init(days: [DayLog]) {
    self.days = days
    logged = days.filter { !$0.entries.isEmpty }
    average = logged.isEmpty ? .zero : logged.map(\.total).total() * (1 / Double(logged.count))
    // Today still counts as open: an empty today does not break yesterday's streak.
    var run = days.reversed().drop { $0.day == .today && $0.entries.isEmpty }.makeIterator()
    var count = 0
    while let next = run.next(), !next.entries.isEmpty { count += 1 }
    streak = count
  }
  /// Foods by number of times logged.
  public func topFoods(_ limit: Int) -> [(food: Food, count: Int, calories: Double)] {
    Dictionary(grouping: logged.flatMap(\.entries).filter { $0.line.food.source != .quick }, by: \.line.food.id)
      .values.map { ($0[0].line.food, $0.count, $0.map(\.nutrients.calories).reduce(0, +)) }
      .sorted { ($0.1, $0.2) > ($1.1, $1.2) }.prefix(limit).map { $0 }
  }
}
