import Foundation
import os
import SQLite3

public struct Restaurant: Hashable, Sendable, Identifiable {
  public let name: String
  public let itemCount: Int
  public var id: String { name }
  fileprivate let searchName: String

  init(name: String, itemCount: Int) {
    self.name = name
    self.itemCount = itemCount
    searchName = SearchText.words(name).joined()
  }
}

public struct SearchResults: Sendable {
  /// Set when the query names a chain, so the screen can offer its whole menu.
  public var restaurant: Restaurant?
  public var foods: [Food] = []
  public init(restaurant: Restaurant? = nil, foods: [Food] = []) {
    self.restaurant = restaurant
    self.foods = foods
  }
}

/// The bundled read-only food database: USDA foods and restaurant menus, searched on the device.
public actor Catalog {
  private nonisolated(unsafe) let db: OpaquePointer
  public nonisolated let restaurants: [Restaurant]
  private let restaurantKeys: [String: Restaurant]

  private static let logger = Logger(subsystem: "app.nosh.ios", category: "Catalog")

  public enum Failure: Error { case cannotOpen(String) }

  public init(url: URL) throws {
    var handle: OpaquePointer?
    let uri = "file:\(url.path(percentEncoded: true))?immutable=1"
    guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
      let handle
    else {
      if let handle { sqlite3_close_v2(handle) }
      throw Failure.cannotOpen(url.path)
    }
    var list: [Restaurant] = []
    do {
      try Self.query(handle, "SELECT name, item_count FROM restaurant ORDER BY name COLLATE NOCASE", []) { row in
        list.append(Restaurant(name: Self.text(row, 0) ?? "", itemCount: Int(sqlite3_column_int(row, 1))))
      }
    } catch {
      sqlite3_close_v2(handle)
      throw error
    }
    db = handle
    restaurants = list
    var keys: [String: Restaurant] = [:]
    for r in list { keys[r.searchName] = r }
    let aliases = [
      "cfa": "Chick-fil-A", "chickfila": "Chick-fil-A", "chickfilet": "Chick-fil-A", "mcd": "McDonald's",
      "mcds": "McDonald's", "bk": "Burger King", "dunkindonuts": "Dunkin'", "innout": "In-N-Out Burger",
      "sbux": "Starbucks", "panera": "Panera Bread", "tacobell": "Taco Bell", "dq": "Dairy Queen",
      "panda": "Panda Express", "popeye": "Popeyes", "longhorn": "LongHorn Steakhouse", "outback": "Outback Steakhouse",
      "papajohn": "Papa John's", "jerseymikes": "Jersey Mike's Subs", "potbelly": "Potbelly Sandwich Shop",
      "checkers": "Checkers & Rally's", "rallys": "Checkers & Rally's", "steaknshake": "Steak 'N Shake",
    ]
    for (alias, name) in aliases { keys[alias] = list.first { $0.name == name } ?? keys[alias] }
    restaurantKeys = keys
  }

  deinit { sqlite3_close_v2(db) }

  public nonisolated func restaurants(matching text: String) -> [Restaurant] {
    guard !text.isEmpty else { return restaurants }
    let query = SearchText.words(text).joined()
    return restaurants.filter { $0.searchName.contains(query) }
  }

  /// Finds a chain named anywhere in the text and returns the words left over.
  public nonisolated func splitRestaurant(_ text: String) -> (restaurant: Restaurant, rest: String)? {
    let words = SearchText.words(text)
    for length in stride(from: min(5, words.count), through: 1, by: -1) {
      for start in 0...(words.count - length) {
        if let hit = restaurantKeys[words[start..<start + length].joined()] {
          let rest = Array(words[..<start]) + Array(words[(start + length)...])
          return (hit, SearchText.contentWords(rest.joined(separator: " ")).joined(separator: " "))
        }
      }
    }
    return nil
  }

  public func search(_ text: String, in brand: String? = nil, limit: Int = 40) -> SearchResults {
    if let brand { return SearchResults(foods: match(text, brand: brand, limit: limit)) }
    if let (restaurant, rest) = splitRestaurant(text) {
      if rest.isEmpty { return SearchResults(restaurant: restaurant, foods: menu(restaurant.name, limit: limit)) }
      let own = match(rest, brand: restaurant.name, limit: limit)
      let seen = Set(own.map(\.id))
      return SearchResults(
        restaurant: restaurant, foods: own + match(text, brand: nil, limit: limit).filter { !seen.contains($0.id) })
    }
    return SearchResults(foods: match(text, brand: nil, limit: limit))
  }

  public func menu(_ brand: String, limit: Int = 5000) -> [Food] {
    let sql = "SELECT \(Self.columns) FROM food WHERE brand = ? ORDER BY rank DESC, name LIMIT \(limit)"
    let prefix = SearchText.words(brand)
    var out: [Food] = []
    do {
      try Self.query(db, sql, [brand]) { row in
        if let food = Self.food(row, brandPrefix: prefix) { out.append(food) }
      }
    } catch {
      Self.logger.error("Catalog menu query failed: \(error)")
    }
    return out
  }

  // MARK: Matching

  private static let columns =
    "key, source, name, brand, category, kcal, protein, carbs, fat, fiber, sugar, satfat, sodium, cholesterol, potassium, servings, rank, guide_year"

  private func match(_ text: String, brand: String?, limit: Int, loose: Bool = true) -> [Food] {
    let words = SearchText.contentWords(text)
    guard !words.isEmpty else { return [] }
    let all = run(words, joined: " AND ", brand: brand)
    // A looser pass keeps a typo or an extra word from giving an empty screen.
    let found = loose && all.isEmpty && words.count > 1 ? run(words, joined: " OR ", brand: brand) : all
    return found.map { ($0.food, Self.score($0.food, rank: $0.rank, words: words, inChain: brand != nil)) }
      .sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
  }

  private func run(_ words: [String], joined: String, brand: String?) -> [(food: Food, rank: Double)] {
    let terms = words.map { word -> String in
      let own = "\"\(word)\"*"
      guard let other = SearchText.synonyms[word] else { return own }
      return "(\(own) OR \"\(other)\")"
    }.joined(separator: joined)
    let filter = brand == nil ? "" : "AND f.brand = ?"
    let sql = """
      SELECT \(Self.columns.split(separator: ", ").map { "f.\($0)" }.joined(separator: ", "))
      FROM food_fts JOIN food f ON f.id = food_fts.rowid
      WHERE food_fts MATCH ? \(filter) ORDER BY bm25(food_fts) - 6 * f.rank LIMIT 150
      """
    var out: [(Food, Double)] = []
    do {
      try Self.query(db, sql, [terms] + (brand.map { [$0] } ?? [])) { row in
        guard let food = Self.food(row) else { return }
        // An item a chain names after itself is its standard one, so "sandwich" means that and not the spicy one.
        let flagship = food.brand != nil && food.name.count < (Self.text(row, 2)?.count ?? 0)
        out.append((food, sqlite3_column_double(row, 16) + (flagship ? 0.1 : 0)))
      }
    } catch {
      Self.logger.error("Catalog search query failed: \(error)")
    }
    return out
  }

  /// Prefers names that are mostly the query, start with it, and are common foods.
  static func score(_ food: Food, rank: Double, words: [String], inChain: Bool = false) -> Double {
    let brandWords = Set(food.brand.map { SearchText.words($0) } ?? [])
    let full = SearchText.words(food.name)
    // "Chick Fil a Chicken Sandwich" competes as "Chicken Sandwich": the chain's name adds nothing.
    let own = full.filter { !brandWords.contains($0) }
    let name = own.isEmpty ? full : own
    let wanted = words.map { SearchText.synonyms[$0].map { SearchText.words($0) } ?? [] }
    func covers(_ word: String, _ alternates: [String], _ n: String) -> Double {
      if n == word || n == word + "s" || n + "s" == word || alternates.contains(n) { return 1 }
      return n.hasPrefix(word) ? 0.5 : 0
    }
    var hit = 0.0
    for (word, alternates) in zip(words, wanted) { hit += name.map { covers(word, alternates, $0) }.max() ?? 0 }
    let coverage = hit / Double(words.count)
    let focus = hit / Double(max(name.count, 1))
    let starts = name.first.map { covers(words[0], wanted[0], $0) } ?? 0
    var score = coverage * 2 + min(focus, 1) + starts * 0.6 + rank * 1.6
    if food.brand != nil {
      if !inChain { score -= 0.8 }
      if name.contains("medium") || name.contains("regular") { score += 0.2 }
      if name.contains("deluxe") && !words.contains("deluxe") { score -= 0.1 }
      if name.contains("kids") && !words.contains("kids") { score -= 0.5 }
    }
    return score
  }

  // MARK: SQLite

  private static func query(_ db: OpaquePointer, _ sql: String, _ values: [String], row: (OpaquePointer) -> Void) throws {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw Failure.cannotOpen(String(cString: sqlite3_errmsg(db)))
    }
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (i, value) in values.enumerated() { sqlite3_bind_text(statement, Int32(i + 1), value, -1, transient) }
    while true {
      let step = sqlite3_step(statement)
      if step == SQLITE_ROW {
        row(statement)
      } else if step == SQLITE_DONE {
        break
      } else {
        throw Failure.cannotOpen(String(cString: sqlite3_errmsg(db)))
      }
    }
  }
  private static func text(_ row: OpaquePointer, _ i: Int32) -> String? {
    sqlite3_column_text(row, i).map { String(cString: $0) }
  }
  private static func number(_ row: OpaquePointer, _ i: Int32) -> Double? {
    sqlite3_column_type(row, i) == SQLITE_NULL ? nil : sqlite3_column_double(row, i)
  }
  /// USDA writes "NFS" for "not further specified", which means nothing to a person logging lunch.
  private static func plain(_ text: String) -> String {
    let cleaned = text.contains("NFS") ? text.replacing(/,? ?\(?\bNFS\b\)?/, with: "") : text
    return cleaned.trimmingCharacters(in: .whitespaces)
  }
  /// "Chick Fil a Chicken Sandwich" from Chick-fil-A reads as "Chicken Sandwich".
  private static func title(_ name: String, brandPrefix prefix: [String]?) -> String {
    guard let prefix else { return name }
    // Skip normalization for obvious mismatches. Accents and punctuation need the full comparison.
    if let first = name.first, first.isASCII, first.isLetter, let word = prefix.first,
      !word.hasPrefix(first.lowercased())
    { return name }
    let words = name.split(separator: " ")
    guard words.count > prefix.count, SearchText.words(words.prefix(prefix.count).joined(separator: " ")) == prefix else { return name }
    return words.dropFirst(prefix.count).joined(separator: " ")
  }
  private static func food(_ row: OpaquePointer, brandPrefix: [String]? = nil) -> Food? {
    guard let key = text(row, 0), let source = text(row, 1).flatMap(FoodSource.init), let name = text(row, 2) else {
      return nil
    }
    let brand = text(row, 3)
    let prefix = brandPrefix ?? brand.map(SearchText.words)
    var servings = text(row, 15).flatMap { try? JSONDecoder().decode([Serving].self, from: Data($0.utf8)) } ?? []
    for i in servings.indices { servings[i].label = plain(servings[i].label) }
    return Food(
      id: key, source: source, name: title(plain(name), brandPrefix: prefix), brand: brand, category: text(row, 4),
      base: Nutrients(
        calories: number(row, 5) ?? 0, protein: number(row, 6) ?? 0, carbs: number(row, 7) ?? 0,
        fat: number(row, 8) ?? 0, fiber: number(row, 9), sugar: number(row, 10), saturatedFat: number(row, 11),
        sodium: number(row, 12), cholesterol: number(row, 13), potassium: number(row, 14)),
      servings: servings, restaurantGuideYear: number(row, 17).map(Int.init))
  }
}

