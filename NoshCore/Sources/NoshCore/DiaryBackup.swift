import Foundation

/// A diary snapshot contains only logged entries, including their original food labels.
public struct DiaryBackup: Sendable {
  private struct Archive: Codable {
    let format: String
    let version: Int
    let entries: [Entry]
  }

  public enum Failure: Error {
    case invalid, unsupported, tooLarge
  }

  public static let byteLimit = 64 * 1024 * 1024
  static let strictServings = CodingUserInfoKey(rawValue: "Nosh.strictServings")!
  let entries: [Entry]
  public var count: Int { entries.count }

  public init(data: Data) throws {
    guard data.count <= Self.byteLimit else { throw Failure.tooLarge }
    let decoder = JSONDecoder()
    decoder.userInfo[Self.strictServings] = true
    let archive = try decoder.decode(Archive.self, from: data)
    guard archive.format == "Nosh.diary", archive.version == 1 else { throw Failure.unsupported }
    try self.init(entries: archive.entries)
  }

  init(entries: [Entry]) throws {
    var ids = Set<UUID>()
    for entry in entries {
      guard ids.insert(entry.id).inserted, entry.isValidBackupEntry else { throw Failure.invalid }
    }
    self.entries = entries
  }

  func encoded() throws -> Data {
    let data = try JSONEncoder().encode(Archive(format: "Nosh.diary", version: 1, entries: entries))
    guard data.count <= Self.byteLimit else { throw Failure.tooLarge }
    return data
  }
}

private extension Entry {
  var isValidBackupEntry: Bool {
    let key = day.key
    let components = DateComponents(year: key / 10000, month: key / 100 % 100, day: key % 100)
    let food = line.food
    let portion = line.portion
    return (10101...99991231).contains(key) && components.isValidDate(in: Calendar.current)
      && (1...Meal.limit).contains(meal.number)
      && (Date.distantPast...Date.distantFuture).contains(loggedAt)
      && !food.id.isBlank && !food.name.isBlank
      && food.servings.allSatisfy { $0.isValid && (food.base * $0.scale).isValid }
      && portion.serving.isValid && portion.quantity.isPositive && portion.scale.isPositive
      && (portion.grams?.isPositive ?? true) && food.base.isValid && nutrients.isValid
  }
}

private extension String {
  var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

private extension Double {
  // Bound untrusted amounts before the app multiplies, sums and rounds them for display.
  var isPositive: Bool { self > 0 && self <= 1e9 }
}

private extension Serving {
  var isValid: Bool { !label.isBlank && scale.isPositive && (grams?.isPositive ?? true) }
}

private extension Nutrients {
  var isValid: Bool {
    [calories, protein, carbs, fat, fiber, sugar, saturatedFat, sodium, cholesterol, potassium]
      .allSatisfy { $0 == nil || $0 == 0 || $0?.isPositive == true }
  }
}
