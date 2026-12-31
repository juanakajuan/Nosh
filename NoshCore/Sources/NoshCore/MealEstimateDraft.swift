import Foundation

/// Keep incomplete input separate from the three original estimates until Add.
public struct MealEstimateDraft: Sendable {
  public var calories: String
  public var protein: String
  public var carbs: String
  public var fat: String

  public init(_ option: MealEstimate.Option, locale: Locale = .current) {
    let format = FloatingPointFormatStyle<Double>.number.locale(locale).grouping(.never)
    let n = option.nutrients
    calories = n.calories.formatted(format)
    protein = n.protein.formatted(format)
    carbs = n.carbs.formatted(format)
    fat = n.fat.formatted(format)
  }

  public var nutrients: Nutrients? {
    func amount(_ text: String, below limit: Double) -> Double? {
      let decimal = text.map { character in
        if let digit = character.wholeNumberValue, digit < 10 { return String(digit) }
        return character == "," || character == "٫" ? "." : String(character)
      }.joined()
      guard decimal.allSatisfy({ $0.isNumber || $0 == "." }),
        let value = Double(decimal), value >= 0, value < limit
      else { return nil }
      return value
    }
    guard let calories = amount(calories, below: 20_000), calories > 0,
      let protein = amount(protein, below: 10_000),
      let carbs = amount(carbs, below: 10_000),
      let fat = amount(fat, below: 10_000)
    else { return nil }
    return Nutrients(calories: calories, protein: protein, carbs: carbs, fat: fat)
  }
}
