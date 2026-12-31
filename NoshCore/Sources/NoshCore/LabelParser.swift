import Foundation

public struct ParsedLabel: Equatable, Sendable {
  public var servingLabel: String?
  public var servingGrams: Double?
  public var nutrients: Nutrients
  public var foundFields: Set<String>

  public var isUseful: Bool {
    foundFields.contains("calories")
      && (foundFields.contains("protein") || foundFields.contains("carbs") || foundFields.contains("fat"))
  }

  public init(
    servingLabel: String? = nil, servingGrams: Double? = nil,
    nutrients: Nutrients = .zero, foundFields: Set<String> = []
  ) {
    self.servingLabel = servingLabel
    self.servingGrams = servingGrams
    self.nutrients = nutrients
    self.foundFields = foundFields
  }
}

public enum LabelParser {
  private enum Field: String {
    case calories, protein, carbs, fat, fiber, sugar, saturatedFat, sodium, cholesterol, potassium

    var expectsMilligrams: Bool {
      self == .sodium || self == .cholesterol || self == .potassium
    }
  }

  public static func parse(_ lines: [String]) -> ParsedLabel {
    let cleaned = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    var result = ParsedLabel()
    var usedValueLines: Set<Int> = []

    for (i, line) in cleaned.enumerated() {
      let lower = line.lowercased()
      if lower.contains("serving size") {
        var text = valueAfter(line, matching: /serving\s+size[:\s]*/.ignoresCase())
        if text.isEmpty, i + 1 < cleaned.count, !looksLikeNutrientHeader(cleaned[i + 1]) {
          text = cleaned[i + 1]
          usedValueLines.insert(i + 1)
        }
        if !text.isEmpty {
          result.servingLabel = text
          result.servingGrams = ProductLookup.parseServingGrams(text)
        }
        break
      }
    }

    if result.servingLabel == nil,
       let per100Index = cleaned.firstIndex(where: { $0.contains(/per\s*100\s*(?:g|ml)\b/.ignoresCase()) }) {
      result.servingLabel = "100 g"
      result.servingGrams = 100
      usedValueLines.insert(per100Index)
    }

    for (i, line) in cleaned.enumerated() {
      let lower = line.lowercased()
      if isIgnoredLine(lower) { continue }
      guard let match = matchField(lower) else { continue }
      if result.foundFields.contains(match.field.rawValue) { continue }

      let remainder = line.replacing(match.labelPattern, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
      var value = extractValue(from: remainder, field: match.field, isSalt: match.isSalt)

      if value == nil, i + 1 < cleaned.count, !usedValueLines.contains(i + 1),
         !looksLikeNutrientHeader(cleaned[i + 1]) {
        if let v = extractValue(from: cleaned[i + 1], field: match.field, isSalt: match.isSalt) {
          value = v
          usedValueLines.insert(i + 1)
        }
      }

      if value == nil, i > 0, !usedValueLines.contains(i - 1),
         !looksLikeNutrientHeader(cleaned[i - 1]),
         !cleaned[i - 1].lowercased().contains("serving") {
        if let v = extractValue(from: cleaned[i - 1], field: match.field, isSalt: match.isSalt) {
          value = v
          usedValueLines.insert(i - 1)
        }
      }

      guard let raw = value else { continue }
      let finalValue = match.isSalt ? raw * 400 : raw
      assign(finalValue, to: match.field, in: &result)
    }

    return result
  }

  private static func isIgnoredLine(_ lower: String) -> Bool {
    lower.contains("calories from fat")
      || lower.contains("added sugar")
      || lower.contains("includes") && lower.contains("sugar")
      || lower.contains("trans fat")
      || lower.contains("polyunsaturated")
      || lower.contains("monounsaturated")
  }

  private static func looksLikeNutrientHeader(_ line: String) -> Bool {
    let lower = line.lowercased()
    if isIgnoredLine(lower) { return true }
    if lower.contains("serving size") || lower.contains("amount per") || lower.contains("daily value") {
      return true
    }
    return matchField(lower) != nil
  }

  private struct FieldMatch {
    let field: Field
    let labelPattern: Regex<Substring>
    let isSalt: Bool
  }

  private static func matchField(_ lower: String) -> FieldMatch? {
    let patterns: [(Field, Regex<Substring>, Bool)] = [
      (.calories, /^calories\b/.ignoresCase(), false),
      (.calories, /^energy\b/.ignoresCase(), false),
      (.saturatedFat, /^(?:of\s+which\s+)?sat(?:urated|\.)?\s*(?:fat|saturates)\b|^of\s+which\s+saturates\b|^saturates\b/.ignoresCase(), false),
      (.fat, /^(?:total\s+)?fat\b/.ignoresCase(), false),
      (.cholesterol, /^cholesterol\b/.ignoresCase(), false),
      (.sodium, /^sodium\b/.ignoresCase(), false),
      (.sodium, /^salt\b/.ignoresCase(), true),
      (.fiber, /^(?:dietary\s+)?fib(?:er|re)\b/.ignoresCase(), false),
      (.sugar, /^(?:total\s+)?sugars?\b|^of\s+which\s+sugars?\b/.ignoresCase(), false),
      (.carbs, /^(?:total\s+)?carbohydrates?\b|^carbs?\b/.ignoresCase(), false),
      (.protein, /^proteins?\b/.ignoresCase(), false),
      (.potassium, /^potassium\b/.ignoresCase(), false),
    ]
    for (field, regex, isSalt) in patterns {
      if lower.contains(regex) {
        return FieldMatch(field: field, labelPattern: regex, isSalt: isSalt)
      }
    }
    return nil
  }

  private static func valueAfter(_ line: String, matching pattern: Regex<Substring>) -> String {
    guard let match = line.firstMatch(of: pattern) else { return "" }
    return String(line[match.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func extractValue(from rawText: String, field: Field, isSalt: Bool) -> Double? {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }

    if field == .calories {
      if let kcalMatch = text.firstMatch(of: /(\d+(?:[.,]\d+)?)\s*kcal\b/.ignoresCase()),
         let v = parseNumber(String(kcalMatch.1)), v >= 0 {
        return v
      }
      if text.contains(/(?:\b|\d)kj\b/.ignoresCase()) && !text.contains(/(?:\b|\d)kcal\b/.ignoresCase()) {
        if let kjMatch = text.firstMatch(of: /(\d+(?:[.,]\d+)?)\s*kj\b/.ignoresCase()),
           let kj = parseNumber(String(kjMatch.1)), kj >= 0 {
          return (kj / 4.184).rounded()
        }
        return nil
      }
      let normalized = normalizeCalorieDigits(text)
      for token in normalized.split(whereSeparator: \.isWhitespace) {
        let s = String(token).trimmingCharacters(in: CharacterSet(charactersIn: ":;,()"))
        if s.hasSuffix("%") { continue }
        if let v = parseNumber(s), v >= 0, v <= 5000 { return v }
      }
      return nil
    }

    let normalized = normalizeNutrientText(text)
    if let lessMatch = normalized.firstMatch(of: /<\s*(\d+(?:[.,]\d+)?)\s*(mg|g)\b/.ignoresCase()) {
      let unit = lessMatch.2.lowercased()
      let rawVal = parseNumber(String(lessMatch.1)) ?? 1
      let half = rawVal / 2
      if field.expectsMilligrams && !isSalt && unit == "g" { return half * 1000 }
      if (!field.expectsMilligrams || isSalt) && unit == "mg" { return half / 1000 }
      return half
    }

    if let unitMatch = normalized.firstMatch(of: /(\d+(?:[.,]\d+)?)\s*(mg|g)\b/.ignoresCase()) {
      guard let num = parseNumber(String(unitMatch.1)), num >= 0 else { return nil }
      let unit = unitMatch.2.lowercased()
      if field.expectsMilligrams && !isSalt && unit == "g" { return num * 1000 }
      if (!field.expectsMilligrams || isSalt) && unit == "mg" { return num / 1000 }
      return num
    }

    // Bare "9" misread for "g", e.g. "Total Fat 89 10%".
    if !field.expectsMilligrams || isSalt,
       let slipMatch = normalized.firstMatch(of: /^(\d+)9(?=\s+\d+\s*%|\s*$)/),
       let num = Double(slipMatch.1), num >= 0, num <= 100 {
      return num
    }

    if let bareMatch = normalized.firstMatch(of: /^(\d+(?:[.,]\d+)?)(?=\s+\d+\s*%|\s*$)/),
       let num = parseNumber(String(bareMatch.1)), num >= 0 {
      return num
    }

    return nil
  }

  private static func normalizeCalorieDigits(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).map { token in
      let chars = Array(token)
      guard chars.contains(where: \.isNumber) else { return String(token) }
      return String(chars.map { c in
        if c == "O" || c == "o" { return "0" }
        if c == "l" || c == "I" { return "1" }
        return c
      })
    }.joined(separator: " ")
  }

  private static func normalizeNutrientText(_ text: String) -> String {
    let tokens = text.split(whereSeparator: \.isWhitespace)
    return tokens.enumerated().map { idx, token in
      let s = String(token)
      let next = idx + 1 < tokens.count ? String(tokens[idx + 1]).lowercased() : ""
      let nextIsUnit = next == "g" || next == "mg"
      let lower = s.lowercased()
      if lower == "o" && nextIsUnit { return "0" }
      if lower == "og" || lower == "omg" { return "0" + lower.dropFirst() }
      if (s == "l" || s == "I") && nextIsUnit { return "1" }
      if lower == "lg" || lower == "lmg" || s == "Ig" || s == "Img" { return "1" + lower.dropFirst() }

      let chars = Array(s)
      guard chars.contains(where: \.isNumber) else { return s }
      let suffixIsUnit = lower.hasSuffix("mg") ? 2 : (lower.hasSuffix("g") ? 1 : 0)
      let end = chars.count - suffixIsUnit
      var out = ""
      for i in 0..<chars.count {
        let c = chars[i]
        if i < end && (c == "O" || c == "o") {
          out.append("0")
        } else if i < end && (c == "l" || c == "I") {
          out.append("1")
        } else {
          out.append(c)
        }
      }
      return out
    }.joined(separator: " ")
  }

  private static func parseNumber(_ raw: String) -> Double? {
    if raw.wholeMatch(of: /^\d{1,3}(?:,\d{3})+(?:\.\d+)?$/) != nil {
      return Double(raw.replacing(",", with: ""))
    }
    return Double(raw.replacing(",", with: "."))
  }

  private static func assign(_ value: Double, to field: Field, in label: inout ParsedLabel) {
    label.foundFields.insert(field.rawValue)
    switch field {
    case .calories: label.nutrients.calories = value
    case .protein: label.nutrients.protein = value
    case .carbs: label.nutrients.carbs = value
    case .fat: label.nutrients.fat = value
    case .fiber: label.nutrients.fiber = value
    case .sugar: label.nutrients.sugar = value
    case .saturatedFat: label.nutrients.saturatedFat = value
    case .sodium: label.nutrients.sodium = value
    case .cholesterol: label.nutrients.cholesterol = value
    case .potassium: label.nutrients.potassium = value
    }
  }
}
