import NoshCore
import SwiftUI

struct RestaurantListView: View {
  @Environment(AppModel.self) private var app
  @State private var text = ""
  var body: some View {
    List(app.catalog.restaurants(matching: text)) { restaurant in
      NavigationLink(value: LogRoute.menu(restaurant)) {
        HStack(spacing: 12) {
          RestaurantMark(name: restaurant.name)
          Text(restaurant.name)
          Spacer()
          Text("\(restaurant.itemCount)").font(.numberSmall).foregroundStyle(Color.inkSecondary)
        }.frame(minHeight: 52)
      }.row()
    }
    .plainRows()
    .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a restaurant")
    .navigationTitle("Restaurants").navigationBarTitleDisplayMode(.inline)
  }
}

struct RestaurantMenuView: View {
  @Environment(AppModel.self) private var app
  let restaurant: Restaurant
  @Bindable var session: LogSession
  @State private var text = ""
  @State private var menu: [Food] = []
  @State private var found: [Food] = []
  @State private var searching = false
  @State private var opened: FoodLine?

  var body: some View {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    List {
      if trimmed.isEmpty {
        ForEach(sections, id: \.0) { name, foods in
          Section { ForEach(foods) { row($0) } } header: { SectionLabel(name) }
        }
        Text(menu.contains { $0.restaurantGuideYear != nil }
          ? "Some items use the restaurant’s nutrition guide. Others come from NYC Health MenuStat (2018). Open an item to see its source."
          : "Source: NYC Health MenuStat (2018). Recipes and sizes may have changed.")
          .font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 16).row(.hidden)
      } else {
        ForEach(found) { row($0) }
        if !searching && found.isEmpty { Text("Nothing on this menu matches.").foregroundStyle(Color.inkSecondary).padding(.vertical, 16).row(.hidden) }
      }
    }
    .plainRows()
    .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the menu")
    .navigationTitle(restaurant.name).navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) {
        HStack(spacing: 8) {
          RestaurantMark(name: restaurant.name, size: 24)
          Text(restaurant.name).font(.headline)
        }
      }
    }
    .navigationDestination(item: $opened) { FoodDetailView(line: $0, purpose: .add(session)) }
    .task { menu = await app.catalog.menu(restaurant.name) }
    .task(id: text) {
      let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !query.isEmpty else {
        found = []
        searching = false
        return
      }
      searching = true
      let hits = await app.catalog.search(query, in: restaurant.name, limit: 60).foods
      guard !Task.isCancelled else { return }
      found = hits
      searching = false
    }
  }

  private var sections: [(String, [Food])] {
    let order = ["Entrees", "Burgers", "Sandwiches", "Pizza", "Appetizers & Sides", "Fried Potatoes", "Salads", "Soup"]
    let last = ["Beverages", "Toppings & Ingredients"]
    func place(_ name: String) -> Int { order.firstIndex(of: name) ?? (last.firstIndex(of: name).map { 100 + $0 } ?? 50) }
    return Dictionary(grouping: menu) { $0.category ?? "Other" }.sorted { (place($0.key), $0.key) < (place($1.key), $1.key) }
      .map { ($0.key, $0.value) }
  }

  private func row(_ food: Food) -> some View {
    let line = app.store.line(for: food)
    return AddRow(line: FoodLine(food: food.withoutBrand, portion: line.portion), isAdded: session.isAdded(food.id)) {
      session.toggle([line], key: food.id)
    } open: { opened = line }
  }
}

extension Food {
  /// For lists that already sit under the restaurant's name.
  fileprivate var withoutBrand: Food {
    var copy = self
    copy.brand = nil
    return copy
  }
}
