import Foundation

public enum CSVExport {
  private static let header =
    "Date,Time,Meal,Food,Brand,Amount,Calories,Protein (g),Carbs (g),Fat (g),Fiber (g),Sugar (g),Saturated fat (g),Sodium (mg),Cholesterol (mg),Potassium (mg)"

  public static func text(_ entries: [Entry]) -> String {
    var text = ""
    render(entries) { text += $0 }
    return text
  }

  static func write(_ entries: some Sequence<Entry>, to url: URL) throws {
    let temporary = url.deletingLastPathComponent().appending(path: UUID().uuidString)
    try Data().write(to: temporary, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: temporary) }

    let file = try FileHandle(forWritingTo: temporary)
    do {
      var buffer = Data()
      try render(entries) { row in
        buffer.append(contentsOf: row.utf8)
        if buffer.count >= 64 * 1024 {
          try file.write(contentsOf: buffer)
          buffer.removeAll(keepingCapacity: true)
        }
      }
      try file.write(contentsOf: buffer)
    } catch {
      try? file.close()
      throw error
    }
    try file.close()
    // Publish only the complete file, replacing any previous export atomically.
    guard rename(temporary.path, url.path) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }

  private static func render(_ entries: some Sequence<Entry>, emit: (String) throws -> Void) rethrows {
    let timeFormatter = DateFormatter()
    timeFormatter.locale = Locale(identifier: "en_US_POSIX")
    timeFormatter.dateFormat = "HH:mm"

    try emit(header + "\r\n")
    for entry in entries {
      let n = entry.nutrients
      let key = entry.day.key
      let date = String(format: "%04d-%02d-%02d", key / 10_000, key / 100 % 100, key % 100)
      let fields = [
        date,
        timeFormatter.string(from: entry.loggedAt),
        entry.meal.name,
        safeText(entry.line.food.name),
        safeText(entry.line.food.brand ?? ""),
        safeText(entry.line.portion.text),
        format(n.calories),
        format(n.protein),
        format(n.carbs),
        format(n.fat),
        format(n.fiber),
        format(n.sugar),
        format(n.saturatedFat),
        format(n.sodium),
        format(n.cholesterol),
        format(n.potassium),
      ]
      try emit(fields.map(quote).joined(separator: ",") + "\r\n")
    }
  }

  private static func format(_ value: Double?) -> String {
    guard let value else { return "" }
    return format(value)
  }

  private static func format(_ value: Double) -> String {
    let rounded = (value * 10).rounded() / 10
    if rounded == 0 { return "0" }
    let s = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
  }

  private static func safeText(_ text: String) -> String {
    guard let first = text.first, "=+-@".contains(first) else { return text }
    return "'" + text
  }

  private static func quote(_ field: String) -> String {
    guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" }) else {
      return field
    }
    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}
