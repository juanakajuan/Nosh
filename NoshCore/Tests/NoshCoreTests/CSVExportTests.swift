import Foundation
import Testing

@testable import NoshCore

@Suite struct CSVExportTests {
  @Test func formatsHeaderRowsQuotingAndCRLF() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let timestamp = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 8, minute: 5))!

    let quotedFood = Food(
      id: "f:1",
      source: .custom,
      name: "Oats, \"Steel Cut\"",
      brand: "Quaker",
      base: Nutrients(calories: 150.24, protein: 5, carbs: 27.66, fat: 2.5, fiber: 4, sodium: 0),
      servings: [Serving(label: "1 bowl", scale: 1)])
    let formulaFood = Food(
      id: "f:2",
      source: .custom,
      name: "=SUM(A1:A2)",
      brand: "@Brand",
      base: Nutrients(calories: 100, protein: 10, carbs: 5, fat: 2),
      servings: [Serving(label: "1 bar", scale: 1)])

    let entries = [
      Entry(day: Day(key: 2026_12_30), meal: .breakfast, loggedAt: timestamp, line: FoodLine(food: quotedFood)),
      Entry(day: Day(key: 2026_12_30), meal: .snacks, loggedAt: timestamp, line: FoodLine(food: formulaFood)),
    ]

    let csv = CSVExport.text(entries)
    let lines = csv.components(separatedBy: "\r\n")
    #expect(lines.last == "")
    #expect(lines.count == 4)
    #expect(
      lines[0]
        == "Date,Time,Meal,Food,Brand,Amount,Calories,Protein (g),Carbs (g),Fat (g),Fiber (g),Sugar (g),Saturated fat (g),Sodium (mg),Cholesterol (mg),Potassium (mg)")
    #expect(lines[1] == "2026-12-30,08:05,Breakfast,\"Oats, \"\"Steel Cut\"\"\",Quaker,1 bowl,150.2,5,27.7,2.5,4,,,0,,")
    #expect(lines[2] == "2026-12-30,08:05,Snacks,'=SUM(A1:A2),'@Brand,1 bar,100,10,5,2,,,,,,")
  }

  @Test func prefixesAllFormulaTriggers() {
    let entries = ["=a", "+b", "-c", "@d"].enumerated().map { idx, name in
      Entry(
        day: Day(key: 2026_01_02), meal: .lunch,
        line: FoodLine(food: Food(id: "\(idx)", source: .custom, name: name, base: .zero, servings: [])))
    }
    let lines = CSVExport.text(entries).components(separatedBy: "\r\n")
    #expect(lines[1].contains(",'=a,"))
    #expect(lines[2].contains(",'+b,"))
    #expect(lines[3].contains(",'-c,"))
    #expect(lines[4].contains(",'@d,"))
  }

  @Test func emptyEntriesReturnsHeaderOnly() {
    let csv = CSVExport.text([])
    #expect(csv.hasSuffix("\r\n"))
    #expect(csv.components(separatedBy: "\r\n").count == 2)
  }
}
