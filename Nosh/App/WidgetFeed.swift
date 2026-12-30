import NoshCore
import WidgetKit

enum WidgetFeed {
  @MainActor static func push(log: DayLog, goals: Goals) {
    guard log.day == .today else { return }
    let snapshot = WidgetSnapshot(
      dayKey: log.day.key,
      calories: log.total.calories,
      protein: log.total.protein,
      carbs: log.total.carbs,
      fat: log.total.fat,
      goals: goals)
    guard WidgetSnapshot.read() != snapshot else { return }
    snapshot.write()
    WidgetCenter.shared.reloadTimelines(ofKind: "Today")
  }
}
