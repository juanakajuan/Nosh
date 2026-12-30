import Foundation

/// Amounts for some quantity of food. Grams, except sodium, cholesterol and potassium in milligrams.
/// Optional values are unknown, which is different from zero.
public struct Nutrients: Codable, Hashable, Sendable {
  public var calories: Double
  public var protein: Double
  public var carbs: Double
  public var fat: Double
  public var fiber: Double?
  public var sugar: Double?
  public var saturatedFat: Double?
  public var sodium: Double?
  public var cholesterol: Double?
  public var potassium: Double?

  public init(
    calories: Double = 0, protein: Double = 0, carbs: Double = 0, fat: Double = 0,
    fiber: Double? = nil, sugar: Double? = nil, saturatedFat: Double? = nil,
    sodium: Double? = nil, cholesterol: Double? = nil, potassium: Double? = nil
  ) {
    self.calories = calories
    self.protein = protein
    self.carbs = carbs
    self.fat = fat
    self.fiber = fiber
    self.sugar = sugar
    self.saturatedFat = saturatedFat
    self.sodium = sodium
    self.cholesterol = cholesterol
    self.potassium = potassium
  }

  public static let zero = Nutrients()

  public static func * (lhs: Nutrients, factor: Double) -> Nutrients {
    Nutrients(
      calories: lhs.calories * factor, protein: lhs.protein * factor,
      carbs: lhs.carbs * factor, fat: lhs.fat * factor,
      fiber: lhs.fiber.map { $0 * factor }, sugar: lhs.sugar.map { $0 * factor },
      saturatedFat: lhs.saturatedFat.map { $0 * factor }, sodium: lhs.sodium.map { $0 * factor },
      cholesterol: lhs.cholesterol.map { $0 * factor }, potassium: lhs.potassium.map { $0 * factor })
  }

  /// An unknown plus a known amount is the known amount, so totals are a floor.
  public static func + (a: Nutrients, b: Nutrients) -> Nutrients {
    func sum(_ x: Double?, _ y: Double?) -> Double? {
      x == nil && y == nil ? nil : (x ?? 0) + (y ?? 0)
    }
    return Nutrients(
      calories: a.calories + b.calories, protein: a.protein + b.protein,
      carbs: a.carbs + b.carbs, fat: a.fat + b.fat,
      fiber: sum(a.fiber, b.fiber), sugar: sum(a.sugar, b.sugar),
      saturatedFat: sum(a.saturatedFat, b.saturatedFat), sodium: sum(a.sodium, b.sodium),
      cholesterol: sum(a.cholesterol, b.cholesterol), potassium: sum(a.potassium, b.potassium))
  }
}

extension Sequence where Element == Nutrients {
  public func total() -> Nutrients { reduce(.zero, +) }
}

public enum Macro: String, CaseIterable, Codable, Sendable, Identifiable {
  case protein, carbs, fat
  public var id: String { rawValue }
  public var name: String { rawValue.capitalized }
  public var caloriesPerGram: Double { self == .fat ? 9 : 4 }
  public func grams(in n: Nutrients) -> Double {
    switch self {
    case .protein: n.protein
    case .carbs: n.carbs
    case .fat: n.fat
    }
  }
}
