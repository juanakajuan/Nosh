import Foundation
import Observation
import os
import SwiftData

@Model final class EntryRecord {
  #Index<EntryRecord>([\.dayKey], [\.id])

  var id: UUID = UUID()
  // Trigger lightweight migration so existing stores also get the indexes.
  @Attribute(hashModifier: "entryLookupIndexes") var dayKey: Int = 0
  var meal: String = ""
  var loggedAt: Date = Date()
  var payload: Data = Data()
  init(_ entry: Entry) {
    id = entry.id
    apply(entry)
  }
  func apply(_ entry: Entry) {
    dayKey = entry.day.key
    meal = entry.meal.key
    loggedAt = entry.loggedAt
    payload = encode(entry.line)
  }
  var value: Entry? {
    guard let line = try? JSONDecoder().decode(FoodLine.self, from: payload) else { return nil }
    return Entry(
      id: id, day: Day(key: dayKey), meal: Meal(key: meal, at: loggedAt) ?? Meal(1), loggedAt: loggedAt, line: line)
  }
}

/// Everything known about a food the person has touched: their own foods, favorites, and how they last logged it.
@Model final class FoodRecord {
  var foodID: String = ""
  var barcode: String?
  var payload: Data = Data()
  var isCustom: Bool = false
  var isFavorite: Bool = false
  var useCount: Int = 0
  var lastUsed: Date = Date.distantPast
  var lastPortion: Data?
  var mealCounts: [String: Int] = [:]
  init(_ food: Food) {
    foodID = food.id
    barcode = food.barcode
    payload = encode(food)
  }
}

@Model final class DishRecord {
  var id: UUID = UUID()
  var updatedAt: Date = Date()
  var payload: Data = Data()
  init(_ dish: Dish) {
    id = dish.id
    payload = encode(dish)
  }
}

private let storeLogger = Logger(subsystem: "app.nosh.ios", category: "Store")

private func encode(_ value: some Encodable) -> Data {
  do {
    return try JSONEncoder().encode(value)
  } catch {
    storeLogger.error("Encode failed: \(error)")
    assertionFailure("Encode failed: \(error)")
    return Data()
  }
}

/// What the app remembers about a food, as a value.
public struct KnownFood: Sendable, Identifiable {
  public let food: Food
  public let portion: Portion
  public let isCustom: Bool
  public let isFavorite: Bool
  public let useCount: Int
  public let lastUsed: Date
  let mealCounts: [String: Int]
  public var id: String { food.id }
  public var line: FoodLine { FoodLine(food: food, portion: portion) }
}

/// The only reader and writer of saved data. Views get value types and call methods here to change anything.
@MainActor @Observable public final class Store {
  @ObservationIgnored private let context: ModelContext
  @ObservationIgnored private var dayCache: [Int: DayLog] = [:]
  private var foods: [String: KnownFood] = [:]
  @ObservationIgnored private var searchOrder: [String]?
  @ObservationIgnored private var searchWords: [String: [String]] = [:]
  public private(set) var dishes: [Dish] = []
  /// Goes up on every diary change. Reading a day also reads this, which keeps views current.
  public private(set) var revision = 0
  @ObservationIgnored public var onChange: (() -> Void)?

