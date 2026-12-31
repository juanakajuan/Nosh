import NoshCore
import SwiftUI

struct TodayView: View {
  @Environment(AppModel.self) private var app
  @State private var editing: Entry?
  @State private var savingMeal: Dish?
  @State private var showSettings = false
  @State private var showCalendar = false

  var body: some View {
    let log = app.store.log(app.day)
    NavigationStack {
      List {
        WeekStrip().row(.hidden, gutter: 0)
        NavigationLink { DayNutritionView(log: log) } label: { DaySummary(log: log) }
          .navigationLinkIndicatorVisibility(.hidden).row(.hidden)
        if !app.goalsAreSet {
          HStack {
            Text("\(app.goals.calories.whole) is only a starting goal.").font(.subheadline).foregroundStyle(Color.inkSecondary)
            Spacer()
            Button("Set yours") { showSettings = true }.buttonStyle(ChipButton())
          }.padding(.bottom, 8).row(.hidden)
        }
        ForEach(log.meals(usual: app.mealsPerDay)) { meal in
          MealSection(meal: meal, entries: log.entries(in: meal), editing: $editing, savingMeal: $savingMeal)
        }
        Color.clear.frame(height: 24).row(.hidden)
      }
      .plainRows()
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          Button { showCalendar = true } label: {
            VStack(spacing: 0) {
              Text(app.day.title).font(.headline)
              Text(app.day.subtitle).font(.caption).foregroundStyle(Color.inkSecondary)
            }
          }
          .buttonStyle(.plain).accessibilityHint("Choose a day")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Settings", systemImage: "gearshape") { showSettings = true }
        }
        if app.day != .today {
          ToolbarItem(placement: .topBarLeading) {
            Button("Today") { withAnimation(.snappy) { app.day = .today } }
          }
        }
      }
      .sheet(isPresented: $showSettings) { SettingsView() }
      .sheet(isPresented: $showCalendar) { DayPicker() }
      .sheet(item: $editing) { entry in
        NavigationStack { FoodDetailView(line: entry.line, purpose: .edit(entry)) }
      }
      .sheet(item: $savingMeal) { DishEditor(dish: $0) }
    }
  }
}

private struct DaySummary: View {
  @Environment(AppModel.self) private var app
  let log: DayLog

  var body: some View {
    let left = app.goals.calories - log.total.calories
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        Text(abs(left).whole).hero()
          .foregroundStyle(left < 0 ? Color.over : .ink)
          .contentTransition(.numericText(value: left)).animation(.snappy, value: left)
        Text("calories \(left < 0 ? "over" : "left"), \(log.total.calories.whole) of \(app.goals.calories.whole) eaten")
          .font(.subheadline).foregroundStyle(Color.inkSecondary)
      }
      EnergyBar(nutrients: log.total, goal: app.goals.calories)
      MacroColumns(nutrients: log.total, goals: app.goals)
    }
    .padding(.top, 12).padding(.bottom, 20)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\(abs(left).whole) calories \(left < 0 ? "over" : "left"). \(log.total.calories.whole) of \(app.goals.calories.whole) eaten. "
        + Macro.allCases.map { "\($0.name) \($0.grams(in: log.total).whole) of \(app.goals[$0].whole) grams" }.joined(separator: ", "))
    .accessibilityHint("Shows all nutrients")
  }
}

private struct MealSection: View {
  @Environment(AppModel.self) private var app
  let meal: Meal
  let entries: [Entry]
  @Binding var editing: Entry?
  @Binding var savingMeal: Dish?

