import Foundation
import Testing

@testable import NoshCore

@MainActor @Suite struct DiaryBackupTests {
  let day = Day(key: 20240229)
  let line = FoodLine(
    food: Food(
      id: "custom:123", source: .custom, name: "Rice, beans & café", brand: "Test",
      base: Nutrients(calories: 125.5, protein: 5, carbs: 20, fat: 2, fiber: 3.5, sugar: 0,
                      saturatedFat: 0.7, sodium: 210, cholesterol: nil, potassium: 100),
      servings: [Serving(label: "1 bowl", scale: 2, grams: 200), Serving(label: "1 g", scale: 0.01, grams: 1)]),
    portion: Portion(serving: Serving(label: "1 g", scale: 0.01, grams: 1), quantity: 132.75))

  @Test func roundTripAndRepeat() async throws {
    let source = try Store(inMemory: true)
    let entries = source.add([line, line], to: Meal(8), on: day, at: Date(timeIntervalSinceReferenceDate: 765432100.123456))
    let backup = try await DiaryBackup(data: source.diaryBackup())
    let target = try Store(inMemory: true)
    #expect(target.log(day).entries.isEmpty)
    var changes = 0
    target.onChange = { changes += 1 }
    #expect(try target.importDiary(backup) == 2)
    #expect(target.log(day).entries == entries)
    #expect(try target.importDiary(backup) == 0)
    #expect(changes == 1)
    #expect(target.allEntries == entries)
  }

  @Test func persistedRestoreSkipsDuplicatesAfterReopening() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "backup.json")
    let database = directory.appending(path: "test.store")
    let source = try Store(inMemory: true)
    let entries = source.add([line], to: Meal(3), on: day)
    try await source.diaryBackup().write(to: file)
    let backup = try DiaryBackup(data: Data(contentsOf: file))
    do {
      let target = try Store(url: database)
      #expect(try target.importDiary(backup) == 1)
    }
    let reopened = try Store(url: database)
    #expect(reopened.allEntries == entries)
    #expect(try reopened.importDiary(backup) == 0)
  }

  @Test func localEditsWinEvenWhenMadeAfterReadingTheFile() async throws {
    let store = try Store(inMemory: true)
    let entries = store.add([line, line], to: Meal(1), on: day)
    let backup = try await DiaryBackup(data: store.diaryBackup())
    var edited = entries[0]
    edited.day = day.adding(-1)
    edited.line.portion.quantity = 42
    store.update(edited)
    store.delete([entries[1]])
    let other = store.add([line], to: Meal(2), on: day)
    #expect(try store.importDiary(backup) == 1)
    #expect(Set(store.allEntries) == Set([edited, entries[1]] + other))
  }

  @Test func rejectsInvalidFilesBeforeSavingAnyRows() async throws {
    let store = try Store(inMemory: true)
    let entries = store.add([line, line], to: Meal(2), on: day)
    let data = try await store.diaryBackup()
    let json = String(decoding: data, as: UTF8.self)
    store.delete(entries)
    let revision = store.revision
    for (original, replacement) in [
      ("\"version\":1", "\"version\":2"), ("Nosh.diary", "Other"),
      (entries[1].id.uuidString, entries[0].id.uuidString),
      ("20240229", "20240230"), ("\"number\":2", "\"number\":9"),
      ("132.75", "0"), ("\"scale\":2", "\"scale\":-1"), ("\"fiber\":3.5", "\"fiber\":-1"),
      ("125.5", "1e300"), ("\"servings\":[", "\"servings\":[],\"ignored\":[")
    ] {
      let range = try #require(json.range(of: original, options: .backwards))
      let invalid = json.replacingCharacters(in: range, with: replacement)
      #expect(invalid != json)
      #expect(throws: (any Error).self) {
        try store.importDiary(DiaryBackup(data: Data(invalid.utf8)))
      }
    }
    #expect(throws: (any Error).self) { try DiaryBackup(data: data.dropLast()) }
    #expect(store.allEntries.isEmpty)
    #expect(store.revision == revision)
  }
}
