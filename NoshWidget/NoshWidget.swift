import AppIntents
import NoshCore
import SwiftUI
import UIKit
import WidgetKit

private extension Color {
  static func adaptive(light: UInt32, dark: UInt32) -> Color {
    Color(uiColor: UIColor { traits in
      let hex = traits.userInterfaceStyle == .dark ? dark : light
      return UIColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1)
    })
  }

  static let widgetCanvas = adaptive(light: 0xFFFFFF, dark: 0x0A0A0A)
  static let widgetInk = adaptive(light: 0x111111, dark: 0xF4F4F4)
  static let widgetSecondary = adaptive(light: 0x636363, dark: 0xA0A0A0)
  static let widgetTrack = adaptive(light: 0xECECEC, dark: 0x222222)
  static let widgetProtein = adaptive(light: 0x2F6FED, dark: 0x5B93FF)
  static let widgetCarbs = adaptive(light: 0xD98A00, dark: 0xF2B13C)
  static let widgetFat = adaptive(light: 0xD9406F, dark: 0xF26D94)
}

private extension Macro {
  var widgetTint: Color {
    switch self {
    case .protein: .widgetProtein
    case .carbs: .widgetCarbs
    case .fat: .widgetFat
    }
  }
}

private struct TodayEntry: TimelineEntry {
  let date: Date
  let snapshot: WidgetSnapshot

  var roundedRemaining: Int { Int((snapshot.goals.calories - snapshot.calories).rounded()) }
  var isOver: Bool { roundedRemaining < 0 }
  var absRemainingText: String { abs(roundedRemaining).formatted(.number) }
}

private struct TodayProvider: TimelineProvider {
  private static func placeholderSnapshot(for date: Date) -> WidgetSnapshot {
    WidgetSnapshot(
      dayKey: Day(date).key,
      calories: 1236,
      protein: 54,
      carbs: 163,
      fat: 41,
      goals: Goals(calories: 2200, protein: 140, carbs: 240, fat: 75))
  }

  private static func currentSnapshot(for date: Date) -> WidgetSnapshot {
    let day = Day(date)
    return WidgetSnapshot.read()?.asOf(day)
      ?? WidgetSnapshot(dayKey: day.key, calories: 0, protein: 0, carbs: 0, fat: 0, goals: Goals())
  }

  func placeholder(in context: Context) -> TodayEntry {
    TodayEntry(date: Date(), snapshot: Self.placeholderSnapshot(for: Date()))
  }

  func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
    let now = Date()
    let snapshot = context.isPreview ? Self.placeholderSnapshot(for: now) : Self.currentSnapshot(for: now)
    completion(TodayEntry(date: now, snapshot: snapshot))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
    let now = Date()
    let current = Self.currentSnapshot(for: now)
    let calendar = Calendar.current
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
    let nextMidnight = calendar.startOfDay(for: tomorrow)

    let entries = [
      TodayEntry(date: now, snapshot: current),
      TodayEntry(date: nextMidnight, snapshot: current.asOf(Day(nextMidnight))),
    ]
    completion(Timeline(entries: entries, policy: .after(nextMidnight)))
  }
}

private struct WidgetMacroBar: View {
  let snapshot: WidgetSnapshot
  var height: CGFloat = 6

  var body: some View {
    GeometryReader { geo in
      let parts: [(Macro, Double)] = [
        (.protein, snapshot.protein * Macro.protein.caloriesPerGram),
        (.carbs, snapshot.carbs * Macro.carbs.caloriesPerGram),
        (.fat, snapshot.fat * Macro.fat.caloriesPerGram),
      ]
      let activeParts = parts.filter { $0.1 > 0 }
      let sum = activeParts.map(\.1).reduce(0, +)
      let goal = max(snapshot.goals.calories, 1)
      let filled = geo.size.width * min(max(snapshot.calories, 0) / goal, 1)
      let gap: CGFloat = 1.5
      let available = max(0, filled - gap * CGFloat(max(activeParts.count - 1, 0)))

      ZStack(alignment: .leading) {
        Capsule().fill(Color.widgetTrack)
        if filled > 0 {
          if sum > 0 {
            HStack(spacing: gap) {
              ForEach(activeParts, id: \.0) { macro, calories in
                Rectangle()
                  .fill(macro.widgetTint)
                  .frame(width: available * (calories / sum))
              }
            }
            .frame(width: filled, alignment: .leading)
            .clipShape(.capsule)
          } else {
            Capsule()
              .fill(Color.widgetInk)
              .frame(width: filled)
          }
        }
      }
    }
    .frame(height: height)
  }
}

private struct TodayWidgetView: View {
  private static let logURL = URL(string: "nosh://log")!
  private static let scanURL = URL(string: "nosh://scan")!

  @Environment(\.widgetFamily) private var family
  let entry: TodayEntry

