import NoshCore
import SwiftUI

/// A labeled number that may be blank.
struct NumberRow: View {
  let title: String
  let unit: String
  @Binding var value: Double?
  var body: some View {
    HStack {
      Text(title)
      Spacer()
      TextField("0", value: $value, format: .number.precision(.fractionLength(0...2)))
        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.number).frame(maxWidth: 120)
      Text(unit).font(.detail).foregroundStyle(Color.inkSecondary).frame(width: 28, alignment: .leading)
    }
    .frame(minHeight: 48).row()
  }
}

struct FoodEditor: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  private let original: Food?
  private let onSave: (Food) -> Void
  @State private var name: String
  @State private var brand: String
  @State private var barcode: String
  @State private var serving: String
  @State private var grams: Double?
  @State private var calories: Double?
  @State private var protein: Double?
  @State private var carbs: Double?
  @State private var fat: Double?
  @State private var fiber: Double?
  @State private var sugar: Double?
  @State private var saturatedFat: Double?
  @State private var sodium: Double?
  @State private var cholesterol: Double?
  @State private var potassium: Double?
  @State private var readingLabel = false
  @State private var labelNote: String?

  init(food: Food? = nil, name: String = "", barcode: String = "", onSave: @escaping (Food) -> Void = { _ in }) {
    original = food
    self.onSave = onSave
    let line = food.map { FoodLine(food: $0) }
    let n = line?.nutrients
    _name = State(initialValue: food?.name ?? name)
    _brand = State(initialValue: food?.brand ?? "")
    _barcode = State(initialValue: food?.barcode ?? barcode)
    _serving = State(initialValue: line?.portion.serving.label ?? "1 serving")
    _grams = State(initialValue: line?.portion.serving.grams)
    _calories = State(initialValue: n?.calories)
    _protein = State(initialValue: n?.protein)
    _carbs = State(initialValue: n?.carbs)
    _fat = State(initialValue: n?.fat)
    _fiber = State(initialValue: n?.fiber)
    _sugar = State(initialValue: n?.sugar)
    _saturatedFat = State(initialValue: n?.saturatedFat)
    _sodium = State(initialValue: n?.sodium)
    _cholesterol = State(initialValue: n?.cholesterol)
    _potassium = State(initialValue: n?.potassium)
  }

  var body: some View {
    NavigationStack {
      List {
        Button { readingLabel = true } label: {
          Label("Fill from a nutrition label", systemImage: "text.viewfinder").frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.raised, in: .rect(cornerRadius: Metric.radius))
        }
        .buttonStyle(.plain).fontWeight(.medium).padding(.vertical, 8).row(.hidden)
        if let labelNote { Text(labelNote).font(.detail).foregroundStyle(Color.inkSecondary).padding(.bottom, 8).row(.hidden) }
        TextField("Name", text: $name).frame(minHeight: 48).row()
        TextField("Brand (optional)", text: $brand).frame(minHeight: 48).row()
        Section {
          TextField("Serving, such as 1 cup", text: $serving).frame(minHeight: 48).row()
          NumberRow(title: "Weight", unit: "g", value: $grams)
        } header: { SectionLabel("One serving") }
        Section {
          NumberRow(title: "Calories", unit: "", value: $calories)
          NumberRow(title: "Protein", unit: "g", value: $protein)
          NumberRow(title: "Carbs", unit: "g", value: $carbs)
          NumberRow(title: "Fat", unit: "g", value: $fat)
        } header: { SectionLabel("Per serving") }
        Section {
          NumberRow(title: "Fiber", unit: "g", value: $fiber)
          NumberRow(title: "Sugar", unit: "g", value: $sugar)
          NumberRow(title: "Saturated fat", unit: "g", value: $saturatedFat)
          NumberRow(title: "Sodium", unit: "mg", value: $sodium)
          NumberRow(title: "Cholesterol", unit: "mg", value: $cholesterol)
          NumberRow(title: "Potassium", unit: "mg", value: $potassium)
          TextField("Barcode", text: $barcode).keyboardType(.numberPad).font(.number).frame(minHeight: 48).row()
        } header: { SectionLabel("Optional") }
      }
      .plainRows()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(original?.source == .custom ? "Edit food" : "New food").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!isValid) }
      }
      .fullScreenCover(isPresented: $readingLabel) { LabelScanView(onRead: apply) }
    }
  }

  private var isValid: Bool {
    let numbers = [calories, protein, carbs, fat, fiber, sugar, saturatedFat, sodium, cholesterol, potassium, grams]
    return !name.trimmingCharacters(in: .whitespaces).isEmpty && calories != nil
      && numbers.allSatisfy { ($0 ?? 0) >= 0 && ($0 ?? 0) < 100_000 }
  }

  private func apply(_ label: ParsedLabel) {
    let n = label.nutrients
    let has = label.foundFields
    if let s = label.servingLabel { serving = s }
    grams = label.servingGrams ?? grams
    if has.contains("calories") { calories = n.calories }
    if has.contains("protein") { protein = n.protein }
    if has.contains("carbs") { carbs = n.carbs }
    if has.contains("fat") { fat = n.fat }
    fiber = n.fiber ?? fiber
    sugar = n.sugar ?? sugar
    saturatedFat = n.saturatedFat ?? saturatedFat
    sodium = n.sodium ?? sodium
    cholesterol = n.cholesterol ?? cholesterol
    potassium = n.potassium ?? potassium
    labelNote = label.isUseful ? "Read \(has.count) values. Check them against the label." : "Could not read enough of that label. Try again in better light."
  }

  private func save() {
    let cleanServing = serving.trimmingCharacters(in: .whitespaces)
    let cleanBrand = brand.trimmingCharacters(in: .whitespaces)
    let cleanBarcode = barcode.filter(\.isNumber)
    var servings = [Serving(label: cleanServing.isEmpty ? "1 serving" : cleanServing, scale: 1, grams: grams)]
    if let grams, grams > 0, cleanServing != "1 g" { servings.append(Serving(label: "1 g", scale: 1 / grams, grams: 1)) }
    let food = Food(
      id: original?.source == .custom ? original!.id : "custom:\(UUID().uuidString)", source: .custom,
      name: name.trimmingCharacters(in: .whitespaces), brand: cleanBrand.isEmpty ? nil : cleanBrand,
      barcode: cleanBarcode.isEmpty ? nil : cleanBarcode,
      base: Nutrients(
        calories: calories ?? 0, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0, fiber: fiber, sugar: sugar,
        saturatedFat: saturatedFat, sodium: sodium, cholesterol: cholesterol, potassium: potassium),
      servings: servings)
    app.store.saveCustom(food)
    onSave(food)
    dismiss()
  }
}

