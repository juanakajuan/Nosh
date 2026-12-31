import Foundation

public struct ProductLookup: Sendable {
  private static let userAgent = "Nosh/1.0 (iOS food tracker)"
  private static let timeout: TimeInterval = 8
  private static let maxKcalPer100g = 950.0
  private static let offFields = "code,product_name,product_name_en,brands,serving_size,serving_quantity,nutriments"

  private let usdaKey: String
  private let session: URLSession

  public init(usdaKey: String = "DEMO_KEY", session: URLSession = .shared) {
    self.usdaKey = usdaKey
    self.session = session
  }

  /// nil when not found. Throws if Open Food Facts fails and no USDA match is found.
  public func product(barcode: String) async throws -> Food? {
    let digits = barcode.filter(\.isNumber)
    guard !digits.isEmpty else { return nil }
    let variants = Barcode.variants(digits)

    var offFood: Food?
    var offError: Error?
    do {
      if let data = try await fetch(offProductURL(code: digits)) {
        offFood = try Self.openFoodFactsProduct(data)
      }
    } catch {
      offError = error
    }

    if let offFood { return offFood }

    for code in usdaBarcodeCandidates(digits) {
      do {
        guard let data = try await fetch(usdaSearchURL(query: code, pageSize: 5)) else { continue }
        let match = try Self.usdaFoods(data).first { food in
          food.barcode.map { !Barcode.variants($0).isDisjoint(with: variants) } ?? false
        }
        if let match { return match }
      } catch is CancellationError {
        throw CancellationError()
      } catch { continue }
    }
    // Open Food Facts is the larger barcode database. Without its answer, "not found" would be a guess.
    if let offError { throw offError }
    return nil
  }

  /// Packaged products by name, for when local results are not enough.
  /// If the first response has usable rows, publish them while the other request finishes.
  public func search(
    _ query: String, limit: Int = 20,
    onPartial: (@Sendable ([Food]) async -> Void)? = nil
  ) async throws -> [Food] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, limit > 0 else { return [] }

