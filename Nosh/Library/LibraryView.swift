import NoshCore
import SwiftUI

struct LibraryView: View {
  enum Shelf: String, CaseIterable, Identifiable {
    case meals = "Saved", recipes = "Recipes", foods = "My foods", favorites = "Favorites"
    var id: String { rawValue }
  }
  @Environment(AppModel.self) private var app
  @State private var shelf = Shelf.meals
  @State private var dish: Dish?
  @State private var food: Food?
  @State private var newFood = false
  @State private var doomedDish: Dish?
  @State private var doomedFood: Food?
  @State private var recentlyLogged: [String: UUID] = [:]
  @State private var logCount = 0

  private var targetMeal: Meal {
    app.store.log(app.day).nextMeal(usual: app.mealsPerDay)
  }

  var body: some View {
    NavigationStack {
      List {
        Picker("Shelf", selection: $shelf) { ForEach(Shelf.allCases) { Text($0.rawValue).tag($0) } }
          .pickerStyle(.segmented).padding(.vertical, 10).row(.hidden)
        content
      }
      .plainRows()
      .navigationTitle("Library")
      .toolbar {
        Menu("New", systemImage: "plus") {
          Button("New meal", systemImage: "fork.knife") { dish = Dish(kind: .meal) }
          Button("New recipe", systemImage: "frying.pan") { dish = Dish(kind: .recipe, servings: 4) }
          Button("New food", systemImage: "carrot") { newFood = true }
        }
      }
      .sheet(item: $dish) { DishEditor(dish: $0) }
      .sheet(item: $food) { FoodEditor(food: $0) }
      .sheet(isPresented: $newFood) { FoodEditor() }
      .confirmationDialog("Delete \(doomedDish?.name ?? "")?", isPresented: Binding(get: { doomedDish != nil }, set: { if !$0 { doomedDish = nil } }), titleVisibility: .visible, presenting: doomedDish) { dish in
        Button("Delete", role: .destructive) { withAnimation(.snappy) { app.store.delete(dish) } }
      } message: { _ in Text("Days you already logged keep it.") }
      .confirmationDialog("Delete \(doomedFood?.name ?? "")?", isPresented: Binding(get: { doomedFood != nil }, set: { if !$0 { doomedFood = nil } }), titleVisibility: .visible, presenting: doomedFood) { food in
        Button("Delete", role: .destructive) { withAnimation(.snappy) { app.store.deleteCustom(food.id) } }
      } message: { _ in Text("Days you already logged keep it.") }
    }
    .sensoryFeedback(.success, trigger: logCount)
  }

  @ViewBuilder private var content: some View {
    switch shelf {
    case .meals: dishes(.meal, "Save foods you eat together and log them in one tap.", "New meal")
    case .recipes: dishes(.recipe, "Add ingredients once and log it by the serving.", "New recipe")
    case .foods:
      let foods = app.store.customFoods
      if foods.isEmpty { empty("Foods you create or correct live here.", "New food") { newFood = true } }
      let meal = targetMeal
      ForEach(foods) { item in
        let line = app.store.line(for: item)
        HStack(spacing: 4) {
          Button { food = item } label: { LineLabel(line: line) }
            .accessibilityHint("Edit food")
          logButton(key: "food:\(item.id)", name: item.name, meal: meal) {
            log([line], key: "food:\(item.id)")
          }
        }
        .buttonStyle(.plain).row()
        .swipeActions { Button("Delete", systemImage: "trash") { doomedFood = item }.tint(.over) }
      }
    case .favorites:
      let favorites = app.store.favorites
      if favorites.isEmpty { empty("Open any food and choose Favorite to keep it here.", nil) {} }
      let meal = targetMeal
      ForEach(favorites) { known in
        HStack(spacing: 4) {
          LineLabel(line: known.line)
          logButton(key: "fav:\(known.id)", name: known.food.name, meal: meal) {
            log([known.line], key: "fav:\(known.id)")
          }
        }
        .buttonStyle(.plain).row()
        .swipeActions { Button("Remove", systemImage: "star.slash") { withAnimation(.snappy) { app.store.toggleFavorite(known.food) } }.tint(.inkSecondary) }
      }
    }
  }

  @ViewBuilder private func dishes(_ kind: Dish.Kind, _ hint: String, _ action: String) -> some View {
    let list = app.store.dishes.filter { $0.kind == kind }
    if list.isEmpty { empty(hint, action) { dish = Dish(kind: kind, servings: kind == .recipe ? 4 : 1) } }
    let meal = targetMeal
    ForEach(list) { item in
      let key = "dish:\(item.id.uuidString)"
      HStack(spacing: 4) {
        Button { dish = item } label: {
          HStack(spacing: 12) {
            FoodIcon(dish: item)
            VStack(alignment: .leading, spacing: 5) {
              Text(item.name)
              Text(kind == .meal ? item.lines.map(\.food.name).formatted(.list(type: .and)) : "Makes \(item.servings.short), \(item.lines.count) ingredients")
                .font(.detail).foregroundStyle(Color.inkSecondary).lineLimit(1)
              MacroLine(nutrients: item.perServing)
            }
            Spacer(minLength: 8)
            Text(item.perServing.calories.whole).font(.number)
          }.padding(.vertical, 12).contentShape(.rect)
        }
        .accessibilityHint("Edit \(kind == .meal ? "meal" : "recipe")")
        logButton(key: key, name: item.name, meal: meal) {
          log(item.logLines, key: key, label: item.name)
        }
      }
      .buttonStyle(.plain).row()
      .swipeActions { Button("Delete", systemImage: "trash") { doomedDish = item }.tint(.over) }
    }
  }

