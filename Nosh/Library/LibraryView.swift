import NoshCore
import SwiftUI

struct LibraryView: View {
  enum Shelf: String, CaseIterable, Identifiable {
    case meals = "Meals", recipes = "Recipes", foods = "My foods", favorites = "Favorites"
    var id: String { rawValue }
  }
  @Environment(AppModel.self) private var app
  @State private var shelf = Shelf.meals
  @State private var dish: Dish?
  @State private var food: Food?
  @State private var newFood = false
  @State private var doomedDish: Dish?
  @State private var doomedFood: Food?

  var body: some View {
    NavigationStack {
      List {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(Shelf.allCases) { item in
              Button(item.rawValue) { withAnimation(.snappy) { shelf = item } }.buttonStyle(ChipButton(selected: shelf == item))
                .accessibilityAddTraits(shelf == item ? .isSelected : [])
            }
          }.padding(.horizontal, Metric.gutter).padding(.vertical, 10)
        }.scrollIndicators(.hidden).row(.hidden, gutter: 0)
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
  }

  @ViewBuilder private var content: some View {
    switch shelf {
    case .meals: dishes(.meal, "Save foods you eat together and log them in one tap.", "New meal")
    case .recipes: dishes(.recipe, "Add ingredients once and log it by the serving.", "New recipe")
    case .foods:
      let foods = app.store.customFoods
      if foods.isEmpty { empty("Foods you create or correct live here.", "New food") { newFood = true } }
      ForEach(foods) { item in
        Button { food = item } label: { LineLabel(line: FoodLine(food: item)) }.buttonStyle(.plain).row()
          .swipeActions { Button("Delete", systemImage: "trash") { doomedFood = item }.tint(.over) }
      }
    case .favorites:
      let favorites = app.store.favorites
      if favorites.isEmpty { empty("Open any food and choose Favorite to keep it here.", nil) {} }
      ForEach(favorites) { known in
        LineLabel(line: known.line).row()
          .swipeActions { Button("Remove", systemImage: "star.slash") { withAnimation(.snappy) { app.store.toggleFavorite(known.food) } }.tint(.inkSecondary) }
      }
    }
  }

  @ViewBuilder private func dishes(_ kind: Dish.Kind, _ hint: String, _ action: String) -> some View {
    let list = app.store.dishes.filter { $0.kind == kind }
    if list.isEmpty { empty(hint, action) { dish = Dish(kind: kind, servings: kind == .recipe ? 4 : 1) } }
    ForEach(list) { item in
      Button { dish = item } label: {
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 5) {
            Text(item.name)
            Text(kind == .meal ? item.lines.map(\.food.name).formatted(.list(type: .and)) : "Makes \(item.servings.short), \(item.lines.count) ingredients")
              .font(.detail).foregroundStyle(Color.inkSecondary).lineLimit(1)
            MacroLine(nutrients: item.perServing)
          }
          Spacer(minLength: 12)
          Text(item.perServing.calories.whole).font(.number)
        }.padding(.vertical, 12).contentShape(.rect)
      }
      .buttonStyle(.plain).row()
      .swipeActions { Button("Delete", systemImage: "trash") { doomedDish = item }.tint(.over) }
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
  @State private var picking = false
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
          Button("Add \(dish.kind == .meal ? "foods" : "ingredients")", systemImage: "plus") { picking = true }.fontWeight(.medium).frame(minHeight: 52).row(.hidden)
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
      .sheet(isPresented: $picking) {
        FoodPicker(session: LogSession(store: app.store, meal: .snacks, day: .today, destination: .collect { dish.lines += $0 }))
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
      QuantityField(value: $line.portion.quantity, step: line.portion.serving.grams == 1 ? 10 : 0.5)
      Picker("Serving", selection: $line.portion.serving) {
        ForEach(line.food.servings.contains(line.portion.serving) ? line.food.servings : [line.portion.serving] + line.food.servings, id: \.self) { Text($0.label).tag($0) }
      }
      .pickerStyle(.menu).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44).background(Color.raised, in: .rect(cornerRadius: Metric.radius))
      Button("Done") { dismiss() }.buttonStyle(PrimaryButton())
    }
    .padding(Metric.gutter).presentationDetents([.height(320)]).presentationBackground(Color.canvas)
  }
}
