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
}
