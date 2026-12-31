import Foundation
import Observation
import SwiftData
import Synchronization
import Testing

@testable import NoshCore

private let egg = Food(
  id: "usda:1", source: .usda, name: "Egg", base: Nutrients(calories: 143, protein: 12.6, carbs: 0.7, fat: 9.5),
  servings: [Serving(label: "1 large", scale: 0.5, grams: 50), Serving(label: "1 g", scale: 0.01, grams: 1)])

@MainActor @Suite struct StoreTests {
  let store = try! Store(inMemory: true)
  let day = Day(key: 2026_12_30)

  @Test func loggingAddsUpAndRemembersTheAmount() {
    store.add([FoodLine(food: egg, portion: Portion(serving: egg.servings[0], quantity: 3))], to: Meal(1), on: day)
    #expect(abs(store.log(day).total.calories - 214.5) < 0.001)
    #expect(store.line(for: egg).portion.quantity == 3)
    #expect(store.suggestions(for: Meal(1)).map(\.id) == ["usda:1"])
  }

  @Test func undoingACopyKeepsTheOriginalsAndEarlierCopies() {
    let line = FoodLine(food: egg)
    let yesterday = day.adding(-1)
    let originals = store.add([line, line], to: Meal(1), on: yesterday)
    let earlier = store.add([line], to: Meal(1), on: day)
    let copied = store.add(originals.map(\.line), to: Meal(1), on: day)
    #expect(store.log(day).entries.count == 3)

    store.delete(copied)

    #expect(store.log(day).entries.map(\.id) == earlier.map(\.id))
    #expect(Set(store.log(yesterday).entries.map(\.id)) == Set(originals.map(\.id)))
  }

  @Test func suggestionsBreakTiesAcrossBatchesAndDecayAtTheRequestedTime() {
    for i in 10...39 {
      var food = egg
      food.id = "food-\(i)"
      store.add([FoodLine(food: food)], to: Meal(1), on: day, at: day.date)
    }
    store.add([FoodLine(food: egg)], to: Meal(2), on: day, at: day.date)
    store.toggleFavorite(egg)

    let tied = (10...39).reversed().map { "food-\($0)" }
    for limit in [0, 1, 3, 12, 16, Int.max] {
      let result = store.suggestions(for: Meal(1), now: day.date, limit: limit)
      #expect(result.map(\.id) == Array((tied + [egg.id]).prefix(limit)))
    }
    #expect(store.suggestions(for: Meal(2), now: day.date, limit: 1).first?.id == egg.id)
    #expect(store.suggestions(for: Meal(1), now: day.adding(90).date, limit: 1).first?.id == egg.id)
  }

  @Test func renamingALoggedPhotoFoodFollowsIntoSearch() {
    let food = Food.photo(name: "Noodle bowl", nutrients: Nutrients(calories: 600, protein: 25, carbs: 70, fat: 22))
    let first = store.add([FoodLine(food: food)], to: Meal(1), on: day)[0]
    #expect(store.searchKnown("noodle").map(\.id) == [food.id])
    var renamed = store.add([FoodLine(food: food)], to: Meal(2), on: day)[0]
    renamed.line.food.name = "Beef pho"
    store.update(renamed)
    #expect(store.log(day).entries(in: Meal(2)).map(\.line.food.name) == ["Beef pho"])
    #expect(store.searchKnown("pho").map(\.food.name) == ["Beef pho"])
    #expect(store.searchKnown("noodle").isEmpty)

    var older = first
    older.meal = Meal(3)
    store.update(older)
    #expect(store.searchKnown("pho").map(\.id) == [food.id])
  }

  @Test func deleteAndRestoreRoundTrips() {
    let added = store.add([FoodLine(food: egg)], to: Meal(2), on: day)
    store.delete(added)
    #expect(store.log(day).entries.isEmpty)
    store.restore(added)
    store.restore(added)
    #expect(store.log(day).entries == added)
  }

  @Test func movingAnEntryUpdatesBothDays() {
    var entry = store.add([FoodLine(food: egg)], to: Meal(2), on: day)[0]
    entry.day = day.adding(-1)
    entry.meal = Meal(3)
    store.update(entry)
    #expect(store.log(day).entries.isEmpty)
    #expect(store.log(day.adding(-1)).entries(in: Meal(3)).count == 1)
  }