  var body: some View {
    HStack(spacing: 0) {
      Menu {
        let yesterday = app.store.log(app.day.adding(-1)).entries(in: meal)
        Button("Copy from the day before", systemImage: "doc.on.doc") {
          withAnimation(.snappy) { _ = app.store.add(yesterday.map(\.line), to: meal, on: app.day) }
        }.disabled(yesterday.isEmpty)
        Button("Save for next time", systemImage: "bookmark") {
          savingMeal = Dish(kind: .meal, name: "", lines: entries.map(\.line))
        }.disabled(entries.isEmpty)
        Button("Delete all", systemImage: "trash", role: .destructive) { app.delete(entries) }.disabled(entries.isEmpty)
      } label: {
        HStack(spacing: 8) {
          Text(meal.name).font(.headline).foregroundStyle(Color.ink)
          if !entries.isEmpty {
            Text(entries.map(\.nutrients.calories).reduce(0, +).whole).font(.number).foregroundStyle(Color.inkSecondary)
          }
          Spacer()
        }
        .frame(minHeight: 52).contentShape(.rect)
      }
      .accessibilityLabel("\(meal.name), more actions")
      Button { app.startLogging(meal: meal) } label: {
        Image(systemName: "plus").font(.body.weight(.medium)).frame(width: Metric.tap, height: 52, alignment: .trailing).contentShape(.rect)
      }
      .accessibilityLabel("Add to \(meal.name)")
    }
    .buttonStyle(.plain)
    .row(.visible)

    ForEach(entries) { entry in
      Button { editing = entry } label: { LineLabel(line: entry.line) }
        .buttonStyle(.plain)
        .row(.hidden)
        .swipeActions(edge: .trailing) {
          Button("Delete", systemImage: "trash", role: .destructive) { app.delete([entry]) }
        }
        .swipeActions(edge: .leading) {
          Button("Again", systemImage: "plus") { withAnimation(.snappy) { _ = app.store.add([entry.line], to: meal, on: app.day) } }
            .tint(.inkSecondary)
        }
        .contextMenu {
          Menu("Move to", systemImage: "arrow.right") {
            ForEach(app.mealChoices(on: app.day).filter { $0 != meal }) { other in
              Button(other.name) {
                var moved = entry
                moved.meal = other
                withAnimation(.snappy) { app.store.update(moved) }
              }
            }
          }
          if app.day != .today {
            Button("Copy to today", systemImage: "doc.on.doc") { app.store.add([entry.line], to: meal, on: .today) }
          }
          Button("Delete", systemImage: "trash", role: .destructive) { app.delete([entry]) }
        }
    }
    if !entries.isEmpty { Color.clear.frame(height: 10).row(.hidden) }
  }
}

/// Name on the left, calories on the right. Used wherever a food in an amount is listed.
struct LineLabel: View {
  let line: FoodLine
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(line.food.name).font(.item).lineLimit(2)
        Text([line.food.brand, line.portion.text].compactMap(\.self).joined(separator: ", "))
          .font(.detail).foregroundStyle(Color.inkSecondary).lineLimit(1)
      }
      Spacer(minLength: 8)
      Text(line.nutrients.calories.whole).font(.number)
    }
    .padding(.vertical, 9).contentShape(.rect)
    .accessibilityElement(children: .combine)
  }
}

/// Weeks page sideways. Each day shows how full it was.
private struct WeekStrip: View {
  @Environment(AppModel.self) private var app
  @State private var week: Int? = 0

  private func days(_ week: Int) -> [Day] {
    let weekday = Calendar.current.component(.weekday, from: Day.today.date)
    let offset = (weekday - Calendar.current.firstWeekday + 7) % 7
    let start = Day.today.adding(-offset + week * 7)
    return (0..<7).map { start.adding($0) }
  }

