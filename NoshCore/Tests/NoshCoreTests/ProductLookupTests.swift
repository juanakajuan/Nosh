import Foundation
import Testing

@testable import NoshCore

private final class StubState: @unchecked Sendable {
  private let lock = NSLock()
  private var _handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?
  private var _requests: [URLRequest] = []

  func reset(handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)) {
    lock.lock()
    defer { lock.unlock() }
    _handler = handler
    _requests = []
  }

  func record(_ request: URLRequest) -> (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))? {
    lock.lock()
    defer { lock.unlock() }
    _requests.append(request)
    return _handler
  }

  var requests: [URLRequest] {
    lock.lock()
    defer { lock.unlock() }
    return _requests
  }
}

private let stubState = StubState()

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let handler = stubState.record(request) else {
      client?.urlProtocol(self, didFailWithError: URLError(.unknown))
      return
    }
    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

private func makeStubSession() -> URLSession {
  let config = URLSessionConfiguration.ephemeral
  config.protocolClasses = [StubURLProtocol.self]
  return URLSession(configuration: config)
}

private func httpResponse(for request: URLRequest, status: Int) -> HTTPURLResponse {
  HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private let nutellaOFFJSON = """
{
  "code": "3017620422003",
  "status": 1,
  "product": {
    "code": "3017620422003",
    "product_name": "Nutella",
    "brands": "Ferrero, Nutella",
    "serving_size": "1 tbsp (15 g)",
    "serving_quantity": 15,
    "nutriments": {
      "energy-kcal_100g": 539,
      "energy-kj_100g": 2252,
      "proteins_100g": 6.3,
      "carbohydrates_100g": 57.5,
      "fat_100g": 30.9,
      "fiber_100g": 0,
      "sugars_100g": 56.3,
      "saturated-fat_100g": 10.6,
      "sodium_100g": 0.0428
    }
  }
}
"""

private let chobaniSearchJSON = """
{
  "hits": [
    {
      "code": "05241547",
      "product_name": "Chobani",
      "serving_quantity": 160.0,
      "serving_size": "160.0g",
      "nutriments": {
        "energy-kcal_100g": 93.0,
        "fat_100g": 0.3,
        "saturated-fat_100g": 0.2,
        "carbohydrates_100g": 6.8,
        "sugars_100g": 5.4,
        "proteins_100g": 15.4,
        "fiber_100g": 0.1
      }
    },
    {
      "code": "0818290018342",
      "product_name": "Chobani",
      "brands": ["xx:chobani"],
      "serving_quantity": 150.0,
      "serving_size": "150 g",
      "nutriments": {
        "energy-kcal_100g": "40.0",
        "fat_100g": 0.0,
        "carbohydrates_100g": 3.3,
        "sugars_100g": 0.0,
        "proteins_100g": 8.0,
        "sodium_100g": 0.0173
      }
    }
  ]
}
"""

private let cheeriosUSDAJSON = """
{
  "totalHits": 1,
  "foods": [
    {
      "fdcId": 2517161,
      "description": "Cheerios Cereal",
      "gtinUpc": "00016000275287",
      "brandOwner": "General Mills",
      "brandName": "Cheerios",
      "servingSize": 20.0,
      "servingSizeUnit": "GRM",
      "householdServingFullText": "3/4 cup (20g)",
      "foodNutrients": [
        { "nutrientId": 1008, "value": 359 },
        { "nutrientId": 1003, "value": 12.8 },
        { "nutrientId": 1005, "value": 74.4 },
        { "nutrientId": 1004, "value": 6.41 },
        { "nutrientId": 1079, "value": 10.3 },
        { "nutrientId": 2000, "value": 2.56 },
        { "nutrientId": 1258, "value": 1.28 },
        { "nutrientId": 1093, "value": 487 },
        { "nutrientId": 1253, "value": 0 },
        { "nutrientId": 1092, "value": 641 }
      ]
    }
  ]
}
"""

@Suite struct ProductParserTests {
  @Test func parsesOpenFoodFactsV2Product() throws {
    let food = try #require(try ProductLookup.openFoodFactsProduct(Data(nutellaOFFJSON.utf8)))
    #expect(food.id == "off:3017620422003")
    #expect(food.source == .openFoodFacts)
    #expect(food.name == "Nutella")
    #expect(food.brand == "Ferrero")
    #expect(food.barcode == "3017620422003")
    #expect(food.base.calories == 539)
    #expect(food.base.protein == 6.3)
    #expect(food.base.carbs == 57.5)
    #expect(food.base.fat == 30.9)
    #expect(food.base.saturatedFat == 10.6)
    #expect(food.base.sugar == 56.3)
    #expect(abs((food.base.sodium ?? 0) - 42.8) < 0.01)
    #expect(food.servings.map(\.label) == ["1 tbsp (15 g)", "100 g", "1 g"])
    #expect(food.servings[0].grams == 15)
    #expect(abs(food.servings[0].scale - 0.15) < 0.0001)
  }

  @Test func offStatusZeroIsNotFound() throws {
    let json = #"{"code":"0000000000000","status":0,"status_verbose":"product not found"}"#
    #expect(try ProductLookup.openFoodFactsProduct(Data(json.utf8)) == nil)
  }

  @Test func parsesOffSearchHitsWithBrandArrayAndStringNumbers() throws {
    let foods = try ProductLookup.openFoodFactsHits(Data(chobaniSearchJSON.utf8))
    #expect(foods.count == 2)
    #expect(foods[0].brand == nil)
    #expect(foods[1].brand == "Chobani")
    #expect(foods[1].base.calories == 40)
    #expect(abs((foods[1].base.sodium ?? 0) - 17.3) < 0.01)
  }

  @Test func convertsKJAndRejectsNonsenseCalories() throws {
    let kjOnly = """
    {"status":1,"product":{"code":"1","product_name":"KELLOGG'S OATS","brands":"en:kellogg's","nutriments":{"energy-kj_100g":1674,"proteins_100g":10}}}
    """
    let food = try #require(try ProductLookup.openFoodFactsProduct(Data(kjOnly.utf8)))
    #expect(food.name == "Kellogg's Oats")
    #expect(food.brand == "Kellogg's")
    #expect(abs(food.base.calories - (1674 / 4.184)) < 0.01)

    let absurd = """
    {"status":1,"product":{"code":"2","product_name":"Bad","nutriments":{"energy-kcal_100g":1200,"fat_100g":10}}}
    """
    #expect(try ProductLookup.openFoodFactsProduct(Data(absurd.utf8)) == nil)
  }

  @Test func fallsBackToPerServingWhenNoPer100gOrWeight() throws {
    let json = """
    {"status":1,"product":{"code":"9","product_name":"Bar","nutriments":{"energy-kcal_serving":210,"proteins_serving":20}}}
    """
    let food = try #require(try ProductLookup.openFoodFactsProduct(Data(json.utf8)))
    #expect(food.base.calories == 210)
    #expect(food.base.protein == 20)
    #expect(food.servings == [Serving(label: "1 serving", scale: 1)])
  }

  @Test func fallsBackToPerServingWhenWeightIsAlsoPresent() throws {
    let json = """
    {"status":1,"product":{"code":"10","product_name":"Protein Bar","serving_size":"1 bar (40g)","serving_quantity":40,"nutriments":{"energy-kcal_serving":200,"proteins_serving":15}}}
    """
    let food = try #require(try ProductLookup.openFoodFactsProduct(Data(json.utf8)))
    #expect(food.base.calories == 200)
    #expect(food.base.protein == 15)
    #expect(food.servings.first == Serving(label: "1 bar (40g)", scale: 1, grams: 40))
    #expect(food.servings.last == Serving(label: "1 g", scale: 0.025, grams: 1))
  }

  @Test func toleratesNonNumericServingQuantityInOFF() throws {
    let json = """
    {"status":1,"product":{"code":"11","product_name":"Snack","serving_quantity":"varies","serving_size":"30 g","nutriments":{"energy-kcal_100g":400,"proteins_100g":10}}}
    """
    let food = try #require(try ProductLookup.openFoodFactsProduct(Data(json.utf8)))
    #expect(food.base.calories == 400)
    #expect(food.servings.first?.grams == 30)
  }

  @Test func parsesUSDAFood() throws {
    let foods = try ProductLookup.usdaFoods(Data(cheeriosUSDAJSON.utf8))
    #expect(foods.count == 1)
    let food = foods[0]
    #expect(food.id == "fdc:2517161")
    #expect(food.source == .openFoodFacts)
    #expect(food.brand == "Cheerios")
    #expect(food.barcode == "00016000275287")
    #expect(food.base.calories == 359)
    #expect(food.base.sodium == 487)
    #expect(food.base.potassium == 641)
    #expect(food.servings.map(\.label) == ["3/4 cup (20g)", "100 g", "1 g"])
    #expect(food.servings[0].grams == 20)
    #expect(abs(food.servings[0].scale - 0.2) < 0.001)
  }

  @Test func convertsUSDANonGramServingUnits() throws {
    let json = """
    {"foods":[{"fdcId":999,"description":"Almonds","servingSize":1,"servingSizeUnit":"OZ","householdServingFullText":"1 oz","foodNutrients":[{"nutrientId":1008,"value":579},{"nutrientId":1003,"value":21}]}]}
    """
    let food = try #require(try ProductLookup.usdaFoods(Data(json.utf8)).first)
    #expect(abs((food.servings[0].grams ?? 0) - 28.3495) < 0.01)
    #expect(abs(food.servings[0].scale - 0.283495) < 0.001)
  }
}

@Suite(.serialized) struct ProductLookupNetworkTests {
  @Test func off404FallsBackToUSDAWithPaddedBarcode() async throws {
    stubState.reset { request in
      let url = request.url!.absoluteString
      if url.contains("world.openfoodfacts.org") {
        return (httpResponse(for: request, status: 404), Data())
      }
      if url.contains("api.nal.usda.gov") && url.contains("query=00016000275287") {
        return (httpResponse(for: request, status: 200), Data(cheeriosUSDAJSON.utf8))
      }
      return (httpResponse(for: request, status: 200), Data(#"{"foods":[]}"#.utf8))
    }

    let lookup = ProductLookup(usdaKey: "TEST", session: makeStubSession())
    let food = try #require(try await lookup.product(barcode: "016000275287"))
    #expect(food.id == "fdc:2517161")
    #expect(stubState.requests.contains { $0.url!.host == "world.openfoodfacts.org" })
    #expect(stubState.requests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == "Nosh/1.0 (iOS food tracker)" })
  }

  @Test func offHitNeverCallsUSDA() async throws {
    stubState.reset { request in
      (httpResponse(for: request, status: 200), Data(nutellaOFFJSON.utf8))
    }

    let lookup = ProductLookup(usdaKey: "TEST", session: makeStubSession())
    let food = try #require(try await lookup.product(barcode: "3017620422003"))
    #expect(food.id == "off:3017620422003")
    #expect(stubState.requests.count == 1)
    #expect(stubState.requests[0].url!.host == "world.openfoodfacts.org")
  }

  @Test func bothFailThrows() async {
    stubState.reset { _ in throw URLError(.notConnectedToInternet) }

    let lookup = ProductLookup(usdaKey: "TEST", session: makeStubSession())
    await #expect(throws: Error.self) {
      _ = try await lookup.product(barcode: "016000275287")
    }
  }

  @Test func unreachableMainDatabaseIsNotReportedAsNotFound() async {
    stubState.reset { request in
      if request.url!.host == "world.openfoodfacts.org" { throw URLError(.timedOut) }
      return (httpResponse(for: request, status: 200), Data(#"{"foods":[]}"#.utf8))
    }
    let lookup = ProductLookup(usdaKey: "TEST", session: makeStubSession())
    await #expect(throws: Error.self) { _ = try await lookup.product(barcode: "016000275287") }
  }

  @Test func off404AndUSDAEmptyReturnsNil() async throws {
    stubState.reset { request in
      if request.url!.host == "world.openfoodfacts.org" {
        return (httpResponse(for: request, status: 404), Data())
      }
      return (httpResponse(for: request, status: 200), Data(#"{"foods":[]}"#.utf8))
    }

    let lookup = ProductLookup(usdaKey: "TEST", session: makeStubSession())
    #expect(try await lookup.product(barcode: "9999999999999") == nil)
  }

  @Test @MainActor func searchPublishesFirstSourceThenMergesBarcodeVariants() async throws {
    stubState.reset { request in
      let off = """
      {"hits":[
        {"code":"016000275287","product_name":"Cheerios","nutriments":{"energy-kcal_100g":359}},
        {"code":"016000275287","product_name":"Duplicate","nutriments":{"energy-kcal_100g":359}},
        {"code":"12345","product_name":"Oats","nutriments":{"energy-kcal_100g":100}}
      ]}
      """
      let json = request.url!.host == "search.openfoodfacts.org" ? off : cheeriosUSDAJSON
      return (httpResponse(for: request, status: 200), Data(json.utf8))
    }
    let lookup = ProductLookup(session: makeStubSession())
    var batches: [[String]] = []
    let results = try await lookup.search("Cheerios") { @MainActor foods in
      batches.append(foods.map(\.id))
    }
    #expect(batches.count == 1)
    let first = try #require(batches.first)
    #expect(first == ["fdc:2517161"] || first == ["off:016000275287", "off:12345"])
    let winner = try #require(first.first)
    #expect(results.map(\.id) == [winner, "off:12345"])
  }

  @Test @MainActor func progressiveSearchPreservesSelectionAndReservesSpace() async throws {
    stubState.reset { request in
      let off = """
      {"hits":[
        {"code":"12345","product_name":"Oats","nutriments":{"energy-kcal_100g":100}},
        {"code":"12346","product_name":"Rice","nutriments":{"energy-kcal_100g":110}}
      ]}
      """
      let json = request.url!.host == "search.openfoodfacts.org" ? off : cheeriosUSDAJSON
      return (httpResponse(for: request, status: 200), Data(json.utf8))
    }
    let lookup = ProductLookup(session: makeStubSession())
    for limit in [1, 2] {
      var displayed: [Food] = []
      let results = try await lookup.search("Cheerios", limit: limit) { @MainActor foods in
        displayed = foods
      }
      #expect(displayed.count == 1)
      #expect(results.count == limit)
      #expect(results.starts(with: displayed))
      if limit == 2 { #expect(Set(results.map(\.id)) == ["fdc:2517161", "off:12345"]) }
    }
    let ranked = try await lookup.search("Cheerios", limit: 1)
    #expect(ranked.first?.id == "fdc:2517161")
  }

  @Test func cancellationAfterPartialStopsFinalDelivery() async throws {
    stubState.reset { request in
      let json = request.url!.host == "search.openfoodfacts.org" ? chobaniSearchJSON : cheeriosUSDAJSON
      return (httpResponse(for: request, status: 200), Data(json.utf8))
    }
    let lookup = ProductLookup(session: makeStubSession())
    let task = Task {
      try await lookup.search("cereal", limit: 1) { foods in
        #expect(foods.count == 1)
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func emptySuccessAndFailureDoNotPublishOrThrow() async throws {
    stubState.reset { request in
      if request.url!.host == "search.openfoodfacts.org" { throw URLError(.timedOut) }
      return (httpResponse(for: request, status: 200), Data(#"{"foods":[]}"#.utf8))
    }
    let lookup = ProductLookup(session: makeStubSession())
    let results = try await lookup.search("milk") { _ in Issue.record("Unexpected partial") }
    #expect(results.isEmpty)
  }

  @Test func searchDedupsRanksAndSurvivesOneFailure() async throws {
    stubState.reset { request in
      if request.url!.host == "search.openfoodfacts.org" {
        throw URLError(.timedOut)
      }
      let json = """
      {"foods":[
        {"fdcId":1,"description":"Vanilla Yogurt","brandName":"Other","gtinUpc":"00011111111111","foodNutrients":[{"nutrientId":1008,"value":90}]},
        {"fdcId":2,"description":"Greek Yogurt","brandName":"Chobani","gtinUpc":"00012345678905","foodNutrients":[{"nutrientId":1008,"value":100}]},
        {"fdcId":3,"description":"Greek Yogurt Dup","brandName":"Chobani","gtinUpc":"12345678905","foodNutrients":[{"nutrientId":1008,"value":100}]},
        {"fdcId":4,"description":"No Calories","brandName":"Chobani","foodNutrients":[]}
      ]}
      """
      return (httpResponse(for: request, status: 200), Data(json.utf8))
    }

    let lookup = ProductLookup(usdaKey: "TEST", session: makeStubSession())
    let results = try await lookup.search("chobani greek", limit: 10)
    #expect(results.map(\.id) == ["fdc:2", "fdc:1"])
  }
}
