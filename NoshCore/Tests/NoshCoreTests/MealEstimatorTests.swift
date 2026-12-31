import Foundation
import Synchronization
import Testing

@testable import NoshCore

private struct Reply: Sendable {
  var status = 200
  var body = Data()
  var error: URLError.Code?
  var hangs = false
}

/// Replies are used in order, and the last one repeats.
private let stub = Mutex((replies: [Reply()], requests: [(request: URLRequest, body: Data)]()))

/// Separate from the product lookup stub, so the two suites can run in parallel.
private final class GeminiStub: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    var body = Data()
    if let stream = request.httpBodyStream {
      stream.open()
      defer { stream.close() }
      var buffer = [UInt8](repeating: 0, count: 4096)
      while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
    }
    let sent = (request: request, body: body)
    let reply = stub.withLock { state in
      state.requests.append(sent)
      return state.replies.count > 1 ? state.replies.removeFirst() : state.replies[0]
    }
    if reply.hangs { return }
    if let code = reply.error {
      client?.urlProtocol(self, didFailWithError: URLError(code))
      return
    }
    let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: reply.body)
    client?.urlProtocolDidFinishLoading(self)
  }
}

private func estimator(_ replies: Reply...) -> MealEstimator {
  stub.withLock { $0 = (replies, []) }
  let config = URLSessionConfiguration.ephemeral
  config.protocolClasses = [GeminiStub.self]
  return MealEstimator(key: "secret-key", session: URLSession(configuration: config))
}

private func option(_ calories: Double, _ assumption: String) -> [String: Any] {
  ["assumption": assumption, "calories": calories, "protein": 30, "carbs": 40, "fat": 10]
}

private func answer(
  isFood: Bool = true, name: String = "Salmon rice bowl", low: Double = 400, likely: Double = 550, high: Double = 700
) -> String {
  let object: [String: Any] = [
    "isFood": isFood, "name": name, "low": option(low, "light"), "likely": option(likely, "usual"), "high": option(high, "rich"),
  ]
  return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
}

private func generated(_ parts: [[String: Any]], finishReason: String = "STOP") -> Reply {
  let object: [String: Any] = ["candidates": [["content": ["parts": parts], "finishReason": finishReason]]]
  return Reply(body: try! JSONSerialization.data(withJSONObject: object))
}

private let badKeyBody = #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID","domain":"googleapis.com"}]}}"#

@Suite(.serialized) struct MealEstimatorTests {
  private let photo = Data([0xFF, 0xD8, 0x01, 0x02])

  @Test func sendsTheImageWithTheKeyInAHeaderOnly() async throws {
    _ = try await estimator(generated([["text": answer()]])).estimate(jpeg: photo)
    let sent = try #require(stub.withLock { $0.requests.first })
    #expect(sent.request.httpMethod == "POST")
    #expect(sent.request.value(forHTTPHeaderField: "x-goog-api-key") == "secret-key")
    #expect(!sent.request.url!.absoluteString.contains("secret-key"))
    let body = String(decoding: sent.body, as: UTF8.self).replacing("\\/", with: "/")
    #expect(body.contains(photo.base64EncodedString()))
    #expect(!body.contains("secret-key"))
  }

  @Test func readsThreeCasesAndLeavesOtherNutrientsUnknown() async throws {
    let found = try #require(try await estimator(generated([["text": answer()]])).estimate(jpeg: photo))
    #expect(found.name == "Salmon rice bowl")
    #expect(found.likely == .init(assumption: "usual", nutrients: Nutrients(calories: 550, protein: 30, carbs: 40, fat: 10)))
    #expect([found.low, found.likely, found.high].map(\.nutrients.calories) == [400, 550, 700])
  }

  @Test func ignoresThoughtsAndJoinsTheRest() async throws {
    let text = answer()
    let reply = generated([
      ["text": "Let me weigh it.", "thought": true],
      ["text": String(text.prefix(20))], ["text": String(text.dropFirst(20))],
    ])
    #expect(try await estimator(reply).estimate(jpeg: photo)?.name == "Salmon rice bowl")
  }

  @Test func ordersCasesByCalories() async throws {
    let reply = generated([["text": answer(low: 900, likely: 300, high: 600)]])
    let found = try #require(try await estimator(reply).estimate(jpeg: photo))
    #expect([found.low, found.likely, found.high].map(\.nutrients.calories) == [300, 600, 900])
    #expect([found.low, found.likely, found.high].map(\.assumption) == ["usual", "rich", "light"])
  }

  @Test func noFoodIsNil() async throws {
    let reply = generated([["text": answer(isFood: false, name: "", low: 0, likely: 0, high: 0)]])
    #expect(try await estimator(reply).estimate(jpeg: photo) == nil)
  }

