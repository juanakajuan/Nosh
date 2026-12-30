import NoshCore
import SwiftUI

/// Launch arguments for screenshots: `-seedDemo` fills an in-memory diary, `-url nosh://log` opens a screen.
enum DemoSeed {
  static func fillIfAsked(_ app: AppModel) async {
    guard CommandLine.arguments.contains("-seedDemo") else { return }
    let plan: [(Meal, Int, [String])] = [
      (.breakfast, 8, ["2 eggs, 1 slice white bread, coffee", "oatmeal, banana, coffee", "greek yogurt, blueberries, coffee"]),
      (.lunch, 12, ["chick-fil-a chicken sandwich, medium waffle fries, medium coke", "6 oz chicken breast, 1 cup white rice, broccoli", "chipotle steak, white rice, black beans"]),
      (.dinner, 19, ["6 oz salmon, 1 cup brown rice, asparagus", "spaghetti with meat sauce, caesar salad", "ground beef, tortilla, avocado"]),
      (.snacks, 16, ["apple, peanut butter", "almonds, banana", "string cheese, grapes"]),
    ]
    for back in (0..<30).reversed() where back != 11 {
      let day = Day.today.adding(-back)
      for (meal, hour, menus) in plan where back > 0 || meal == .breakfast || meal == .lunch {
        if (back * 7 + hour) % 9 == 0 && back > 0 { continue }
        let picks = await app.catalog.breakdown(menus[(back + hour) % menus.count])
        let time = Calendar.current.date(bySettingHour: hour, minute: 12, second: 0, of: day.date)!
        app.store.add(picks.map(\.line), to: meal, on: day, at: time)
      }
    }
    let shake = await app.catalog.breakdown("1 cup whole milk, banana, 2 tbsp peanut butter").map(\.line)
    app.store.save(Dish(kind: .recipe, name: "Peanut butter shake", lines: shake, servings: 1))
    let lunch = await app.catalog.breakdown("6 oz chicken breast, 1 cup white rice, broccoli").map(\.line)
    app.store.save(Dish(kind: .meal, name: "Chicken and rice", lines: lunch))
    app.store.saveCustom(Food(
      id: "custom:demo", source: .custom, name: "Protein powder, vanilla", brand: "House brand",
      base: Nutrients(calories: 120, protein: 24, carbs: 3, fat: 1.5), servings: [Serving(label: "1 scoop", scale: 1, grams: 31)]))
  }

  static func openIfAsked(_ app: AppModel) {
    if let text = UserDefaults.standard.string(forKey: "url"), let url = URL(string: text) { app.open(url) }
  }
}
