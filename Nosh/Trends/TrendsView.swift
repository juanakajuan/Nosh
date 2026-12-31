import Charts
import NoshCore
import SwiftUI

struct TrendsView: View {
  @Environment(AppModel.self) private var app
  @State private var span = 7
  @State private var picked: Date?

  var body: some View {
    let trend = Trend(days: app.store.logs(Day.today.trailing(span)))
    NavigationStack {
      List {
        Picker("Period", selection: $span) { ForEach([7, 30, 90], id: \.self) { Text("\($0) days").tag($0) } }
          .pickerStyle(.segmented).padding(.vertical, 10).row(.hidden)
          .onChange(of: span) { picked = nil }
        if trend.logged.isEmpty {
          Text("Log a day and your averages show up here.").foregroundStyle(Color.inkSecondary).padding(.vertical, 20).row(.hidden)
        } else {
          headline(trend)
          chart(trend)
          Section { NutrientTable(nutrients: trend.average, goals: app.goals) } header: { SectionLabel("Average logged day") }
          let top = trend.topFoods(8)
          if !top.isEmpty {
            Section {
              ForEach(top, id: \.food.id) { item in
                HStack(alignment: .firstTextBaseline) {
                  Text(item.food.name).lineLimit(1)
                  Spacer(minLength: 12)
                  Text("\(item.count)×").font(.numberSmall).foregroundStyle(Color.inkSecondary)
                  Text(item.calories.whole).font(.number).frame(minWidth: 60, alignment: .trailing)
                }.frame(minHeight: 46).row()
              }
            } header: { SectionLabel("What you eat most") }
          }
        }
      }
      .plainRows().navigationTitle("Trends")
    }
  }

  private func headline(_ trend: Trend) -> some View {
    let shown = picked.flatMap { date in trend.days.first { $0.day == Day(date) } }
    return HStack(alignment: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        Text((shown?.total.calories ?? trend.average.calories).whole).hero().contentTransition(.numericText())
        Text(shown.map { $0.day.date.formatted(.dateTime.weekday(.wide).month().day()) } ?? "average calories a day").font(.subheadline).foregroundStyle(Color.inkSecondary)
      }
      Spacer()
      if trend.streak > 1 {
        VStack(alignment: .trailing, spacing: 2) {
          Text("\(trend.streak)").font(.figure)
          Text("days in a row").font(.footnote).foregroundStyle(Color.inkSecondary)
        }
      }
    }.padding(.vertical, 8).row(.hidden)
  }

  private func chart(_ trend: Trend) -> some View {
    let hasOther = trend.days.contains { log in
      let energy = Macro.allCases.reduce(0) { $0 + $1.grams(in: log.total) * $1.caloriesPerGram }
      return energy == 0 && log.total.calories > 0
    }
    let domain = Macro.allCases.map(\.name) + (hasOther ? ["Other"] : [])
    let range = Macro.allCases.map(\.tint) + (hasOther ? [Color.ink] : [])
    return Chart {
      ForEach(trend.days) { log in
        let energy = Macro.allCases.reduce(0) { $0 + $1.grams(in: log.total) * $1.caloriesPerGram }
        if energy == 0 && log.total.calories > 0 {
          BarMark(
            x: .value("Day", log.day.date, unit: .day),
            y: .value("Calories", log.total.calories),
            width: .ratio(span > 30 ? 0.8 : 0.62))
          .foregroundStyle(by: .value("Macro", "Other"))
          .opacity(picked == nil || Day(picked!) == log.day ? 1 : 0.35)
        } else {
          ForEach(Macro.allCases) { macro in
            // Scaled so the stack is as tall as the logged calories, which can differ from 4/4/9 math.
            BarMark(
              x: .value("Day", log.day.date, unit: .day),
              y: .value("Calories", energy > 0 ? macro.grams(in: log.total) * macro.caloriesPerGram / energy * log.total.calories : 0),
              width: .ratio(span > 30 ? 0.8 : 0.62))
            .foregroundStyle(by: .value("Macro", macro.name))
            .opacity(picked == nil || Day(picked!) == log.day ? 1 : 0.35)
          }
        }
      }
      RuleMark(y: .value("Goal", app.goals.calories)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.inkSecondary)
        .annotation(position: .top, alignment: .trailing) { Text("goal \(app.goals.calories.whole)").font(.numberSmall).foregroundStyle(Color.inkSecondary) }
    }
    .chartForegroundStyleScale(domain: domain, range: range)
    .chartXSelection(value: $picked)
    .chartLegend(position: .bottom, alignment: .leading)
    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { AxisGridLine().foregroundStyle(Color.line); AxisValueLabel().font(.numberSmall) } }
    .chartXAxis {
      AxisMarks(values: .stride(by: .day, count: span == 7 ? 1 : span == 30 ? 7 : 21)) {
        AxisValueLabel(format: span == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day(), centered: span == 7).font(.numberSmall)
      }
    }
    .frame(height: 230).padding(.vertical, 12).row(.hidden)
  }
}