  @Test func unusableAnswersAreUnreadable() async {
    let replies = [
      Reply(body: Data(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#.utf8)),
      generated([["text": answer()]], finishReason: "MAX_TOKENS"),
      generated([["text": "about 500 calories"]]),
      Reply(body: Data("<html>".utf8)),
      generated([["text": answer(low: -1)]]),
      generated([["text": answer(high: 20_000)]]),
      generated([["text": answer(likely: 0)]]),
      generated([["text": answer(name: "  ")]]),
    ]
    for reply in replies {
      await #expect(throws: MealEstimateError.unreadable) { _ = try await estimator(reply).estimate(jpeg: photo) }
    }
  }

  @Test(arguments: [
    (400, badKeyBody, MealEstimateError.badKey), (401, "", .badKey), (403, "", .badKey),
    (402, "", .limitReached), (429, "", .limitReached), (500, "", .busy), (503, "", .busy),
    (400, #"{"error":{"status":"INVALID_ARGUMENT"}}"#, .unreadable), (404, "", .unreadable),
  ])
  func httpFailures(status: Int, body: String, expected: MealEstimateError) async {
    await #expect(throws: expected) {
      _ = try await estimator(Reply(status: status, body: Data(body.utf8))).estimate(jpeg: photo)
    }
  }

  @Test(arguments: [Reply(status: 503), Reply(error: .timedOut)])
  fileprivate func anotherModelAnswersWhenTheBestIsOverloaded(first: Reply) async throws {
    let found = try await estimator(first, generated([["text": answer()]])).estimate(jpeg: photo)
    #expect(found?.name == "Salmon rice bowl")
    #expect(Set(stub.withLock { $0.requests.map(\.request.url) }).count == 2)
  }

  @Test func aRejectedKeyIsNotTriedTwice() async {
    _ = try? await estimator(Reply(status: 401), generated([["text": answer()]])).estimate(jpeg: photo)
    #expect(stub.withLock { $0.requests.count } == 1)
  }

  @Test func noConnectionIsOffline() async {
    await #expect(throws: MealEstimateError.offline) {
      _ = try await estimator(Reply(error: .notConnectedToInternet)).estimate(jpeg: photo)
    }
  }

  @Test func cancellingIsNotReportedAsOffline() async throws {
    let waiting = estimator(Reply(hangs: true))
    let task = Task { try await waiting.estimate(jpeg: photo) }
    while stub.withLock({ $0.requests.isEmpty }) { try await Task.sleep(for: .milliseconds(5)) }
    task.cancel()
    await #expect(throws: CancellationError.self) { _ = try await task.value }
  }
}

struct MealEstimateDraftTests {
  private let option = MealEstimate.Option(
    assumption: "Extra rice", nutrients: Nutrients(calories: 550, protein: 20.5, carbs: 70, fat: 21))

  @Test(arguments: ["en_US", "fr_FR", "ar_EG"])
  func editsLeaveOriginalAvailableForCancel(locale: String) {
    var draft = MealEstimateDraft(option, locale: Locale(identifier: locale))
    #expect(draft.nutrients == option.nutrients)
    draft.calories = "610"
    draft.protein = "25,5"
    draft.carbs = "80.25"
    draft.fat = "0"
    #expect(draft.nutrients == Nutrients(calories: 610, protein: 25.5, carbs: 80.25, fat: 0))
    #expect(MealEstimateDraft(option).nutrients == Nutrients(calories: 550, protein: 20.5, carbs: 70, fat: 21))
  }

  @MainActor @Test func removingEditedPhotoKeepsOtherEntries() throws {
    let store = try Store(inMemory: true)
    let day = Day(key: 2026_12_30)
    let original = Food.photo(name: "Rice", nutrients: option.nutrients)
    store.add([FoodLine(food: original)], to: Meal(1), on: day)

    var draft = MealEstimateDraft(option)
    draft.calories = "320"
    draft.carbs = "30"
    let edited = Food.photo(name: "Rice", nutrients: try #require(draft.nutrients))
    let added = store.add([FoodLine(food: edited)], to: Meal(1), on: day)
    #expect(added.first?.nutrients == Nutrients(calories: 320, protein: 20.5, carbs: 30, fat: 21))
    store.delete(added)
    #expect(store.log(day).entries.map(\.line.food.id) == [original.id])
    #expect(store.log(day).total == option.nutrients)
  }

  @Test(arguments: ["", "-1", "1.2.3", "NaN", "inf", "1e3", "20000"])
  func invalidInputDisablesAdd(value: String) {
    var draft = MealEstimateDraft(option)
    draft.calories = value
    #expect(draft.nutrients == nil)
    draft.calories = "0"
    #expect(draft.nutrients == nil)
    draft.calories = "500"
    draft.fat = value
    #expect(draft.nutrients == nil)
  }
}
