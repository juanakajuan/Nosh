import NoshCore
import os
import SwiftUI

private let settingsLogger = Logger(subsystem: "app.nosh.ios", category: "Settings")

struct SettingsView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var erasing = false
  @State private var export: URL?

  var body: some View {
    @Bindable var app = app
    NavigationStack {
      List {
        Section {
          goal("Calories", "", $app.goals.calories)
          ForEach(Macro.allCases) { macro in
            goal(macro.name, "g", Binding(get: { app.goals[macro] }, set: { app.goals[macro] = $0 }), tint: macro.tint)
          }
          let gap = app.goals.macroCalories - app.goals.calories
          if abs(gap) > 25 {
            HStack {
              Text("These macros add up to \(app.goals.macroCalories.whole) calories.").font(.detail).foregroundStyle(Color.inkSecondary)
              Spacer()
              Button("Fit to goal") {
                if app.goals.macroCalories > 0 {
                  let ratio = app.goals.calories / app.goals.macroCalories
                  for macro in Macro.allCases { app.goals[macro] = (app.goals[macro] * ratio).rounded() }
                } else {
                  app.goals.protein = (app.goals.calories * 0.30 / Macro.protein.caloriesPerGram).rounded()
                  app.goals.carbs = (app.goals.calories * 0.40 / Macro.carbs.caloriesPerGram).rounded()
                  app.goals.fat = (app.goals.calories * 0.30 / Macro.fat.caloriesPerGram).rounded()
                }
              }.buttonStyle(ChipButton())
            }.padding(.vertical, 8).row(.hidden)
          }
        } header: { SectionLabel("Daily goals") }
        Section {
          Stepper(value: $app.mealsPerDay, in: 1...Meal.limit) {
            HStack { Text("Meals per day"); Spacer(); Text("\(app.mealsPerDay)").font(.number) }
          }.frame(minHeight: 48).row()
        } header: { SectionLabel("Meals") }
        Section {
          Picker("Appearance", selection: $app.appearance) { ForEach(AppModel.Appearance.allCases) { Text($0.rawValue.capitalized).tag($0) } }.frame(minHeight: 48).row()
        } header: { SectionLabel("Display") }
        Section { ReminderRows(reminders: app.reminders, meals: Meal.first(app.mealsPerDay)) } header: { SectionLabel("Remind me to log") }
        Section {
          if let export { ShareLink("Share diary as CSV", item: export).frame(minHeight: 48).row() }
          else { Text("Preparing export").foregroundStyle(Color.inkSecondary).frame(minHeight: 48).row() }
          Button("Erase everything", role: .destructive) { erasing = true }.foregroundStyle(Color.over).frame(minHeight: 48).row()
        } header: { SectionLabel("Your data") }
        Section {
          TextField("USDA API key (optional)", text: $app.usdaKey).autocorrectionDisabled().textInputAutocapitalization(.never).font(.number).frame(minHeight: 48).row()
          Text("A free key from fdc.nal.usda.gov raises the hourly limit for packaged product search. Nosh works without one.")
            .font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 10).row()
          Text("Foods come from USDA FoodData Central, NYC Health MenuStat (restaurant menus, 2018) and Open Food Facts, which is shared under the Open Database License. Searches for packaged products and barcodes go to Open Food Facts and USDA. Your diary stays on this phone.")
            .font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 10).row(.hidden)
        } header: { SectionLabel("Food data") }
      }
      .plainRows()
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      .confirmationDialog("Erase your diary, foods, meals and recipes?", isPresented: $erasing, titleVisibility: .visible) {
        Button("Erase everything", role: .destructive) { app.store.eraseEverything() }
      } message: { Text("This cannot be undone.") }
      .task(id: app.store.revision) {
        let url = URL.temporaryDirectory.appending(path: "Nosh diary.csv")
        do {
          try CSVExport.text(app.store.allEntries).write(to: url, atomically: true, encoding: .utf8)
          export = url
        } catch {
          settingsLogger.error("Failed to write CSV export: \(error)")
          export = nil
        }
      }
    }
  }

  private func goal(_ name: String, _ unit: String, _ value: Binding<Double>, tint: Color? = nil) -> some View {
    HStack {
      if let tint { Circle().fill(tint).frame(width: 7, height: 7) }
      Text(name)
      Spacer()
      TextField(name, value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(max($0, 0), 20_000) }), format: .number.precision(.fractionLength(0)))
        .keyboardType(.numberPad).multilineTextAlignment(.trailing).font(.number).frame(maxWidth: 110)
      Text(unit).font(.detail).foregroundStyle(Color.inkSecondary).frame(width: 16, alignment: .leading)
    }.frame(minHeight: 48).row()
  }
}
