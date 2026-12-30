import Foundation
import Testing

@testable import NoshCore

private let egg = Food(
  id: "usda:1", source: .usda, name: "Egg", base: Nutrients(calories: 143, protein: 12.6, carbs: 0.7, fat: 9.5),
  servings: [Serving(label: "1 large", scale: 0.5, grams: 50), Serving(label: "1 g", scale: 0.01, grams: 1)])

@MainActor @Suite struct StoreTests {
  let store = try! Store(inMemory: true)
  let day = Day(key: 2026_12_30)

  @Test func loggingAddsUpAndRemembersTheAmount() {
    store.add([FoodLine(food: egg, portion: Portion(serving: egg.servings[0], quantity: 3))], to: .breakfast, on: day)
    #expect(abs(store.log(day).total.calories - 214.5) < 0.001)
    #expect(store.line(for: egg).portion.quantity == 3)
    #expect(store.suggestions(for: .breakfast).map(\.id) == ["usda:1"])
  }

  @Test func deleteAndRestoreRoundTrips() {
    let added = store.add([FoodLine(food: egg)], to: .lunch, on: day)
    store.delete(added)
    #expect(store.log(day).entries.isEmpty)
    store.restore(added)
    store.restore(added)
    #expect(store.log(day).entries == added)
  }

  @Test func movingAnEntryUpdatesBothDays() {
    var entry = store.add([FoodLine(food: egg)], to: .lunch, on: day)[0]
    entry.day = day.adding(-1)
    entry.meal = .dinner
    store.update(entry)
    #expect(store.log(day).entries.isEmpty)
    #expect(store.log(day.adding(-1)).entries(in: .dinner).count == 1)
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
  }

  @Test func streakSurvivesAnUnfinishedToday() {
    let line = FoodLine(food: egg)
    for back in 1...3 { store.add([line], to: .lunch, on: Day.today.adding(-back)) }
    #expect(Trend(days: store.logs(Day.today.trailing(7))).streak == 3)
  }

  @Test func phraseAmounts() {
    #expect(Phrase.part("1 1/2 cups of rice") == PhrasePart(quantity: 1.5, unit: "cup", query: "rice"))
    #expect(Phrase.part("150g chicken") == PhrasePart(quantity: 150, unit: "g", query: "chicken"))
    #expect(Phrase.part("two eggs") == PhrasePart(quantity: 2, unit: nil, query: "eggs"))
    #expect(Phrase.part("7up") == PhrasePart(query: "7up"))
  }
}