    let pageSize = max(limit, 10)
    return try await withThrowingTaskGroup(of: Result<[Food], Error>.self) { group in
      group.addTask {
        do {
          let data = try await fetch(offSearchURL(query: trimmed, pageSize: pageSize))
          return .success(try data.map(Self.openFoodFactsHits) ?? [])
        } catch { return .failure(error) }
      }
      group.addTask {
        do {
          let data = try await fetch(usdaSearchURL(query: trimmed, pageSize: pageSize))
          return .success(try data.map(Self.usdaFoods) ?? [])
        } catch { return .failure(error) }
      }

      var combined: [Food] = []
      var displayed: [Food] = []
      var firstError: Error?
      for try await response in group {
        try Task.checkCancellation()
        switch response {
        case .success(let foods):
          combined.append(contentsOf: foods)
          if !group.isEmpty, let onPartial {
            // Reserve space for the second provider without moving a row under a tap.
            displayed = rankedProducts(foods, query: trimmed, limit: max(1, limit / 2))
            if !displayed.isEmpty { await onPartial(displayed) }
          }
        case .failure(let error):
          if let firstError { throw firstError }
          firstError = error
        }
      }
      return rankedProducts(combined, query: trimmed, limit: limit, keeping: displayed)
    }
  }

  private func rankedProducts(_ foods: [Food], query: String, limit: Int, keeping displayed: [Food] = []) -> [Food] {
    var seenBarcodes: Set<String> = []
    var seenIDs = Set(displayed.map(\.id))
    for food in displayed {
      if let barcode = food.barcode, !barcode.isEmpty { seenBarcodes.formUnion(Barcode.variants(barcode)) }
    }
    var unique: [Food] = []
    for food in foods {
      guard !seenIDs.contains(food.id) else { continue }
      if let barcode = food.barcode, !barcode.isEmpty {
        let variants = Barcode.variants(barcode)
        if !seenBarcodes.isDisjoint(with: variants) { continue }
        seenBarcodes.formUnion(variants)
      }
      seenIDs.insert(food.id)
      unique.append(food)
    }

    let queryWords = SearchText.contentWords(query)
    let ranked = unique.enumerated().sorted { lhs, rhs in
      let lScore = matchCount(food: lhs.element, queryWords: queryWords)
      let rScore = matchCount(food: rhs.element, queryWords: queryWords)
      return lScore != rScore ? lScore > rScore : lhs.offset < rhs.offset
    }
    return displayed + ranked.prefix(limit - displayed.count).map(\.element)
  }

  static func openFoodFactsProduct(_ data: Data) throws -> Food? {
    let response = try JSONDecoder().decode(OFFProductResponse.self, from: data)
    if response.status == 0 { return nil }
    guard let product = response.product else { return nil }
    return buildOFFFood(product, fallbackCode: response.code)
  }

  static func openFoodFactsHits(_ data: Data) throws -> [Food] {
    let response = try JSONDecoder().decode(OFFSearchResponse.self, from: data)
    return response.hits.compactMap { buildOFFFood($0, fallbackCode: nil) }
  }

  static func usdaFoods(_ data: Data) throws -> [Food] {
    let response = try JSONDecoder().decode(USDASearchResponse.self, from: data)
    return response.foods.compactMap(buildUSDAFood)
  }

  // MARK: - Networking

  private func fetch(_ url: URL) async throws -> Data? {
    var request = URLRequest(url: url, timeoutInterval: Self.timeout)
    request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }
    if http.statusCode == 404 { return nil }
    guard (200...299).contains(http.statusCode) else {
      throw URLError(.badServerResponse)
    }
    return data
  }

  private func offProductURL(code: String) -> URL {
    var components = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json")!
    components.queryItems = [URLQueryItem(name: "fields", value: Self.offFields)]
    return components.url!
  }

  private func offSearchURL(query: String, pageSize: Int) -> URL {
    var components = URLComponents(string: "https://search.openfoodfacts.org/search")!
    components.queryItems = [
      URLQueryItem(name: "q", value: query),
      URLQueryItem(name: "page_size", value: String(pageSize)),
      URLQueryItem(name: "fields", value: "code,product_name,brands,serving_size,serving_quantity,nutriments"),
    ]
    return components.url!
  }

  private func usdaSearchURL(query: String, pageSize: Int) -> URL {
    var components = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
    components.queryItems = [
      URLQueryItem(name: "api_key", value: usdaKey),
      URLQueryItem(name: "query", value: query),
      URLQueryItem(name: "dataType", value: "Branded"),
      URLQueryItem(name: "pageSize", value: String(pageSize)),
    ]
    return components.url!
  }

  private func usdaBarcodeCandidates(_ digits: String) -> [String] {
    if digits.count < 14 {
      let padded = String(repeating: "0", count: 14 - digits.count) + digits
      return [digits, padded]
    }
    return [digits]
  }

  private func matchCount(food: Food, queryWords: [String]) -> Int {
    guard !queryWords.isEmpty else { return 0 }
    let text = SearchText.words("\(food.name) \(food.brand ?? "")")
    return queryWords.reduce(0) { count, word in
      count + (text.contains { $0.hasPrefix(word) } ? 1 : 0)
    }
  }

  // MARK: - Mapping

  private static func buildOFFFood(_ item: OFFProduct, fallbackCode: String?) -> Food? {
    let rawCode = (item.code ?? fallbackCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rawName = item.productName?.trimmingCharacters(in: .whitespacesAndNewlines)
      .nilIfEmpty ?? item.productNameEn?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    guard let rawName, !rawCode.isEmpty else { return nil }

    let name = tidyName(rawName)
    let brand = tidyBrand(item.brands?.firstValue)
    let n = item.nutriments

    let hasPer100g = n?.hasAnyPer100g ?? false
    let hasPerServing = n?.hasAnyPerServing ?? false
    let servingGrams = positive(item.servingQuantity?.value) ?? parseServingGrams(item.servingSize)
    let servingText = item.servingSize?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

    let base: Nutrients
    let servings: [Serving]
    if !hasPer100g && hasPerServing {
      guard let found = offNutrients(n, suffix: .serving) else { return nil }
      base = found
      if let g = servingGrams {
        let label = servingText ?? "\(formatGrams(g)) g"
        servings = [
          Serving(label: label, scale: 1, grams: g),
          Serving(label: "1 g", scale: 1 / g, grams: 1),
        ]
      } else {
        servings = [Serving(label: servingText ?? "1 serving", scale: 1)]
      }
    } else {
      guard let found = offNutrients(n, suffix: .per100g) else { return nil }
      base = found
      servings = makeServings(grams: servingGrams, householdText: servingText)
    }

    return Food(
      id: "off:\(rawCode)", source: .openFoodFacts, name: name, brand: brand,
      barcode: rawCode, base: base, servings: servings)
  }

  private enum OFFSuffix { case per100g, serving }

  /// nil when the listing has no usable calories. Zero is a real value, so it must not stand in for unknown.
  private static func offNutrients(_ n: OFFNutriments?, suffix: OFFSuffix) -> Nutrients? {
    guard let n else { return nil }
    let kcalRaw: Double?
    let protein: Double?
    let carbs: Double?
    let fat: Double?
    let fiber: Double?
    let sugar: Double?
    let satFat: Double?
    let sodiumG: Double?
    let cholesterolG: Double?
    let potassiumG: Double?

    switch suffix {
    case .per100g:
      kcalRaw = n.energyKcal100g?.value ?? (n.energyKj100g?.value ?? n.energy100g?.value).map { $0 / 4.184 }
      protein = n.proteins100g?.value
      carbs = n.carbohydrates100g?.value
      fat = n.fat100g?.value
      fiber = n.fiber100g?.value
      sugar = n.sugars100g?.value
      satFat = n.saturatedFat100g?.value
      sodiumG = n.sodium100g?.value
      cholesterolG = n.cholesterol100g?.value
      potassiumG = n.potassium100g?.value
    case .serving:
      kcalRaw = n.energyKcalServing?.value ?? (n.energyKjServing?.value ?? n.energyServing?.value).map { $0 / 4.184 }
      protein = n.proteinsServing?.value
      carbs = n.carbohydratesServing?.value
      fat = n.fatServing?.value
      fiber = n.fiberServing?.value
      sugar = n.sugarsServing?.value
      satFat = n.saturatedFatServing?.value
      sodiumG = n.sodiumServing?.value
      cholesterolG = n.cholesterolServing?.value
      potassiumG = n.potassiumServing?.value
    }

    guard let validKcal = validCalories(kcalRaw, isPer100g: suffix == .per100g) else { return nil }
    return Nutrients(
      calories: validKcal,
      protein: nonNegative(protein) ?? 0,
      carbs: nonNegative(carbs) ?? 0,
      fat: nonNegative(fat) ?? 0,
      fiber: nonNegative(fiber),
      sugar: nonNegative(sugar),
      saturatedFat: nonNegative(satFat),
      sodium: nonNegative(sodiumG).map { $0 * 1000 },
      cholesterol: nonNegative(cholesterolG).map { $0 * 1000 },
      potassium: nonNegative(potassiumG).map { $0 * 1000 })
  }

  private static func buildUSDAFood(_ item: USDAFood) -> Food? {
    guard let rawName = item.description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else {
      return nil
    }
    let name = tidyName(rawName)
    let rawBrand = item.brandName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      ?? item.brandOwner?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    let brand = tidyBrand(rawBrand)

    var byID: [Int: Double] = [:]
    for nutrient in item.foodNutrients ?? [] {
      if let id = nutrient.nutrientId, let value = nutrient.value {
        byID[id] = value
      }
    }

    guard let calories = validCalories(byID[1008], isPer100g: true) else { return nil }
    let base = Nutrients(
      calories: calories,
      protein: nonNegative(byID[1003]) ?? 0,
      carbs: nonNegative(byID[1005]) ?? 0,
      fat: nonNegative(byID[1004]) ?? 0,
      fiber: nonNegative(byID[1079]),
      sugar: nonNegative(byID[2000]),
      saturatedFat: nonNegative(byID[1258]),
      sodium: nonNegative(byID[1093]),
      cholesterol: nonNegative(byID[1253]),
      potassium: nonNegative(byID[1092]))

    let servingGrams = usdaServingGrams(size: item.servingSize, unit: item.servingSizeUnit)
    let household = item.householdServingFullText?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    let barcode = item.gtinUpc?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

    return Food(
      id: "fdc:\(item.fdcId)", source: .openFoodFacts, name: name, brand: brand,
      barcode: barcode, base: base, servings: makeServings(grams: servingGrams, householdText: household))
  }

  private static func usdaServingGrams(size: Double?, unit: String?) -> Double? {
    guard let size = positive(size) else { return nil }
    switch unit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case nil, "", "g", "grm", "gram", "grams", "ml", "mlt": return size
    case "oz", "oz.", "ounce", "ounces": return size * 28.3495
    case "lb", "lbs", "pound", "pounds": return size * 453.592
    default: return nil
    }
  }

  private static func makeServings(grams: Double?, householdText: String?) -> [Serving] {
    var result: [Serving] = []
    if let grams, grams > 0 {
      let label = householdText ?? "1 serving (\(formatGrams(grams)) g)"
      result.append(Serving(label: label, scale: grams / 100, grams: grams))
    }
    result.append(Serving(label: "100 g", scale: 1, grams: 100))
    result.append(Serving(label: "1 g", scale: 0.01, grams: 1))
    return result
  }

  private static func validCalories(_ raw: Double?, isPer100g: Bool) -> Double? {
    guard let raw, raw.isFinite, raw >= 0 else { return nil }
    if isPer100g && raw > maxKcalPer100g { return nil }
    return raw
  }

  private static func nonNegative(_ value: Double?) -> Double? {
    guard let value, value.isFinite, value >= 0 else { return nil }
    return value
  }

  private static func positive(_ value: Double?) -> Double? {
    guard let value, value.isFinite, value > 0 else { return nil }
    return value
  }

  private static func formatGrams(_ grams: Double) -> String {
    if grams.isFinite, grams.rounded() == grams, abs(grams) < Double(Int.max) {
      return String(Int(grams))
    }
    return String(format: "%.1f", grams)
  }

  static func parseServingGrams(_ text: String?) -> Double? {
    guard let text else { return nil }
    if let match = text.firstMatch(of: /\((\d+(?:[.,]\d+)?)\s*(?:g|ml)\b/.ignoresCase()) {
      return positive(Double(match.1.replacing(",", with: ".")))
    }
    if let match = text.firstMatch(of: /(\d+(?:[.,]\d+)?)\s*(?:g|ml)\b/.ignoresCase()) {
      return positive(Double(match.1.replacing(",", with: ".")))
    }
    return nil
  }

  static func tidyName(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let letters = trimmed.filter(\.isLetter)
    guard letters.count > 4, letters.allSatisfy(\.isUppercase) else { return trimmed }
    return titleCaseKeepingApostrophes(trimmed)
  }

  static func tidyBrand(_ raw: String?) -> String? {
    guard let raw else { return nil }
    var first = raw.split(separator: ",").first.map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    } ?? ""
    if let match = first.prefixMatch(of: /^[a-z]{2}:/.ignoresCase()) {
      first = String(first[match.endIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard !first.isEmpty else { return nil }
    let letters = first.filter(\.isLetter)
    if !letters.isEmpty && (letters.allSatisfy(\.isUppercase) || letters.allSatisfy(\.isLowercase)) {
      return titleCaseKeepingApostrophes(first)
    }
    return first
  }

  private static func titleCaseKeepingApostrophes(_ text: String) -> String {
    let lower = text.lowercased()
    var result = ""
    var capitalizeNext = true
    for char in lower {
      if capitalizeNext && char.isLetter {
        result.append(contentsOf: char.uppercased())
        capitalizeNext = false
      } else {
        result.append(char)
        if char.isWhitespace || char == "-" || char == "/" || char == "(" {
          capitalizeNext = true
        } else if char.isLetter || char.isNumber || char == "'" || char == "’" {
          capitalizeNext = false
        }
      }
    }
    return result
  }
}

private extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Wire models

private struct FlexibleDouble: Decodable {
  let value: Double
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let d = try? container.decode(Double.self) {
      value = d
    } else if let s = try? container.decode(String.self),
              let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacing(",", with: ".")) {
      value = d
    } else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected number or numeric string")
    }
  }
}