  @Test func sparseLogsPreserveOrderAndRefreshBothDaysAfterMove() {
    let earlier = day.adding(-40)
    let empty = day.adding(-2)
    let line = FoodLine(food: egg)
    let late = store.add([line], to: Meal(2), on: day, at: day.date)
    var moved = store.add([line], to: Meal(1), on: earlier, at: earlier.date)[0]
    let days = [day, empty, earlier, day]
    #expect(store.logs([]).isEmpty)
    let logs = store.logs(days)
    #expect(logs.map(\.day) == days)
    #expect(logs.map(\.entries) == [late, [], [moved], late])

    moved.day = day
    store.update(moved)
    let sorted = [moved] + late
    #expect(store.logs(days).map(\.entries) == [sorted, [], [], sorted])
    store.delete(late)
    #expect(store.logs([earlier, day]).map(\.entries) == [[], [moved]])
  }

  @Test func warmLogsObserveEditsEvenWhenWidgetReloadsToday() async {
    let days = Day.today.trailing(7)
    _ = store.logs(days)
    await confirmation("warm logs invalidated") { changed in
      withObservationTracking {
        _ = store.logs(days)
      } onChange: {
        changed()
      }
      let entries = store.add([FoodLine(food: egg)], to: Meal(1), on: .today)
      _ = store.log(.today)
      #expect(store.logs(days).last?.entries == entries)
    }
  }

  @Test func recipeDividesIntoServings() {
    let dish = Dish(kind: .recipe, name: "Eggs", lines: [FoodLine(food: egg, portion: Portion(serving: egg.servings[0], quantity: 4))], servings: 2)
    store.save(dish)
    #expect(store.dishes == [dish])
    #expect(dish.logLines.count == 1)
    #expect(abs(dish.logLines[0].nutrients.calories - 143) < 0.001)
    #expect(dish.asFood.servings.last?.scale == 0.01)
  }

  @Test func scannedProductIsFoundInAnyBarcodeForm() {
    var product = egg
    product.id = "off:1"
    product.barcode = "0016000275287"
    store.cacheScan(product)
    #expect(store.food(barcode: "016000275287")?.id == "off:1")
    #expect(store.food(barcode: "16000275280") == nil)

    var usda = egg
    usda.id = "fdc:1"
    usda.barcode = "12345678905"
    store.cacheScan(usda)
    #expect(store.food(barcode: "012345678905")?.id == "fdc:1")
    #expect(store.food(barcode: "0012345678905")?.id == "fdc:1")
  }

