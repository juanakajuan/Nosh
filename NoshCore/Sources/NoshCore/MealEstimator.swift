import Foundation

/// A photo cannot settle portion size or hidden fat, so an estimate is three cases for the person to pick from.
public struct MealEstimate: Hashable, Sendable {
  public struct Option: Hashable, Sendable {
    public var assumption: String
    /// Calories, protein, carbs and fat. The rest is unknown.
    public var nutrients: Nutrients
    public init(assumption: String, nutrients: Nutrients) {
      self.assumption = assumption
      self.nutrients = nutrients
    }
  }
  public var name: String
  public var low: Option, likely: Option, high: Option
  public init(name: String, low: Option, likely: Option, high: Option) {
    self.name = name
    self.low = low
    self.likely = likely
    self.high = high
  }
}

public enum MealEstimateError: Error { case badKey, limitReached, busy, offline, unreadable }

public struct MealEstimator: Sendable {
  /// Lowest calorie error of the models compared head to head on weighed plates, Dec 2026 (github.com/mohamadtarabulsi/calorie-ai).
  private static let best = Model(id: "gemini-3.8-flash", timeout: 25)
  /// Answers when the best model is overloaded. Nearly as accurate (github.com/JackElieson/meal-photo-eval).
  private static let backup = Model(id: "gemini-3.5-flash-lite", timeout: 30)
  private static let maxCalories = 20_000.0
  private static let prompt = """
    Estimate the calories and macros of all the food visible in the photo.
    Identify the dish with a short menu-style name. No brand unless one is visible.
    Work out each component and its weight, using plates, cutlery and hands for scale.
    Count the cooking oil, butter, sauces, dressing and sugar that restaurants add, since these are commonly missed. \
    Do not shrink big plates to a typical portion.
    likely is your best estimate. low and high are the realistic lower and upper cases, not extremes.
    assumption tells the person how to recognize that case, in at most 8 words: counts, portion weight, rice, oil or sauce. \
    The three must differ, for example "Lean fish, small rice balls, no mayo" and "Fatty fish, large rice balls, spicy mayo".
    Calories agree with the macros at 4 per gram of protein and carbs and 9 per gram of fat, except for alcohol.
    If there is no food or drink in the photo, set isFood to false, with zeros and empty strings.
    """

  private struct Model {
    let id: String
    let timeout: TimeInterval
  }

  private let key: String
  private let session: URLSession

  public init(key: String, session: URLSession = .shared) {
    self.key = key
    self.session = session
  }

  /// nil = no food in the photo.
  public func estimate(jpeg: Data) async throws -> MealEstimate? {
    do { return try await estimate(jpeg: jpeg, with: Self.best) } catch MealEstimateError.busy {
      return try await estimate(jpeg: jpeg, with: Self.backup)
    }
  }

  private func estimate(jpeg: Data, with model: Model) async throws -> MealEstimate? {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: try request(jpeg: jpeg, model: model))
    } catch let error as URLError {
      if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
      throw error.code == .timedOut ? MealEstimateError.busy : .offline
    }
    switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
    case 200...299: return try Self.parse(data)
    case 400 where String(decoding: data, as: UTF8.self).contains("API_KEY_INVALID"): throw MealEstimateError.badKey
    case 401, 403: throw MealEstimateError.badKey
    case 402, 429: throw MealEstimateError.limitReached
    case 500...599: throw MealEstimateError.busy
    default: throw MealEstimateError.unreadable
    }
  }

  private func request(jpeg: Data, model: Model) throws -> URLRequest {
    let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model.id):generateContent")!
    var request = URLRequest(url: url, timeoutInterval: model.timeout)
    request.httpMethod = "POST"
    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")

    let number: [String: Any] = ["type": "number", "minimum": 0]
    let option = Self.object([
      "assumption": ["type": "string"], "calories": number, "protein": number, "carbs": number, "fat": number,
    ])
    let schema = Self.object([
      "isFood": ["type": "boolean"], "name": ["type": "string"], "low": option, "likely": option, "high": option,
    ])
    request.httpBody = try JSONSerialization.data(withJSONObject: [
      "store": false,
      "systemInstruction": ["parts": [["text": Self.prompt]]],
      "contents": [["role": "user", "parts": [["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]]]],
      "generationConfig": [
        "mediaResolution": "MEDIA_RESOLUTION_HIGH",
        "responseFormat": ["text": ["mimeType": "APPLICATION_JSON", "schema": schema]],
      ],
    ])
    return request
  }

  private static func object(_ properties: [String: Any]) -> [String: Any] {
    ["type": "object", "properties": properties, "required": properties.keys.sorted()]
  }

  private static func parse(_ data: Data) throws -> MealEstimate? {
    guard let candidate = (try? JSONDecoder().decode(Response.self, from: data))?.candidates?.first,
      candidate.finishReason == "STOP"
    else { throw MealEstimateError.unreadable }
    let text = (candidate.content?.parts ?? []).filter { $0.thought != true }.compactMap(\.text).joined()
    guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(text.utf8)) else { throw MealEstimateError.unreadable }
    guard answer.isFood else { return nil }

    let name = answer.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let cases = [answer.low, answer.likely, answer.high]
    let plausible = cases.allSatisfy { item in
      [item.calories, item.protein, item.carbs, item.fat].allSatisfy { $0.isFinite && $0 >= 0 }
        && item.calories < maxCalories
    }
    guard plausible, answer.likely.calories > 0, !name.isEmpty else { throw MealEstimateError.unreadable }

    let sorted = cases.sorted { $0.calories < $1.calories }.map { item in
      MealEstimate.Option(
        assumption: item.assumption.trimmingCharacters(in: .whitespacesAndNewlines),
        nutrients: Nutrients(calories: item.calories, protein: item.protein, carbs: item.carbs, fat: item.fat))
    }
    return MealEstimate(name: name, low: sorted[0], likely: sorted[1], high: sorted[2])
  }
}

// MARK: - Wire models

private struct Response: Decodable {
  struct Candidate: Decodable {
    let content: Content?
    let finishReason: String?
  }
  struct Content: Decodable { let parts: [Part]? }
  struct Part: Decodable {
    let text: String?
    let thought: Bool?
  }
  let candidates: [Candidate]?
}

private struct Answer: Decodable {
  struct Case: Decodable {
    let assumption: String
    let calories, protein, carbs, fat: Double
  }
  let isFood: Bool
  let name: String
  let low, likely, high: Case
}
