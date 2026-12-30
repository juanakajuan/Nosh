import Foundation
import Testing

@testable import NoshCore

@Suite struct WidgetSnapshotTests {
  private let goals = Goals(calories: 2000, protein: 150, carbs: 210, fat: 65)

  @Test func asOfResetsEarlierDayToZeroAndKeepsGoals() {
    let yesterday = WidgetSnapshot(
      dayKey: 2026_12_29, calories: 1450, protein: 92, carbs: 160, fat: 48, goals: goals)
    let today = yesterday.asOf(Day(key: 2026_12_30))

    #expect(today == WidgetSnapshot(
      dayKey: 2026_12_30, calories: 0, protein: 0, carbs: 0, fat: 0, goals: goals))
  }

  @Test func asOfKeepsSameOrFutureDayValues() {
    let snapshot = WidgetSnapshot(
      dayKey: 2026_12_30, calories: 1236, protein: 54, carbs: 163, fat: 41, goals: goals)

    #expect(snapshot.asOf(Day(key: 2026_12_30)) == snapshot)
    #expect(snapshot.asOf(Day(key: 2026_12_29)) == snapshot)
  }

  @Test func codableRoundTrip() throws {
    let snapshot = WidgetSnapshot(
      dayKey: 2026_12_30, calories: 1236, protein: 54, carbs: 163, fat: 41, goals: goals)
    let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
    #expect(decoded == snapshot)
  }
}