  @Test func knownSearchFindsPreviouslyLoggedFoodAfterReopening() throws {
    let url = URL.temporaryDirectory.appending(path: "nosh-\(UUID().uuidString).store")
    defer { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + end) } }
    do {
      let original = try Store(url: url)
      original.add([FoodLine(food: egg)], to: Meal(1), on: day)
    }
    let reopened = try Store(url: url)
    #expect(reopened.searchKnown("eg").first?.id == egg.id)
  }

  @Test func knownSearchTracksMembershipAndEditsEvenAfterAMiss() {
    var food = egg
    food.name = "Café Eggs"
    food.brand = "Jo’s Kitchen"
    store.cacheScan(food)
    #expect(store.searchKnown("egg").isEmpty)
    let changed = Mutex(false)
    withObservationTracking {
      #expect(store.searchKnown("egg").isEmpty)
    } onChange: {
      changed.withLock { $0 = true }
    }
    store.toggleFavorite(food)
    #expect(changed.withLock { $0 })
    #expect(store.searchKnown("jos CAF egg").map(\.id) == [food.id])
    store.toggleFavorite(food)
    #expect(store.searchKnown("egg").isEmpty)
    food.name = "Toast"
    food.brand = "Bakery"
    store.saveCustom(food)
    #expect(store.searchKnown("toast").count == 1)
    food.name = "Bread"
    food.brand = "Mill"
    store.saveCustom(food)
    #expect(store.searchKnown("toast").isEmpty)
    #expect(store.searchKnown("bak").isEmpty)
    #expect(store.searchKnown("mil br").first?.food == food)
    store.deleteCustom(food.id)
    #expect(store.searchKnown("br").isEmpty)
    store.saveCustom(egg)
    #expect(store.searchKnown("egg").count == 1)
    store.eraseEverything()
    #expect(store.searchKnown("egg").isEmpty)
  }

  @Test func knownSearchRanksBeforeLimitingAndReturnsCurrentPortions() {
    var second = egg
    second.id = "second"
    let early = day.date
    let late = early.addingTimeInterval(60)
    store.add([FoodLine(food: egg)], to: Meal(1), on: day, at: early)
    store.add([FoodLine(food: second)], to: Meal(1), on: day, at: late)
    #expect(store.searchKnown("e", limit: 1).map(\.id) == [second.id])
    var entry = store.add([FoodLine(food: egg)], to: Meal(1), on: day, at: early)[0]
    #expect(store.searchKnown("e").map(\.id) == [egg.id, second.id])
    entry.line.portion.quantity = 3
    store.update(entry)
    #expect(store.searchKnown("egg").first?.portion.quantity == 3)
    #expect(store.searchKnown("e", limit: 0).isEmpty)
    #expect(store.searchKnown("...").isEmpty)
  }

  @Test func streakSurvivesAnUnfinishedToday() {
    let line = FoodLine(food: egg)
    for back in 1...3 { store.add([line], to: Meal(2), on: Day.today.adding(-back)) }
    #expect(Trend(days: store.logs(Day.today.trailing(7))).streak == 3)
  }

  @Test func phraseAmounts() {
    #expect(Phrase.part("1 1/2 cups of rice") == PhrasePart(quantity: 1.5, unit: "cup", query: "rice"))
    #expect(Phrase.part("150g chicken") == PhrasePart(quantity: 150, unit: "g", query: "chicken"))
    #expect(Phrase.part("two eggs") == PhrasePart(quantity: 2, unit: nil, query: "eggs"))
    #expect(Phrase.part("7up") == PhrasePart(query: "7up"))
  }

  @Test func oldMealNamesBecomeNumbersOnDiskWithoutLosingFood() throws {
    let url = URL.temporaryDirectory.appending(path: "nosh-\(UUID().uuidString).store")
    defer { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + end) } }
    let evening = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: day.date)!
    do {
      let schema = Schema([EntryRecord.self, FoodRecord.self, DishRecord.self])
      let context = ModelContext(try ModelContainer(for: schema, configurations: ModelConfiguration("Nosh", schema: schema, url: url, cloudKitDatabase: .none)))
      for name in ["breakfast", "lunch", "dinner", "snacks"] {
        let record = EntryRecord(Entry(day: day, meal: Meal(1), loggedAt: evening, line: FoodLine(food: egg)))
        record.meal = name
        context.insert(record)
      }
      let food = FoodRecord(egg)
      food.useCount = 6
      food.mealCounts = ["dinner": 3, "snacks": 1, "3": 2]
      food.lastUsed = evening
      context.insert(food)

      var other = egg
      other.id = "usda:2"
      let favorite = FoodRecord(other)
      favorite.isFavorite = true
      favorite.lastPortion = try JSONEncoder().encode(Portion(serving: egg.servings[0], quantity: 3))
      context.insert(favorite)
      try context.save()
    }
    for _ in 1...2 {
      let store = try Store(url: url)
      #expect(store.log(day).entries.map(\.meal.number).sorted() == [1, 2, 3, 3])
      #expect(store.suggestions(for: Meal(3)).first?.mealCounts == ["3": 6])
      #expect(store.favorites.map(\.id) == ["usda:2"])
      #expect(store.favorites.first?.portion.quantity == 3)
    }

    // Reading through Store would also normalize legacy values on the next open.
    let schema = Schema([EntryRecord.self, FoodRecord.self, DishRecord.self])
    let context = ModelContext(try ModelContainer(for: schema, configurations: ModelConfiguration("Nosh", schema: schema, url: url, cloudKitDatabase: .none)))
    let entries = try context.fetch(FetchDescriptor<EntryRecord>())
    #expect(entries.map(\.meal).sorted() == ["1", "2", "3", "3"])
    let foods = try context.fetch(FetchDescriptor<FoodRecord>())
    #expect(foods.first { $0.foodID == egg.id }?.mealCounts == ["3": 6])
  }

  @Test func nextMealFollowsTheDay() {
    let noon = Day.today.date
    #expect(store.log(.today).nextMeal(usual: 3, now: noon) == Meal(1))
    store.add([FoodLine(food: egg)], to: Meal(1), on: .today, at: noon)
    let log = store.log(.today)
    #expect(log.nextMeal(usual: 3, now: noon.addingTimeInterval(600)) == Meal(1))
    #expect(log.nextMeal(usual: 3, now: noon.addingTimeInterval(3 * 3600)) == Meal(2))
    store.add([FoodLine(food: egg)], to: Meal(4), on: .today, at: noon.addingTimeInterval(3600))
    #expect(store.log(.today).meals(usual: 3).count == 4)
    #expect(store.log(.today).nextMeal(usual: 3, now: noon.addingTimeInterval(5 * 3600)) == Meal(4))
  }
}