private struct FlexibleBrands: Decodable {
  let firstValue: String?
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let s = try? container.decode(String.self) {
      firstValue = s
    } else if let arr = try? container.decode([String].self) {
      firstValue = arr.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    } else {
      firstValue = nil
    }
  }
}

private struct OFFProductResponse: Decodable {
  let code: String?
  let status: Int?
  let product: OFFProduct?
}

private struct OFFSearchResponse: Decodable {
  let hits: [OFFProduct]
}

private struct OFFProduct: Decodable {
  let code: String?
  let productName: String?
  let productNameEn: String?
  let brands: FlexibleBrands?
  let servingSize: String?
  let servingQuantity: FlexibleDouble?
  let nutriments: OFFNutriments?

  enum CodingKeys: String, CodingKey {
    case code
    case productName = "product_name"
    case productNameEn = "product_name_en"
    case brands
    case servingSize = "serving_size"
    case servingQuantity = "serving_quantity"
    case nutriments
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    code = try? c.decode(String.self, forKey: .code)
    productName = try? c.decode(String.self, forKey: .productName)
    productNameEn = try? c.decode(String.self, forKey: .productNameEn)
    brands = try? c.decode(FlexibleBrands.self, forKey: .brands)
    servingSize = try? c.decode(String.self, forKey: .servingSize)
    servingQuantity = try? c.decode(FlexibleDouble.self, forKey: .servingQuantity)
    nutriments = try? c.decode(OFFNutriments.self, forKey: .nutriments)
  }
}

