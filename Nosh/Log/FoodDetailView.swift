import NoshCore
import SwiftUI

struct FoodDetailView: View {
  enum Purpose {
    case add(LogSession)
    case edit(Entry)
  }
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State var line: FoodLine
  let purpose: Purpose
  @State private var meal: Meal = .snacks
  @State private var time = Date()
  @State private var editingFood = false

  var body: some View {
    let n = line.nutrients
    List {
      VStack(alignment: .leading, spacing: 4) {
        Text(line.food.name).font(.title2.weight(.semibold))
        if let brand = line.food.brand { Text(brand).foregroundStyle(Color.inkSecondary) }
      }
      .padding(.vertical, 8).row(.hidden)

      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(n.calories.whole).font(.hero).kerning(-2).contentTransition(.numericText(value: n.calories)).animation(.snappy, value: n.calories)
          Text("calories").foregroundStyle(Color.inkSecondary)
        }
        HStack {
          ForEach(Macro.allCases) { macro in
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 6) {
                Circle().fill(macro.tint).frame(width: 7, height: 7)
                Text(macro.name).font(.footnote).foregroundStyle(Color.inkSecondary)
              }
              Text("\(macro.grams(in: n).short)g").font(.figure)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .padding(.bottom, 18).row(.hidden)

      VStack(spacing: 14) {
        QuantityField(value: $line.portion.quantity, step: line.portion.serving.grams == 1 ? 10 : 0.5)
        Picker("Serving", selection: $line.portion.serving) {
          ForEach(options, id: \.self) { serving in
            Text(serving.grams.map { serving.label.contains("g)") || serving.label.hasSuffix(" g") ? serving.label : "\(serving.label) (\($0.short) g)" } ?? serving.label)
              .tag(serving)
          }
        }
        .pickerStyle(.menu).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: Metric.tap)
        .background(Color.raised, in: .rect(cornerRadius: Metric.radius))
      }
      .card().row(.hidden)
      .onChange(of: line.portion.serving) { old, new in
        // Keep the same weight when moving to or from grams, so 1 cup becomes 240 g and not 1 g.
        if let a = old.grams, let b = new.grams, a == 1 || b == 1 {
          line.portion.quantity = max(((line.portion.quantity * a / b) * 100).rounded() / 100, 0.01)
        }
      }

      if case .edit = purpose {
        Picker("Meal", selection: $meal) { ForEach(Meal.allCases) { Text($0.name).tag($0) } }.frame(minHeight: 52).row()
        DatePicker("Eaten", selection: $time).frame(minHeight: 52).row()
      }

      Section { NutrientTable(nutrients: n) } header: { SectionLabel("Nutrition for this amount") }
      Text(source).font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 14).row(.hidden)
    }
    .plainRows()
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      Button(actionTitle, action: commit).buttonStyle(PrimaryButton())
        .disabled(line.portion.quantity <= 0)
        .padding(.horizontal, Metric.gutter).padding(.vertical, 10).background(Color.canvas)
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if case .edit(let entry) = purpose {
        ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
        ToolbarItem(placement: .destructiveAction) {
          Button("Delete", systemImage: "trash", role: .destructive) { dismiss(); app.delete([entry]) }
        }
      }
      if line.food.source != .quick && line.food.source != .recipe {
        ToolbarItem(placement: .primaryAction) {
          Menu("More", systemImage: "ellipsis") {
            let starred = app.store.known(line.food.id)?.isFavorite ?? false
            Button(starred ? "Remove favorite" : "Favorite", systemImage: starred ? "star.slash" : "star") { app.store.toggleFavorite(line.food) }
            Button(line.food.source == .custom ? "Edit food" : "Correct and save as mine", systemImage: "square.and.pencil") { editingFood = true }
          }
        }
      }
    }
    .sheet(isPresented: $editingFood) {
      FoodEditor(food: line.food) { line = FoodLine(food: $0) }
    }
    .onAppear {
      if case .edit(let entry) = purpose {
        meal = entry.meal
        time = Calendar.current.date(
          bySettingHour: Calendar.current.component(.hour, from: entry.loggedAt),
          minute: Calendar.current.component(.minute, from: entry.loggedAt), second: 0, of: entry.day.date) ?? entry.loggedAt
      }
    }
  }

  private var options: [Serving] {
    line.food.servings.contains(line.portion.serving) ? line.food.servings : [line.portion.serving] + line.food.servings
  }

  private var actionTitle: String {
    switch purpose {
    case .add(let session): session.isDiary ? "Add to \(session.meal.name.lowercased())" : "Add ingredient"
    case .edit: "Save"
    }
  }

  private var source: String {
    switch line.food.source {
    case .usda: "Source: USDA FoodData Central."
    case .restaurant: "Source: published by the restaurant in 2018, collected by NYC Health (MenuStat). It may have changed since."
    case .openFoodFacts: "Source: \(line.food.id.hasPrefix("fdc:") ? "USDA branded foods" : "Open Food Facts, a community database"). Check it against the package."
    case .custom: "One of your own foods."
    case .recipe: "One of your recipes."
    case .quick: "Quick add."
    }
  }

  private func commit() {
    switch purpose {
    case .add(let session):
      withAnimation(.snappy) { session.add([line], key: line.food.id) }
    case .edit(var entry):
      entry.line = line
      entry.meal = meal
      entry.day = Day(time)
      entry.loggedAt = time
      withAnimation(.snappy) { app.store.update(entry) }
    }
    dismiss()
  }
}

struct QuantityField: View {
  @Binding var value: Double
  var step = 0.5
  @FocusState private var focused: Bool
  var body: some View {
    HStack(spacing: 8) {
      nudge("minus", "Less") { value = max(step == 0.5 ? 0.25 : 1, value - (value <= step ? step / 2 : step)) }
      TextField("Amount", value: $value, format: .number.precision(.fractionLength(0...2)))
        .keyboardType(.decimalPad).multilineTextAlignment(.center).font(.figure).focused($focused)
        .frame(maxWidth: .infinity, minHeight: 48).background(Color.canvas, in: .rect(cornerRadius: 10))
        .onChange(of: value) { if !value.isFinite || value < 0 || value > 10_000 { value = 1 } }
      nudge("plus", "More") { value = min(value + step, 10_000) }
    }
    .sensoryFeedback(.selection, trigger: value)
    .toolbar { if focused { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focused = false } } } }
  }
  private func nudge(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.body.weight(.semibold)).frame(width: 56, height: 48).background(Color.raised, in: .rect(cornerRadius: 10))
    }
    .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
  }
}