  private func weekIndex(for day: Day) -> Int {
    let cal = Calendar.current
    let weekday = cal.component(.weekday, from: Day.today.date)
    let offset = (weekday - cal.firstWeekday + 7) % 7
    let currentWeekStart = Day.today.adding(-offset).date
    let deltaDays = cal.dateComponents([.day], from: currentWeekStart, to: day.date).day ?? 0
    return max(-104, min(0, Int(floor(Double(deltaDays) / 7.0))))
  }

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(-104...0, id: \.self) { week in
          HStack(spacing: 0) {
            ForEach(app.store.logs(days(week))) { log in cell(log) }
          }
          .padding(.horizontal, 12).containerRelativeFrame(.horizontal)
        }
      }
      .scrollTargetLayout()
    }
    .scrollTargetBehavior(.paging).scrollPosition(id: $week).scrollIndicators(.hidden)
    .defaultScrollAnchor(.trailing)
    .onChange(of: app.day) { _, newDay in
      let target = weekIndex(for: newDay)
      if week != target { withAnimation(.snappy) { week = target } }
    }
    .frame(height: 76).dynamicTypeSize(...DynamicTypeSize.xLarge)
  }

  private func cell(_ log: DayLog) -> some View {
    let day = log.day
    let selected = day == app.day
    let filled = min(log.total.calories / max(app.goals.calories, 1), 1)
    return Button { withAnimation(.snappy) { app.day = day } } label: {
      VStack(spacing: 6) {
        Text(day.date.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(Color.inkSecondary)
        Text("\(day.key % 100)").font(.system(.subheadline, design: .monospaced, weight: selected ? .bold : .regular))
          .foregroundStyle(day > .today ? Color.inkSecondary : .ink)
        Capsule().fill(Color.raised).frame(width: 22, height: 4)
          .overlay(alignment: .leading) { Capsule().fill(Color.ink).frame(width: 22 * filled) }
      }
      .frame(maxWidth: .infinity, minHeight: 60)
      .background(selected ? Color.surface : .clear, in: .rect(cornerRadius: 10))
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct DayPicker: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    DatePicker("Day", selection: Binding(get: { app.day.date }, set: { app.day = Day($0); dismiss() }), displayedComponents: .date)
      .datePickerStyle(.graphical).padding().presentationDetents([.medium])
  }
}

struct DayNutritionView: View {
  @Environment(AppModel.self) private var app
  let log: DayLog
  var body: some View {
    List {
      Section { NutrientTable(nutrients: log.total, goals: app.goals) } header: { SectionLabel("Against your goals") }
      Section {
        ForEach(log.meals(usual: app.mealsPerDay)) { meal in
          let sum = log.entries(in: meal).map(\.nutrients).total()
          HStack {
            Text(meal.name)
            Spacer()
            MacroLine(nutrients: sum)
            Text(sum.calories.whole).font(.number).frame(width: 60, alignment: .trailing)
          }.frame(minHeight: 44).row()
        }
      } header: { SectionLabel("By meal") }
    }
    .plainRows()
    .navigationTitle(log.day.title).navigationBarTitleDisplayMode(.inline)
  }
}

/// Every nutrient the app tracks. Unknown values say so instead of reading as zero.
struct NutrientTable: View {
  let nutrients: Nutrients
  var goals: Goals?

  var body: some View {
    let n = nutrients
    line("Calories", n.calories, "", goals?.calories)
    line("Protein", n.protein, "g", goals?.protein, .protein)
    line("Carbs", n.carbs, "g", goals?.carbs, .carbs)
    line("Fiber", n.fiber, "g", nil, indent: true)
    line("Sugar", n.sugar, "g", nil, indent: true)
    line("Fat", n.fat, "g", goals?.fat, .fat)
    line("Saturated fat", n.saturatedFat, "g", nil, indent: true)
    line("Sodium", n.sodium, "mg", nil)
    line("Cholesterol", n.cholesterol, "mg", nil)
    line("Potassium", n.potassium, "mg", nil)
  }

  private func line(_ name: String, _ value: Double?, _ unit: String, _ goal: Double?, _ tint: Color = .ink, indent: Bool = false) -> some View {
    VStack(spacing: 6) {
      HStack {
        Text(name).foregroundStyle(indent ? Color.inkSecondary : .ink).padding(.leading, indent ? 16 : 0)
        Spacer()
        if let value {
          Text("\(unit == "g" ? value.short : value.whole)\(unit)").font(.number)
          if let goal { Text("/ \(goal.whole)").font(.numberSmall).foregroundStyle(Color.inkSecondary) }
        } else {
          Text("Not listed").font(.detail).foregroundStyle(Color.inkSecondary)
        }
      }
      if let goal, let value {
        Capsule().fill(Color.raised).frame(height: 4).overlay(alignment: .leading) {
          GeometryReader { Capsule().fill(tint).frame(width: $0.size.width * min(value / max(goal, 1), 1)) }
        }
      }
    }
    .padding(.vertical, 10)
    .row()
    .accessibilityElement(children: .combine)
  }
}