struct QuickAddView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  let session: LogSession
  @State private var name = ""
  @State private var calories: Double?
  @State private var protein: Double?
  @State private var carbs: Double?
  @State private var fat: Double?
  @FocusState private var focused: Bool

  private var fromMacros: Double { (protein ?? 0) * 4 + (carbs ?? 0) * 4 + (fat ?? 0) * 9 }
  private var total: Double { calories ?? fromMacros }
  private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
  private var isValid: Bool {
    total > 0 && total < 20_000
      && [protein, carbs, fat].allSatisfy { ($0 ?? 0) >= 0 && ($0 ?? 0) < 10_000 }
  }
  private var nutrients: Nutrients { Nutrients(calories: total, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0) }

  var body: some View {
    NavigationStack {
      List {
        TextField(fromMacros > 0 ? fromMacros.whole : "0", value: $calories, format: .number.precision(.fractionLength(0)))
          .keyboardType(.numberPad).hero().focused($focused).row(.hidden)
        Text("calories").foregroundStyle(Color.inkSecondary).padding(.bottom, 12).row(.hidden)
        NumberRow(title: "Protein", unit: "g", value: $protein)
        NumberRow(title: "Carbs", unit: "g", value: $carbs)
        NumberRow(title: "Fat", unit: "g", value: $fat)
        TextField("Name (optional)", text: $name).frame(minHeight: 48).row()
        Section {
          HStack(spacing: 8) {
            Button("Save as food", systemImage: "carrot") { saveFood() }
            Button("Save as meal", systemImage: "fork.knife") { saveMeal() }
          }
          .buttonStyle(ChipButton()).disabled(!isValid || trimmedName.isEmpty).row(.hidden)
        } header: { SectionLabel("Name it to save it for next time") }
      }
      .plainRows()
      .safeAreaInset(edge: .bottom) {
        Button("Add to \(session.meal.name)") {
          let food = Food.quick(name: trimmedName, nutrients: nutrients)
          session.add([FoodLine(food: food)], key: food.id)
          dismiss()
        }
        .buttonStyle(PrimaryButton()).disabled(!isValid)
        .padding(.horizontal, Metric.gutter).padding(.vertical, 10).background(Color.canvas)
      }
      .navigationTitle("Quick add").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
      .onAppear { focused = true }
    }
  }

  /// Keeps the macros as one of their own foods, so it shows in search, Favorites and Your usual.
  private func saveFood() {
    let food = Food(
      id: "custom:\(UUID().uuidString)", source: .custom, name: trimmedName, base: nutrients,
      servings: [Serving(label: "1 serving", scale: 1)])
    app.store.saveCustom(food)
    session.add([FoodLine(food: food)], key: food.id)
    dismiss()
  }

  /// Keeps the macros as a one-food meal in Saved meals and recipes.
  private func saveMeal() {
    let food = Food.quick(name: trimmedName, nutrients: nutrients)
    let dish = Dish(kind: .meal, name: trimmedName, lines: [FoodLine(food: food)])
    app.store.save(dish)
    session.add(dish.logLines, key: dish.id.uuidString)
    dismiss()
  }
}