extension Catalog {
  public struct Suggestion: Sendable, Identifiable, Hashable {
    public let index: Int
    public let part: PhrasePart
    public let line: FoodLine
    public var id: String { line.food.id }
  }

  public struct MealReview: Sendable {
    public fileprivate(set) var single: PhrasePart?
    public fileprivate(set) var suggestions: [Suggestion] = []
    public struct Issue: Identifiable, Hashable, Sendable {
      public let id: Int
      public let part: PhrasePart
      public let message: String
      public let food: Food?

      public func draft(for food: Food) -> FoodLine {
        FoodLine(food: food, portion: food.portion(for: part))
      }
    }

    public fileprivate(set) var issues: [Issue] = []
    public fileprivate(set) var notice: String?

    /// Only change the selected slot. Logging stays with the review's add buttons.
    public mutating func resolve(_ issue: Issue, with line: FoodLine) {
      guard issues.contains(issue), !suggestions.contains(where: { $0.id == line.food.id }),
        line.portion.quantity.isFinite, line.portion.quantity > 0
      else { return }
      suggestions.append(Suggestion(index: issue.id, part: issue.part, line: line))
      suggestions.sort { $0.index < $1.index }
      skip(issue)
    }

    public mutating func skip(_ issue: Issue) {
      issues.removeAll { $0 == issue }
    }