  var body: some View {
    Group {
      switch family {
      case .systemSmall:
        smallView
      case .systemMedium:
        mediumView
      case .accessoryCircular:
        circularView
      case .accessoryRectangular:
        rectangularView
      case .accessoryInline:
        inlineView
      default:
        smallView
      }
    }
    .widgetURL(Self.logURL)
  }

  private var smallView: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 6) {
        VStack(alignment: .leading, spacing: 2) {
          Text(entry.absRemainingText)
            .font(.system(size: 36, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.widgetInk)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
          Text(entry.isOver ? "calories over" : "calories left")
            .font(.caption)
            .foregroundStyle(Color.widgetSecondary)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
        Image(systemName: "plus")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(Color.widgetCanvas)
          .frame(width: 44, height: 44)
          .background(Color.widgetInk, in: .circle)
          .accessibilityHidden(true)
      }
      Spacer(minLength: 0)
      WidgetMacroBar(snapshot: entry.snapshot, height: 6)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  private var mediumView: some View {
    VStack(spacing: 12) {
      HStack(alignment: .center, spacing: 16) {
        VStack(alignment: .leading, spacing: 4) {
          Text(entry.absRemainingText)
            .font(.system(size: 40, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.widgetInk)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
          Text(entry.isOver ? "calories over" : "calories left")
            .font(.caption)
            .foregroundStyle(Color.widgetSecondary)
            .lineLimit(1)
          Spacer(minLength: 2)
          WidgetMacroBar(snapshot: entry.snapshot, height: 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        VStack(alignment: .leading, spacing: 6) {
          macroLine(.protein, eaten: entry.snapshot.protein, goal: entry.snapshot.goals.protein)
          macroLine(.carbs, eaten: entry.snapshot.carbs, goal: entry.snapshot.goals.carbs)
          macroLine(.fat, eaten: entry.snapshot.fat, goal: entry.snapshot.goals.fat)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      HStack(spacing: 8) {
        Link(destination: Self.logURL) {
          Text("Log food")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.widgetCanvas)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(Color.widgetInk, in: .capsule)
        }
        Link(destination: Self.scanURL) {
          Text("Scan")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.widgetInk)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(Color.widgetTrack, in: .capsule)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func macroLine(_ macro: Macro, eaten: Double, goal: Double) -> some View {
    HStack(spacing: 6) {
      Circle()
        .fill(macro.widgetTint)
        .frame(width: 6, height: 6)
      Text("\(macro.name) \(eaten.formatted(.number.precision(.fractionLength(0))))/\(goal.formatted(.number.precision(.fractionLength(0))))g")
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(Color.widgetInk)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
  }

  private var circularView: some View {
    let goal = max(entry.snapshot.goals.calories, 1)
    let value = min(max(entry.snapshot.calories, 0), goal)
    return Gauge(value: value, in: 0...goal) {
      Text(entry.isOver ? "over" : "left")
    } currentValueLabel: {
      Text(entry.absRemainingText)
        .font(.system(.body, design: .monospaced, weight: .semibold))
        .minimumScaleFactor(0.5)
        .lineLimit(1)
    }
    .gaugeStyle(.accessoryCircularCapacity)
  }

  private var rectangularView: some View {
    let p = entry.snapshot.protein.formatted(.number.precision(.fractionLength(0)))
    let c = entry.snapshot.carbs.formatted(.number.precision(.fractionLength(0)))
    let f = entry.snapshot.fat.formatted(.number.precision(.fractionLength(0)))
    return VStack(alignment: .leading, spacing: 2) {
      Text("\(entry.absRemainingText) \(entry.isOver ? "over" : "left")")
        .font(.system(.headline, design: .monospaced, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
      Text("P \(p)  C \(c)  F \(f)")
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var inlineView: some View {
    Text("\(entry.absRemainingText) calories \(entry.isOver ? "over" : "left")")
      .monospacedDigit()
  }
}

struct TodayWidget: Widget {
  static let kind = "Today"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: Self.kind, provider: TodayProvider()) { entry in
      TodayWidgetView(entry: entry)
        .containerBackground(Color.widgetCanvas, for: .widget)
    }
    .configurationDisplayName("Today")
    .description("Calories left and macros at a glance.")
    .supportedFamilies([
      .systemSmall,
      .systemMedium,
      .accessoryCircular,
      .accessoryRectangular,
      .accessoryInline,
    ])
  }
}

struct ScanFoodControl: ControlWidget {
  static let kind = "app.nosh.ios.control.scan"

  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: Self.kind) {
      ControlWidgetButton(action: OpenURLIntent(URL(string: "nosh://scan")!)) {
        Label("Scan food", systemImage: "barcode.viewfinder")
      }
    }
    .displayName("Scan food")
    .description("Open Nosh directly to the barcode scanner.")
  }
}

@main
struct NoshWidgetBundle: WidgetBundle {
  var body: some Widget {
    TodayWidget()
    ScanFoodControl()
  }
}
