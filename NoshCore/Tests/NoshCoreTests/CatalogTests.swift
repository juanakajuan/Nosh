import Foundation
import Testing

@testable import NoshCore

let catalog = try! Catalog(
  url: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Nosh/Resources/catalog.sqlite").standardized)

@Suite struct CatalogTests {
  @Test(arguments: [
    ("banana", "Banana, raw"), ("mcdonalds big mac", "Big Mac"), ("medium fries chick-fil-a", "Waffle Potato Fries, Medium"),
    ("coke chick fil a", "Coca Cola"), ("eggs", "Egg"), ("peanut butter", "Peanut butter"), ("wendys chili", "Chili"),
  ])
  func obviousFoodIsNearTheTop(query: String, expected: String) async {
    let top = await catalog.search(query).foods.prefix(3).map(\.name)
    #expect(top.contains { $0.hasPrefix(expected) }, "\(query): \(top)")
  }

  @Test func guideFactsSurviveSearchAndDiaryEncoding() async throws {
    let fries = try #require(await catalog.search("medium fries chick-fil-a").foods.first)
    #expect(fries.id == "menu:12690")
    #expect(fries.restaurantGuideYear == 2026)
    #expect(fries.base.calories == 420)
    #expect(fries.defaultPortion.grams == 125)
    #expect(fries.base.potassium == nil)
    let saved = try JSONEncoder().encode(fries)
    #expect(try JSONDecoder().decode(Food.self, from: saved) == fries)

    let menu = await catalog.menu("Chipotle")
    let queso = try #require(menu.first { $0.id == "menu:171432" })
    #expect(queso.restaurantGuideYear == 2025)
    #expect(queso.base.fiber == nil)
    #expect(queso.defaultPortion.grams == 226.8)
    let salsa = try #require(menu.first { $0.id == "menu:13050" })
    #expect(salsa.defaultPortion.grams == nil)
    #expect(salsa.base.fiber == 0)
    let legacy = try #require(menu.first { $0.id == "menu:13032" })
    #expect(legacy.restaurantGuideYear == nil)
  }

  @Test func restaurantFilterPreservesMatchesAndOrder() {
    for query in ["", " ", "---", "chi", "CHÍCK fil", "McDonald’s", "co be", "sbux", "no such chain"] {
      let expected = catalog.restaurants.filter {
        query.isEmpty || SearchText.words($0.name).joined().contains(SearchText.words(query).joined())
      }
      #expect(catalog.restaurants(matching: query) == expected, "Query: \(query)")
    }
  }

  @Test func namingAChainOffersItsMenu() async {
    let results = await catalog.search("chickfila")
    #expect(results.restaurant?.name == "Chick-fil-A")
    #expect(results.foods.count > 20)
  }

  @Test func oneChainCoversTheWholeOrder() async throws {
    let order = await catalog.breakdown("chick-fil-a chicken sandwich, medium waffle fries and a medium coke")
    try #require(order.count == 3)
    #expect(order.map(\.line.food.brand) == ["Chick-fil-A", "Chick-fil-A", "Chick-fil-A"], "\(order.map(\.line.food.name))")
    #expect(order[1].line.food.name == "Waffle Potato Fries, Medium")
    #expect(order[2].line.nutrients.calories == 190)
  }

  @Test func aFoodWithAndInItsNameStaysWhole() async {
    #expect(await catalog.breakdown("mac and cheese").isEmpty)
    #expect(await catalog.breakdown("banana").isEmpty)
  }

  @Test func amountsCarryIntoTheLog() async throws {
    let lines = await catalog.breakdown("2 eggs, 150g white rice")
    try #require(lines.count == 2)
    let eggsToast = await catalog.breakdown("eggs, toast")
    try #require(eggsToast.count == 2)
    #expect(eggsToast[1].line.food.name.hasPrefix("Bread, white"))
    #expect(lines[0].line.portion.quantity == 2)
    #expect(lines[1].line.portion.grams == 150)
  }

  @Test func dictatedOrderPicksOrdinaryItems() async {
    let order = await catalog.breakdown("a chick-fil-a sandwich with fries and a drink")
    #expect(order.map(\.line.food.name) == ["Chicken Sandwich", "Waffle Potato Fries, Medium", "Coca Cola, Medium"])
  }

  @Test func genericWordsPreferGenericFoods() async throws {
    for query in ["fries", "milk", "rice", "chicken breast", "coffee"] {
      let first = try #require(await catalog.search(query).foods.first, "\(query)")
      #expect(first.brand == nil, "\(query)")
    }
  }

  @Test func spokenMealKeepsBothAmounts() async throws {
    let meal = await catalog.review("I just ate two eggs and a cup of blueberries")
    #expect(meal.single == nil)
    #expect(meal.issues.isEmpty)
    let lines = meal.suggestions.map(\.line)
    try #require(lines.count == 2)
    #expect(lines[0].food.name.hasPrefix("Egg"))
    #expect(lines[0].portion.quantity == 2)
    #expect(lines[1].food.name.hasPrefix("Blueberries"))
    #expect(lines[1].portion.text == "1 cup")
  }

  @Test func singleSearchPreservesAmountsAndFoodNames() async throws {
    let rice = try #require(await catalog.review("150g white rice").single)
    #expect(rice == PhrasePart(quantity: 150, unit: "g", query: "white rice"))
    #expect(await catalog.review("mac and cheese").single?.query == "mac and cheese")
    for name in ["half and half", "Quarter Pounder", "Just Egg"] {
      #expect(await catalog.review(name).single == PhrasePart(query: name))
    }
    #expect(await catalog.review("2% milk").single == PhrasePart(query: "2% milk"))
    #expect(await catalog.review("one and a half cups of blueberries").single?.quantity == 1.5)
    #expect(await catalog.review("eggs and half a cup of blueberries").suggestions.last?.line.portion.quantity == 0.5)
  }

  @Test(arguments: ["eggs, mysteryxyz rice", "eggs and two scoops of blueberries", "eggs, eggs"])
  func incompleteMealsNeedReview(_ text: String) async {
    let meal = await catalog.review(text)
    #expect(meal.single == nil)
    #expect(meal.suggestions.count == 1)
    #expect(meal.issues.count == 1)
  }

  @Test func unsupportedMeasuresNeverUseTheDefault() {
    let food = Food(id: "test", source: .custom, name: "Test", base: Nutrients(calories: 100),
      servings: [Serving(label: "1 slice (1 cup)", scale: 1), Serving(label: "½ cup", scale: 1)])
    #expect(food.portion(for: Phrase.part("2 cups test")) == nil)
    #expect(food.portion(for: Phrase.part("150g test")) == nil)
    #expect(food.portion(for: Phrase.part("2 slices test"))?.quantity == 2)
  }
}

extension CatalogTests {
  @Test func correctionsPreserveOrderAndOtherMatches() async throws {
    var meal = await catalog.review("150g mysteryxyz, eggs, two scoops of blueberries")
    let eggs = try #require(meal.suggestions.first)
    let missing = try #require(meal.issues.first)
    let unsupported = try #require(meal.issues.last)
    let berries = try #require(unsupported.food)
    #expect(unsupported.part.unit == "scoop")
    var chosen = unsupported.draft(for: berries)
    chosen.portion.quantity = 0.5
    meal.resolve(unsupported, with: chosen)
    #expect(meal.issues == [missing])
    let rice = try #require(await catalog.search("white rice").foods.first)
    let replacement = missing.draft(for: rice)
    #expect(replacement.portion.quantity == 150)
    meal.resolve(missing, with: replacement)
    #expect(meal.suggestions.map(\.line) == [replacement, eggs.line, chosen])
    #expect(meal.issues.isEmpty)
  }

  @Test func repeatedIssuesAreIndependentAndCannotAddTwice() async throws {
    var meal = await catalog.review("eggs, mysteryxyz, mysteryxyz")
    let eggs = try #require(meal.suggestions.first)
    let first = try #require(meal.issues.first)
    let second = try #require(meal.issues.last)
    meal.resolve(first, with: eggs.line)
    #expect(meal.issues.count == 2)
    let banana = try #require(await catalog.search("banana").foods.first)
    meal.resolve(first, with: first.draft(for: banana))
    meal.resolve(second, with: second.draft(for: banana))
    #expect(meal.issues == [second])
    meal.skip(second)
    meal.resolve(second, with: FoodLine(food: try #require(await catalog.search("rice").foods.first)))
    #expect(meal.issues.isEmpty)
    #expect(meal.suggestions.map(\.id) == [eggs.id, banana.id])
  }
}