  private func logButton(key: String, name: String, meal: Meal, action: @escaping () -> Void) -> some View {
    let logged = recentlyLogged[key] != nil
    return Button(action: action) {
      Image(systemName: logged ? "checkmark" : "plus")
        .font(.subheadline.weight(.bold)).contentTransition(.symbolEffect(.replace))
        .foregroundStyle(logged ? Color.canvas : .ink)
        .frame(width: 32, height: 32).background(logged ? Color.good : .raised, in: .circle)
        .frame(width: 48, height: 52, alignment: .trailing).contentShape(.rect)
    }
    .accessibilityLabel("Add \(name) to \(meal.name)")
  }

  private func log(_ lines: [FoodLine], key: String, label: String? = nil) {
    guard !lines.isEmpty else { return }
    app.quickAdd(lines, to: targetMeal, on: app.day, label: label)
    logCount += 1
    let token = UUID()
    withAnimation(.snappy) { recentlyLogged[key] = token }
    Task {
      try? await Task.sleep(for: .milliseconds(1200))
      if recentlyLogged[key] == token {
        withAnimation(.snappy) { recentlyLogged[key] = nil }
      }
    }
  }

  private func empty(_ hint: String, _ action: String?, perform: @escaping () -> Void) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(hint).foregroundStyle(Color.inkSecondary)
      if let action { Button(action, action: perform).buttonStyle(ChipButton(selected: true)) }
    }.padding(.vertical, 20).row(.hidden)
  }
}

struct DishEditor: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State var dish: Dish
  @State private var pickerSession: LogSession?
  @State private var adjusting: Int?

  var body: some View {
    NavigationStack {
      List {
        TextField(dish.kind == .meal ? "Meal name" : "Recipe name", text: $dish.name).font(.title2.weight(.semibold)).frame(minHeight: 56).row(.hidden)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(dish.perServing.calories.whole).font(.figure)
          Text(dish.kind == .recipe ? "calories per serving" : "calories").foregroundStyle(Color.inkSecondary)
          Spacer()
          MacroLine(nutrients: dish.perServing)
        }.padding(.bottom, 14).row(.hidden)
        if dish.kind == .recipe {
          VStack(alignment: .leading, spacing: 10) {
            Text("Servings it makes").font(.subheadline).foregroundStyle(Color.inkSecondary)
            QuantityField(value: $dish.servings, step: 1)
          }.card().row(.hidden)
        }
        Section {
          ForEach(Array(dish.lines.enumerated()), id: \.offset) { index, line in
            Button { adjusting = index } label: { LineLabel(line: line) }.buttonStyle(.plain).row()
          }
          .onDelete { dish.lines.remove(atOffsets: $0) }
          .onMove { dish.lines.move(fromOffsets: $0, toOffset: $1) }
          Button("Add \(dish.kind == .meal ? "foods" : "ingredients")", systemImage: "plus") {
            pickerSession = LogSession(store: app.store, meal: Meal(1), day: .today, destination: .collect { dish.lines += $0 })
          }.fontWeight(.medium).frame(minHeight: 52).row(.hidden)
        } header: { SectionLabel(dish.kind == .meal ? "Foods" : "Ingredients") }
      }
      .plainRows()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(dish.kind == .meal ? "Meal" : "Recipe").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            dish.name = dish.name.trimmingCharacters(in: .whitespaces)
            app.store.save(dish)
            dismiss()
          }.disabled(dish.name.trimmingCharacters(in: .whitespaces).isEmpty || dish.lines.isEmpty || dish.servings <= 0)
        }
      }
      .sheet(item: $pickerSession) { session in
        FoodPicker(session: session)
      }
      .sheet(item: $adjusting) { index in PortionSheet(line: $dish.lines[index]) }
    }
  }
}

extension Int: @retroactive Identifiable { public var id: Int { self } }

private struct PortionSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Binding var line: FoodLine
  var body: some View {
    VStack(spacing: 16) {
      LineLabel(line: line)
      PortionPicker(portion: $line.portion, servings: line.food.servings)
      Button("Done") { dismiss() }.buttonStyle(PrimaryButton()).disabled(line.portion.quantity <= 0)
    }
    .padding(Metric.gutter).presentationDetents([.height(320)]).presentationBackground(Color.canvas)
  }
}
