import Foundation

public enum SearchText {
  static let filler: Set<String> = [
    "a", "an", "the", "of", "with", "and", "some", "i", "had", "ate", "just", "from", "at", "my", "for", "w",
  ]
  static let synonyms: [String: String] = [
    "coke": "coca cola", "pop": "soda", "soda": "soft drink", "pb": "peanut butter", "oj": "orange juice",
    "fry": "fries", "fries": "potato french fries", "burger": "hamburger", "yoghurt": "yogurt",
    "drink": "coca cola", "steak": "beef steak", "toast": "bread white toasted",
  ]

  /// Lowercased words without accents or apostrophes: "McDonald's Café" gives ["mcdonalds", "cafe"].
  public static func words(_ text: String) -> [String] {
    text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
      .replacing(/['’]/, with: "")
      .split { !$0.isLetter && !$0.isNumber && $0 != "%" }.map(String.init)
  }

  public static func contentWords(_ text: String) -> [String] {
    let all = words(text)
    let kept = all.filter { !filler.contains($0) }
    return kept.isEmpty ? all : kept
  }
}

public enum Barcode {
  /// UPC-A, EAN-13 and GTIN-14 write the same product with different leading zeros.
  public static func variants(_ code: String) -> Set<String> {
    let digits = code.filter(\.isNumber)
    guard !digits.isEmpty else { return [] }
    let core = String(digits.drop { $0 == "0" })
    return Set([digits] + [8, 12, 13, 14].filter { $0 >= core.count }.map {
      String(repeating: "0", count: $0 - core.count) + core
    })
  }
}

/// One food named in a typed or dictated phrase: "2 cups rice" is quantity 2, unit "cup", query "rice".
public struct PhrasePart: Hashable, Sendable {
  public var quantity: Double?
  public var unit: String?
  public var query: String
  public init(quantity: Double? = nil, unit: String? = nil, query: String) {
    self.quantity = quantity
    self.unit = unit
    self.query = query
  }
}

public enum Phrase {
  private static let numbers: [String: Double] = [
    "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "nine": 9, "ten": 10, "half": 0.5, "quarter": 0.25, "couple": 2, "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1 / 3, "⅔": 2 / 3,
  ]
  private static let units: [String: String] = [
    "g": "g", "gram": "g", "grams": "g", "oz": "oz", "ounce": "oz", "ounces": "oz", "lb": "lb", "lbs": "lb",
    "pound": "lb", "pounds": "lb", "cup": "cup", "cups": "cup", "tbsp": "tablespoon", "tablespoon": "tablespoon",
    "tablespoons": "tablespoon", "tsp": "teaspoon", "teaspoon": "teaspoon", "teaspoons": "teaspoon",
    "slice": "slice", "slices": "slice", "piece": "piece", "pieces": "piece", "can": "can", "cans": "can",
    "bottle": "bottle", "bottles": "bottle", "bowl": "bowl", "bowls": "bowl", "scoop": "scoop", "scoops": "scoop",
  ]

  // Keep spoken fractions together before treating "and" as a food separator.
  private static func normalize(_ text: String) -> String {
    text.replacing(/\b(\d+|one|two|three|four|five|six|seven|eight|nine|ten) and (?:a )?half\b/.ignoresCase()) {
      String($0.1) + " ½"
    }
    .replacing(/\bhalf (?:a|an)\b/.ignoresCase(), with: "½")
    .replacing(/\ba (half|quarter|couple)\b/.ignoresCase()) { String($0.1) }
  }

  /// Splits only on marks that always separate foods.
  public static func parts(_ text: String) -> [PhrasePart] {
    text.split { ",;\n+".contains($0) }.map { part(String($0)) }.filter { !$0.query.isEmpty }
  }

  /// Candidate splits. The catalog keeps compound food names together.
  public static func softParts(_ text: String) -> [PhrasePart] {
    normalize(text).replacing(/\bhalf and half\b/.ignoresCase(), with: "half-and-half")
      .replacing(/\s+(and|with|plus|&)\s+/.ignoresCase(), with: ",").split(separator: ",")
      .map { part(String($0)) }.filter { !$0.query.isEmpty }
  }

  public static func part(_ text: String) -> PhrasePart {
    var words = normalize(text).split(whereSeparator: \.isWhitespace).map(String.init)
    while let first = words.first?.lowercased(), ["and", "with", "i", "had", "ate", "some", "plus"].contains(first)
      || (first == "just" && ["had", "ate"].contains(words.dropFirst().first?.lowercased() ?? "")) {
      words.removeFirst()
    }
    // A leading fraction can be part of a food name.
    let name = words.joined(separator: " ")
    if name.firstMatch(of: /^(half and half|quarter pounder)\b/.ignoresCase()) != nil {
      return PhrasePart(query: name)
    }
    var quantity: Double?
    var unit: String?
    if let first = words.first?.lowercased() {
      if let match = first.wholeMatch(of: /(\d+(?:\.\d+)?)([a-z]+)/),
         let n = number(String(match.1)), let u = units[String(match.2)] {
        quantity = n
        unit = u
        words.removeFirst()
      } else if let n = number(first), words.count > 1 {
        quantity = n
        words.removeFirst()
        // "1 1/2 cups"
        if let next = words.first, next.contains("/") || "½¼¾⅓⅔".contains(next), let f = number(next), words.count > 1 {
          quantity = n + f
          words.removeFirst()
        }
      }
    }
    if quantity != nil, unit == nil, words.count > 1, let u = units[words[0].lowercased()] {
      unit = u
      words.removeFirst()
    }
    if quantity != nil, words.count > 1, words[0].lowercased() == "of" { words.removeFirst() }
    return PhrasePart(quantity: quantity, unit: unit, query: words.joined(separator: " "))
  }

  private static func number(_ text: String) -> Double? {
    if let n = numbers[text] ?? Double(text) { return n.isFinite && n > 0 && n <= 5000 ? n : nil }
    guard text.filter({ $0 == "/" }).count == 1 else { return nil }
    let bits = text.split(separator: "/").compactMap { Double($0) }
    guard bits.count == 2, bits[0] > 0, bits[1] > 0 else { return nil }
    let value = bits[0] / bits[1]
    return value.isFinite && value > 0 && value <= 5000 ? value : nil
  }
}

extension Food {
  /// The amount a phrase asks for, or nil when it names none.
  public func portion(for part: PhrasePart) -> Portion? {
    guard let quantity = part.quantity else { return nil }
    guard let unit = part.unit else { return Portion(serving: servings[0], quantity: quantity) }
    if let grams = ["g": 1.0, "oz": 28.35, "lb": 453.6][unit] {
      if let s = servings.first(where: { $0.label == "1 \(unit)" }) { return Portion(serving: s, quantity: quantity) }
      guard let known = servings.first(where: { ($0.grams ?? 0) > 0 }), let weight = known.grams else { return nil }
      return Portion(
        serving: Serving(label: "1 \(unit)", scale: known.scale / weight * grams, grams: grams), quantity: quantity)
    }
    // Only a one-unit measure can be multiplied directly. "½ cup" or
    // "1 slice (2 tbsp)" would give the wrong amount for a cup or tablespoon.
    let match = servings.first { serving in
      let words = SearchText.words(serving.label)
      guard serving.label.hasPrefix("1 "), words.count > 1 else { return false }
      return words[1] == unit || words[1] == unit + "s"
        || (unit == "tablespoon" && words[1] == "tbsp")
        || (unit == "teaspoon" && words[1] == "tsp")
    }
    return match.map { Portion(serving: $0, quantity: quantity) }
  }
}
