import Foundation

public enum FoodSource: String, Codable, Sendable {
  case usda, restaurant, openFoodFacts, custom, recipe, quick
}

/// One way to measure a food. `scale` multiplies the food's base nutrients.
public struct Serving: Codable, Hashable, Sendable {
  public var label: String
  public var scale: Double
  public var grams: Double?
  public init(label: String, scale: Double, grams: Double? = nil) {
    self.label = label
    self.scale = scale
    self.grams = grams
  }
}

/// A food and its nutrients for one base amount. `servings` is never empty and its first item is the default.
public struct Food: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var source: FoodSource
  public var name: String
  public var brand: String?
  public var category: String?
  public var barcode: String?
  public var base: Nutrients
  public private(set) var servings: [Serving]

  public init(
    id: String, source: FoodSource, name: String, brand: String? = nil, category: String? = nil,
    barcode: String? = nil, base: Nutrients, servings: [Serving]
  ) {
    self.id = id
    self.source = source
    self.name = name
    self.brand = brand
    self.category = category
    self.barcode = barcode
    self.base = base
    self.servings = servings.isEmpty ? [Serving(label: "1 serving", scale: 1)] : servings
  }

  public var defaultPortion: Portion { Portion(serving: servings[0], quantity: 1) }

  public static func quick(name: String, nutrients: Nutrients) -> Food {
    Food(
      id: "quick:\(UUID().uuidString)", source: .quick,
      name: name.isEmpty ? "Quick add" : name, base: nutrients,
      servings: [Serving(label: "1 entry", scale: 1)])
  }
}

public struct Portion: Codable, Hashable, Sendable {
  public var serving: Serving
  public var quantity: Double
  public init(serving: Serving, quantity: Double) {
    self.serving = serving
    self.quantity = quantity
  }

  public var scale: Double { serving.scale * quantity }
  public var grams: Double? { serving.grams.map { $0 * quantity } }

  /// "2 large" for two of "1 large", "150 g" for 150 of "1 g", "2 × 4 count" when the label is not a unit.
  public var text: String {
    let count = quantity.formatted(.number.precision(.fractionLength(0...2)))
    if serving.label.hasPrefix("1 ") { return "\(count) \(serving.label.dropFirst(2))" }
    return quantity == 1 ? serving.label : "\(count) × \(serving.label)"
  }
}

/// A food in a chosen amount. Diary entries, recipe ingredients and saved meals are all made of these.
public struct FoodLine: Codable, Hashable, Sendable {
  public var food: Food
  public var portion: Portion
  public init(food: Food, portion: Portion? = nil) {
    self.food = food
    self.portion = portion ?? food.defaultPortion
  }
  public var nutrients: Nutrients { food.base * portion.scale }
}

/// A named list of foods. A meal logs each food; a recipe logs as one food divided into servings.
public struct Dish: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, Sendable { case meal, recipe }
  public var id: UUID
  public var kind: Kind
  public var name: String
  public var lines: [FoodLine]
  public var servings: Double
  public init(id: UUID = UUID(), kind: Kind, name: String = "", lines: [FoodLine] = [], servings: Double = 1) {
    self.id = id
    self.kind = kind
    self.name = name
    self.lines = lines
    self.servings = servings
  }

  public var total: Nutrients { lines.map(\.nutrients).total() }
  public var perServing: Nutrients { total * (1 / max(servings, 0.01)) }

  public var asFood: Food {
    let grams = lines.map(\.portion.grams).reduce(Double?.some(0)) { sum, g in
      guard let sum, let g else { return nil }
      return sum + g
    }
    var options = [
      Serving(label: "1 serving", scale: 1, grams: grams.map { $0 / max(servings, 0.01) }),
      Serving(label: "1 whole recipe", scale: servings, grams: grams),
    ]
    if let grams, grams > 0 { options.append(Serving(label: "1 g", scale: servings / grams, grams: 1)) }
    return Food(
      id: "recipe:\(id.uuidString)", source: .recipe, name: name, base: perServing, servings: options)
  }

  /// What logging this dish adds to the diary.
  public var logLines: [FoodLine] { kind == .meal ? lines : [FoodLine(food: asFood)] }
}