private struct OFFNutriments: Decodable {
  let energyKcal100g: FlexibleDouble?
  let energyKj100g: FlexibleDouble?
  let energy100g: FlexibleDouble?
  let proteins100g: FlexibleDouble?
  let carbohydrates100g: FlexibleDouble?
  let fat100g: FlexibleDouble?
  let fiber100g: FlexibleDouble?
  let sugars100g: FlexibleDouble?
  let saturatedFat100g: FlexibleDouble?
  let sodium100g: FlexibleDouble?
  let cholesterol100g: FlexibleDouble?
  let potassium100g: FlexibleDouble?

  let energyKcalServing: FlexibleDouble?
  let energyKjServing: FlexibleDouble?
  let energyServing: FlexibleDouble?
  let proteinsServing: FlexibleDouble?
  let carbohydratesServing: FlexibleDouble?
  let fatServing: FlexibleDouble?
  let fiberServing: FlexibleDouble?
  let sugarsServing: FlexibleDouble?
  let saturatedFatServing: FlexibleDouble?
  let sodiumServing: FlexibleDouble?
  let cholesterolServing: FlexibleDouble?
  let potassiumServing: FlexibleDouble?

  var hasAnyPer100g: Bool {
    energyKcal100g != nil || energyKj100g != nil || energy100g != nil
      || proteins100g != nil || carbohydrates100g != nil || fat100g != nil
  }