  public init(inMemory: Bool = false, url: URL? = nil) throws {
    let schema = Schema([EntryRecord.self, FoodRecord.self, DishRecord.self])
    let config = url.map { ModelConfiguration("Nosh", schema: schema, url: $0, cloudKitDatabase: .none) }
      ?? ModelConfiguration("Nosh", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
    context = ModelContext(try ModelContainer(for: schema, configurations: config))
    context.autosaveEnabled = false
    try loadFoodsAndNumberOldMeals()
    try loadDishes()
  }

  /// Migrate named meals while populating the cache so each food is fetched only once.
  private func loadFoodsAndNumberOldMeals() throws {
    let named = ["breakfast", "lunch", "dinner", "snacks"]
    for record in try context.fetch(FetchDescriptor<EntryRecord>(predicate: #Predicate { named.contains($0.meal) })) {
      record.meal = (Meal(key: record.meal, at: record.loggedAt) ?? Meal(1)).key
    }
    let records = try context.fetch(FetchDescriptor<FoodRecord>())
    foods.reserveCapacity(records.count)
    for record in records {
      let counts = record.mealCounts
      if counts.keys.contains(where: named.contains) {
        var numbered: [String: Int] = [:]
        for (key, count) in counts {
          numbered[(Meal(key: key, at: record.lastUsed) ?? Meal(1)).key, default: 0] += count
        }
        record.mealCounts = numbered
        cache(record, mealCounts: numbered)
      } else {
        cache(record, mealCounts: counts)
      }
    }
    if context.hasChanges { try context.save() }
  }

  // MARK: Diary

  public func log(_ day: Day) -> DayLog {
    _ = revision
    if let hit = dayCache[day.key] { return hit }
    let key = day.key
    do {
      let records = try context.fetch(
        FetchDescriptor<EntryRecord>(predicate: #Predicate { $0.dayKey == key }, sortBy: [SortDescriptor(\.loggedAt)]))
      let result = DayLog(day: day, entries: records.compactMap(\.value))
      dayCache[key] = result
      return result
    } catch {
      storeLogger.error("Failed to fetch day \(key): \(error)")
      return DayLog(day: day, entries: [])
    }
  }

  public func logs(_ days: [Day]) -> [DayLog] {
    _ = revision
    let missing = days.filter { dayCache[$0.key] == nil }
    // A single miss uses log's equality fetch below. Batch only the other missing keys.
    if missing.count > 1 {
      let keys = missing.map(\.key)
      do {
        let records = try context.fetch(
          FetchDescriptor<EntryRecord>(
            predicate: #Predicate { keys.contains($0.dayKey) }, sortBy: [SortDescriptor(\.loggedAt)]))
        let grouped = Dictionary(grouping: records.compactMap(\.value), by: \.day.key)
        for day in missing { dayCache[day.key] = DayLog(day: day, entries: grouped[day.key] ?? []) }
      } catch {
        storeLogger.error("Failed to fetch days: \(error)")
      }
    }
    return days.map { dayCache[$0.key] ?? log($0) }
  }

  private nonisolated static var diaryFetch: FetchDescriptor<EntryRecord> {
    FetchDescriptor(sortBy: [SortDescriptor(\.dayKey), SortDescriptor(\.loggedAt)])
  }

  public var allEntries: [Entry] {
    ((try? context.fetch(Self.diaryFetch)) ?? []).compactMap(\.value)
  }

  public func diaryBackup() async throws -> Data {
    let startingRevision = revision
    let data = try await Self.snapshot(from: context.container)
    try Task.checkCancellation()
    guard startingRevision == revision else { throw CancellationError() }
    return data
  }

  @concurrent private static func snapshot(from container: ModelContainer) async throws -> Data {
    let context = ModelContext(container)
    var fetch = diaryFetch
    fetch.includePendingChanges = false
    let entries = try context.fetch(fetch, batchSize: 512).map { record in
      guard let entry = record.value, entry.meal.key == record.meal else { throw DiaryBackup.Failure.invalid }
      return entry
    }
    return try DiaryBackup(entries: entries).encoded()
  }

  /// Recheck IDs at confirmation time. A separate context keeps a failed save isolated.
  public func importDiary(_ backup: DiaryBackup) throws -> Int {
    let writer = ModelContext(context.container)
    writer.autosaveEnabled = false
    var fetch = FetchDescriptor<EntryRecord>()
    fetch.propertiesToFetch = [\.id]
    let existing = Set(try context.fetch(fetch).map(\.id))
    let additions = backup.entries.filter { !existing.contains($0.id) }
    guard !additions.isEmpty else { return 0 }
    for entry in additions { writer.insert(EntryRecord(entry)) }
    try writer.save()
    dayCache.removeAll()
    revision += 1
    onChange?()
    return additions.count
  }

  public func exportCSV(to url: URL) async throws {
    let startingRevision = revision
    let temporary = url.deletingLastPathComponent().appending(path: UUID().uuidString)
    try Data().write(to: temporary, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: temporary) }

    try await Self.writeDiary(from: context.container, to: temporary)
    try Task.checkCancellation()
    // Serialize publication with edits so an erase cannot leave a stale export.
    guard revision == startingRevision else { throw CancellationError() }
    guard rename(temporary.path, url.path) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }

  @concurrent private static func writeDiary(from container: ModelContainer, to url: URL) async throws {
    try Task.checkCancellation()
    let context = ModelContext(container)
    // Keep a single ordered fetch so equal timestamps can span batches.
    var fetch = diaryFetch
    fetch.includePendingChanges = false
    let records = try context.fetch(fetch, batchSize: 512)
    try CSVExport.write(records.lazy.compactMap(\.value), to: url)
  }

  @discardableResult
  public func add(_ lines: [FoodLine], to meal: Meal, on day: Day, at date: Date = Date()) -> [Entry] {
    let entries = lines.enumerated().map { index, line in
      Entry(day: day, meal: meal, loggedAt: date.addingTimeInterval(Double(index) / 1000), line: line)
    }
    for entry in entries {
      context.insert(EntryRecord(entry))
      remember(entry)
    }
    commit(entries.map(\.day))
    return entries
  }

  public func update(_ entry: Entry) {
    guard let record = record(entry.id) else { return }
    let oldDay = Day(key: record.dayKey)
    // Only a change made here counts, so saving an older entry cannot bring back an old name.
    let renamed = entry.line.food.source == .photo && record.value?.line.food != entry.line.food
    record.apply(entry)
    if let food = foodRecord(entry.line.food.id) {
      if renamed { food.payload = encode(entry.line.food) }
      food.lastPortion = encode(entry.line.portion)
      cache(food)
    }
    commit([oldDay, entry.day])
  }

  public func delete(_ entries: [Entry]) {
    for entry in entries { record(entry.id).map(context.delete) }
    commit(entries.map(\.day))
  }

  /// Puts deleted entries back exactly as they were.
  public func restore(_ entries: [Entry]) {
    for entry in entries where record(entry.id) == nil { context.insert(EntryRecord(entry)) }
    commit(entries.map(\.day))
  }

  // MARK: Foods

  public func known(_ id: String) -> KnownFood? { foods[id] }

  /// The food in the amount the person used last time, or its default amount.
  public func line(for food: Food) -> FoodLine { FoodLine(food: food, portion: foods[food.id]?.portion) }

  public func food(barcode: String) -> Food? {
    guard !barcode.filter(\.isNumber).isEmpty else { return nil }
    let variants = Barcode.variants(barcode)
    return foods.values.filter {
      guard let stored = $0.food.barcode, !stored.filter(\.isNumber).isEmpty else { return false }
      return !Barcode.variants(stored).isDisjoint(with: variants)
    }
    .max { ($0.isCustom ? 1 : 0, $0.lastUsed) < ($1.isCustom ? 1 : 0, $1.lastUsed) }?.food
  }

  public var customFoods: [Food] {
    foods.values.filter(\.isCustom).map(\.food).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  public var favorites: [KnownFood] {
    foods.values.filter(\.isFavorite).sorted { $0.lastUsed > $1.lastUsed }
  }

  /// Foods most likely wanted for this meal: what is eaten at it often, weighted toward the last few weeks.
  public func suggestions(for meal: Meal, now: Date = Date(), limit: Int = 12) -> [KnownFood] {
    guard limit > 0 else { return [] }
    let mealKey = meal.key
    func score(_ k: KnownFood) -> Double {
      let days = max(0, now.timeIntervalSince(k.lastUsed) / 86_400)
      let habit = Double(k.mealCounts[mealKey] ?? 0) * 3 + Double(k.useCount)
      return log2(1 + habit) * exp(-days / 21) + (k.isFavorite ? 0.5 : 0)
    }
    let foods = self.foods
    let batchSize = 2 * min(limit, foods.count)
    var best: [(Double, String)] = []
    var cutoff: (Double, String)?
    for food in foods.values where food.useCount > 0 {
      let rank = (score(food), food.id)
      if let cutoff, rank <= cutoff { continue }
      best.append(rank)
      // Keep the best half. Later candidates must beat at least its last entry.
      if best.count == batchSize {
        best.sort(by: >)
        best.removeLast(limit)
        cutoff = best.last
      }
    }
    best.sort(by: >)
    return best.prefix(limit).compactMap { foods[$0.1] }
  }

  /// Foods the person has saved or logged whose name or brand holds every word.
  public func searchKnown(_ query: String, limit: Int = 8) -> [KnownFood] {
    let words = SearchText.words(query)
    guard !words.isEmpty, limit > 0 else { return [] }
    // Read the observable dictionary even on a cached miss.
    let known = foods
    var matches: [KnownFood] = []
    for id in rankedFoodIDs() {
      let have: [String]
      if let cached = searchWords[id] {
        have = cached
      } else {
        guard let food = known[id]?.food else { continue }
        have = SearchText.words(food.name + " " + (food.brand ?? ""))
        searchWords[id] = have
      }
      guard words.allSatisfy({ w in have.contains { $0.hasPrefix(w) } }), let item = known[id] else { continue }
      matches.append(item)
      if matches.count == limit { break }
    }
    return matches
  }

  public func saveCustom(_ food: Food) {
    let record = upsert(food)
    record.isCustom = true
    cache(record)
    save()
  }

  public func deleteCustom(_ id: String) {
    guard let record = foodRecord(id) else { return }
    context.delete(record)
    foods[id] = nil
    searchOrder = nil
    searchWords[id] = nil
    save()
  }

  public func toggleFavorite(_ food: Food) {
    let record = foodRecord(food.id) ?? upsert(food)
    record.isFavorite.toggle()
    cache(record)
    save()
  }

  /// Keeps a scanned product so the next scan works offline.
  public func cacheScan(_ food: Food) {
    guard foods[food.id] == nil else { return }
    cache(upsert(food))
    save()
  }

  // MARK: Dishes

  public func save(_ dish: Dish) {
    let id = dish.id
    do {
      if let record = try context.fetch(FetchDescriptor<DishRecord>(predicate: #Predicate { $0.id == id })).first {
        record.payload = encode(dish)
        record.updatedAt = Date()
      } else {
        context.insert(DishRecord(dish))
      }
      save()
      try loadDishes()
    } catch {
      storeLogger.error("Failed to save dish \(id): \(error)")
    }
  }

  public func delete(_ dish: Dish) {
    let id = dish.id
    do {
      try context.fetch(FetchDescriptor<DishRecord>(predicate: #Predicate { $0.id == id })).forEach(context.delete)
      save()
      try loadDishes()
    } catch {
      storeLogger.error("Failed to delete dish \(id): \(error)")
    }
  }

  public func eraseEverything() {
    do {
      try context.fetch(FetchDescriptor<EntryRecord>()).forEach(context.delete)
      try context.fetch(FetchDescriptor<FoodRecord>()).forEach(context.delete)
      try context.fetch(FetchDescriptor<DishRecord>()).forEach(context.delete)
      foods = [:]
      searchOrder = nil
      searchWords = [:]
      dishes = []
      dayCache = [:]
      commit([])
    } catch {
      storeLogger.error("Failed to erase store: \(error)")
    }
  }

  // MARK: Private

  private func rankedFoodIDs() -> [String] {
    if let searchOrder { return searchOrder }
    // Sort lightweight keys once. Stable sorting preserves dictionary order for ties.
    let ids = foods.values.compactMap { item -> (id: String, count: Int, date: Date)? in
      guard item.isCustom || item.isFavorite || item.useCount > 0 else { return nil }
      return (item.id, item.useCount, item.lastUsed)
    }.sorted { ($0.count, $0.date) > ($1.count, $1.date) }.map(\.id)
    searchOrder = ids
    return ids
  }

  private func record(_ id: UUID) -> EntryRecord? {
    do {
      return try context.fetch(FetchDescriptor<EntryRecord>(predicate: #Predicate { $0.id == id })).first
    } catch {
      storeLogger.error("Failed to fetch entry \(id): \(error)")
      return nil
    }
  }
  private func foodRecord(_ id: String) -> FoodRecord? {
    do {
      return try context.fetch(FetchDescriptor<FoodRecord>(predicate: #Predicate { $0.foodID == id })).first
    } catch {
      storeLogger.error("Failed to fetch food \(id): \(error)")
      return nil
    }
  }
  private func upsert(_ food: Food) -> FoodRecord {
    if let record = foodRecord(food.id) {
      record.payload = encode(food)
      record.barcode = food.barcode
      return record
    }
    let record = FoodRecord(food)
    context.insert(record)
    return record
  }
  private func remember(_ entry: Entry) {
    guard entry.line.food.source != .quick else { return }
    let record = foodRecord(entry.line.food.id) ?? upsert(entry.line.food)
    record.useCount += 1
    record.lastUsed = max(record.lastUsed, entry.loggedAt)
    record.lastPortion = encode(entry.line.portion)
    record.mealCounts[entry.meal.key, default: 0] += 1
    cache(record)
  }
  private func cache(_ record: FoodRecord, mealCounts: [String: Int]? = nil) {
    guard let food = try? JSONDecoder().decode(Food.self, from: record.payload) else { return }
    let last = record.lastPortion.flatMap { try? JSONDecoder().decode(Portion.self, from: $0) }
    // An edited food can lose the serving that was used last. Fall back instead of logging a stale scale.
    let portion = last.flatMap { food.servings.contains($0.serving) ? $0 : nil } ?? food.defaultPortion
    searchOrder = nil
    if !searchWords.isEmpty { searchWords[food.id] = nil }
    foods[food.id] = KnownFood(
      food: food, portion: portion, isCustom: record.isCustom, isFavorite: record.isFavorite,
      useCount: record.useCount, lastUsed: record.lastUsed, mealCounts: mealCounts ?? record.mealCounts)
  }
  private func loadDishes() throws {
    dishes = try context.fetch(FetchDescriptor<DishRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
      .compactMap { try? JSONDecoder().decode(Dish.self, from: $0.payload) }
  }
  private func commit(_ days: [Day]) {
    for day in days { dayCache[day.key] = nil }
    save()
    revision += 1
    onChange?()
  }
  private func save() {
    do {
      try context.save()
    } catch {
      storeLogger.error("Save failed: \(error)")
      assertionFailure("Save failed: \(error)")
    }
  }
}