    public init() {}
  }

  public func breakdown(_ text: String) -> [Suggestion] {
    review(text).suggestions
  }

  /// A single food stays searchable. For a meal, keep every unresolved item visible.
  public func review(_ text: String) -> MealReview {
    var review = MealReview()
    let parts = Phrase.parts(text).flatMap { p -> [PhrasePart] in
      let soft = Phrase.softParts(p.query)
      guard soft.count > 1,
        soft.dropFirst().contains(where: { $0.quantity != nil }) || !matchesWhole(p.query)
      else { return [p] }
      var first = soft[0]
      first.quantity = first.quantity ?? p.quantity
      first.unit = first.unit ?? p.unit
      return [first] + soft.dropFirst()
    }
    guard parts.count > 1 else {
      review.single = parts.first ?? PhrasePart(query: text)
      return review
    }
    guard parts.count <= 12 else {
      review.notice = "Split this meal into groups of 12 foods or fewer."
      return review
    }
    var chain: Restaurant?
    var seen = Set<String>()
    for (index, part) in parts.enumerated() {
      var query = part.query
      if let (restaurant, rest) = splitRestaurant(query) {
        chain = restaurant
        if rest.isEmpty { continue }
        query = rest
      }
      // Loose OR matches are useful for browsing, but can drop a key word in a meal.
      let own = chain.map { match(query, brand: $0.name, limit: 1, loose: false) }
      guard let best = own?.first ?? match(query, brand: nil, limit: 1, loose: false).first else {
        review.issues.append(.init(id: index, part: part, message: "No match for “\(part.query)”.", food: nil))
        continue
      }
      let portion = best.portion(for: part)
      if let unit = part.unit, portion == nil {
        review.issues.append(.init(id: index, part: part, message: "“\(part.query)” has no \(unit) measure.", food: best))
        continue
      }
      guard seen.insert(best.id).inserted else {
        review.issues.append(.init(id: index, part: part, message: "“\(best.name)” appears twice.", food: nil))
        continue
      }
      review.suggestions.append(Suggestion(index: index, part: part, line: FoodLine(food: best, portion: portion)))
    }
    if review.suggestions.isEmpty && review.issues.isEmpty {
      review.notice = "Include the foods you ordered at each restaurant."
    }
    return review
  }

  private func matchesWhole(_ query: String) -> Bool {
    let split = splitRestaurant(query)
    let words = SearchText.contentWords(split?.rest ?? query)
    return !words.isEmpty && !run(words, joined: " AND ", brand: split?.restaurant.name).isEmpty
  }
}