  var hasAnyPerServing: Bool {
    energyKcalServing != nil || energyKjServing != nil || energyServing != nil
      || proteinsServing != nil || carbohydratesServing != nil || fatServing != nil
  }

  enum CodingKeys: String, CodingKey {
    case energyKcal100g = "energy-kcal_100g"
    case energyKj100g = "energy-kj_100g"
    case energy100g = "energy_100g"
    case proteins100g = "proteins_100g"
    case carbohydrates100g = "carbohydrates_100g"
    case fat100g = "fat_100g"
    case fiber100g = "fiber_100g"
    case sugars100g = "sugars_100g"
    case saturatedFat100g = "saturated-fat_100g"
    case sodium100g = "sodium_100g"
    case cholesterol100g = "cholesterol_100g"
    case potassium100g = "potassium_100g"
    case energyKcalServing = "energy-kcal_serving"
    case energyKjServing = "energy-kj_serving"
    case energyServing = "energy_serving"
    case proteinsServing = "proteins_serving"
    case carbohydratesServing = "carbohydrates_serving"
    case fatServing = "fat_serving"
    case fiberServing = "fiber_serving"
    case sugarsServing = "sugars_serving"
    case saturatedFatServing = "saturated-fat_serving"
    case sodiumServing = "sodium_serving"
    case cholesterolServing = "cholesterol_serving"
    case potassiumServing = "potassium_serving"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    energyKcal100g = try? c.decode(FlexibleDouble.self, forKey: .energyKcal100g)
    energyKj100g = try? c.decode(FlexibleDouble.self, forKey: .energyKj100g)
    energy100g = try? c.decode(FlexibleDouble.self, forKey: .energy100g)
    proteins100g = try? c.decode(FlexibleDouble.self, forKey: .proteins100g)
    carbohydrates100g = try? c.decode(FlexibleDouble.self, forKey: .carbohydrates100g)
    fat100g = try? c.decode(FlexibleDouble.self, forKey: .fat100g)
    fiber100g = try? c.decode(FlexibleDouble.self, forKey: .fiber100g)
    sugars100g = try? c.decode(FlexibleDouble.self, forKey: .sugars100g)
    saturatedFat100g = try? c.decode(FlexibleDouble.self, forKey: .saturatedFat100g)
    sodium100g = try? c.decode(FlexibleDouble.self, forKey: .sodium100g)
    cholesterol100g = try? c.decode(FlexibleDouble.self, forKey: .cholesterol100g)
    potassium100g = try? c.decode(FlexibleDouble.self, forKey: .potassium100g)

