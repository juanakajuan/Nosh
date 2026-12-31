// From repo root, compile with -D BASELINE for the pre-progressive ProductLookup.
// swiftc -swift-version 6 -O NoshCore/Sources/NoshCore/{ProductLookup,SearchText,Food,Nutrients}.swift tools/benchmark_product_search.swift -o /tmp/product-search
import Foundation

private final class SearchStub: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let url = request.url!
    let usda = url.host == "api.nal.usda.gov"
    let scenario = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
      .first { $0.name == "q" || $0.name == "query" }!.value!
    let delay = switch scenario {
    case "slow-usda", "drop-usda", "empty-off", "drop-off", "drop-both": usda ? 1500 : 40
    case "slow-off": usda ? 40 : 6000
    default: 40
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) {
      if scenario == "drop-both" || scenario == (usda ? "drop-usda" : "drop-off") {
        self.client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        return
      }
      let payload = usda
        ? #"{"foods":[{"fdcId":1,"description":"Slow USDA","foodNutrients":[{"nutrientId":1008,"value":50}]}]}"#
        : scenario == "empty-off" ? #"{"hits":[]}"#
        : #"{"hits":[{"code":"12345","product_name":"Slow OFF","nutriments":{"energy-kcal_100g":55}}]}"#
      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
      self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      self.client?.urlProtocol(self, didLoad: Data(payload.utf8))
      self.client?.urlProtocolDidFinishLoading(self)
    }
  }
}

@main struct SearchBenchmark {
  static func main() async {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SearchStub.self]
    let lookup = ProductLookup(session: URLSession(configuration: config))
    print("scenario first_ms completion_ms count (add 450 ms for LogSheet debounce)")
    for scenario in ["warmup", "fast", "slow-usda", "slow-off", "drop-usda", "drop-off", "empty-off", "drop-both"] {
      let start = ContinuousClock.now
      @MainActor func elapsed() -> Int {
        let duration = (ContinuousClock.now - start).components
        return Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
      }
      var first: Int?
      do {
        #if BASELINE
        let foods = try await lookup.search(scenario)
        #else
        var selected: Food?
        let foods = try await lookup.search(scenario) { @MainActor partial in
          precondition(!partial.isEmpty && first == nil)
          selected = partial.first
          first = elapsed()
        }
        if let selected { precondition(foods.first == selected) }
        #endif
        let done = elapsed()
        precondition(!foods.isEmpty && scenario != "drop-both")
        print(scenario, first ?? done, done, foods.count)
      } catch {
        precondition(scenario == "drop-both" && first == nil)
        print(scenario, "-", elapsed(), "error")
      }
    }
  }
}
