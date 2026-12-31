import Foundation
import SwiftData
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
      Entry(day: Day(key: 2026_12_30), meal: Meal(1), loggedAt: timestamp, line: FoodLine(food: quotedFood)),
      Entry(day: Day(key: 2026_12_30), meal: Meal(4), loggedAt: timestamp, line: FoodLine(food: formulaFood)),
    ]

    let csv = CSVExport.text(entries)
    let lines = csv.components(separatedBy: "\r\n")
    #expect(lines.last == "")
    #expect(lines.count == 4)
    #expect(
      lines[0]
        == "Date,Time,Meal,Food,Brand,Amount,Calories,Protein (g),Carbs (g),Fat (g),Fiber (g),Sugar (g),Saturated fat (g),Sodium (mg),Cholesterol (mg),Potassium (mg)")
    #expect(lines[1] == "2026-12-30,08:05,Meal 1,\"Oats, \"\"Steel Cut\"\"\",Quaker,1 bowl,150.2,5,27.7,2.5,4,,,0,,")
    #expect(lines[2] == "2026-12-30,08:05,Meal 4,'=SUM(A1:A2),'@Brand,1 bar,100,10,5,2,,,,,,")
  }

  @Test func prefixesAllFormulaTriggers() {
    let entries = ["=a", "+b", "-c", "@d"].enumerated().map { idx, name in
      Entry(
        day: Day(key: 2026_01_02), meal: Meal(2),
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

  @MainActor @Test func streamsTiesAcrossBatchesAndReplacesExportAfterErase() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = directory.appending(path: "diary.store")
    let csv = directory.appending(path: "diary.csv")
    let schema = Schema([EntryRecord.self, FoodRecord.self, DishRecord.self])
    let config = ModelConfiguration("Nosh", schema: schema, url: database, cloudKitDatabase: .none)
    do {
      let context = ModelContext(try ModelContainer(for: schema, configurations: config))
      let timestamp = Date()
      for index in 0..<1_100 {
        let food = Food(id: "\(index)", source: .custom, name: "=Café, \"\(index)\"", base: .zero, servings: [])
        let day = Day(key: index.isMultiple(of: 10) ? 2026_12_31 : 2026_12_30)
        let entry = Entry(day: day, meal: Meal(1), loggedAt: timestamp, line: FoodLine(food: food))
        let record = EntryRecord(entry)
        if index == 42 { record.payload = Data() }
        context.insert(record)
      }
      try context.save()
    }

    let store = try Store(url: database)
    try await store.exportCSV(to: csv)
    let expected = CSVExport.text(store.allEntries)
    #expect(expected.components(separatedBy: "\r\n").count == 1_101)
    #expect(try Data(contentsOf: csv) == Data(expected.utf8))

    store.eraseEverything()
    try await store.exportCSV(to: csv)
    #expect(try Data(contentsOf: csv) == Data(CSVExport.text([]).utf8))
  }

  @MainActor @Test func eraseDuringExportPreventsPublication() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try Store(inMemory: true)
    let csv = directory.appending(path: "diary.csv")
    let food = Food(id: "1", source: .custom, name: "Oats", base: .zero, servings: [])
    store.add([FoodLine(food: food)], to: Meal(1), on: .today)

    // Start on the main actor and erase as soon as the export yields it.
    let export = Task.immediate { @MainActor in try await store.exportCSV(to: csv) }
    store.eraseEverything()
    await #expect(throws: CancellationError.self) { try await export.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
  }

  @MainActor @Test func failedPublishCleansUpTemporaryFile() async throws {
    let store = try Store(inMemory: true)
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let destination = directory.appending(path: "existing")
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: POSIXError.self) { try await store.exportCSV(to: destination) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["existing"])
  }
}