    energyKcalServing = try? c.decode(FlexibleDouble.self, forKey: .energyKcalServing)
    energyKjServing = try? c.decode(FlexibleDouble.self, forKey: .energyKjServing)
    energyServing = try? c.decode(FlexibleDouble.self, forKey: .energyServing)
    proteinsServing = try? c.decode(FlexibleDouble.self, forKey: .proteinsServing)
    carbohydratesServing = try? c.decode(FlexibleDouble.self, forKey: .carbohydratesServing)
    fatServing = try? c.decode(FlexibleDouble.self, forKey: .fatServing)
    fiberServing = try? c.decode(FlexibleDouble.self, forKey: .fiberServing)
    sugarsServing = try? c.decode(FlexibleDouble.self, forKey: .sugarsServing)
    saturatedFatServing = try? c.decode(FlexibleDouble.self, forKey: .saturatedFatServing)
    sodiumServing = try? c.decode(FlexibleDouble.self, forKey: .sodiumServing)
    cholesterolServing = try? c.decode(FlexibleDouble.self, forKey: .cholesterolServing)
    potassiumServing = try? c.decode(FlexibleDouble.self, forKey: .potassiumServing)
  }
}

private struct USDASearchResponse: Decodable {
  let foods: [USDAFood]
}

private struct USDAFood: Decodable {
  let fdcId: Int
  let description: String?
  let brandName: String?
  let brandOwner: String?
  let gtinUpc: String?
  let servingSize: Double?
  let servingSizeUnit: String?
  let householdServingFullText: String?
  let foodNutrients: [USDANutrient]?
}

private struct USDANutrient: Decodable {
  let nutrientId: Int?
  let value: Double?
}
