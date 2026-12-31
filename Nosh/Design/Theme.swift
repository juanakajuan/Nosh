import NoshCore
import SwiftUI

/// Every neutral has zero saturation. Color is only for food data and state.
extension ShapeStyle where Self == Color {
  static var canvas: Color { Color("Canvas") }
  static var surface: Color { Color("Surface") }
  static var raised: Color { Color("Raised") }
  static var line: Color { Color("Line") }
  static var ink: Color { Color("Ink") }
  static var inkSecondary: Color { Color("InkSecondary") }
  static var protein: Color { Color("Protein") }
  static var carbs: Color { Color("Carbs") }
  static var fat: Color { Color("Fat") }
  static var over: Color { Color("Over") }
  static var good: Color { Color("Good") }
}

extension Font {
  static let figure = Font.system(.title2, design: .monospaced, weight: .semibold)
  static let number = Font.system(.subheadline, design: .monospaced, weight: .medium)
  static let numberSmall = Font.system(.caption, design: .monospaced)
  static let item = Font.system(.body)
  static let detail = Font.system(.footnote)
}

enum Metric {
  static let gutter: CGFloat = 20
  static let radius: CGFloat = 12
  static let tap: CGFloat = 44
}

extension Macro {
  var tint: Color {
    switch self {
    case .protein: .protein
    case .carbs: .carbs
    case .fat: .fat
    }
  }
}

extension Double {
  var whole: String { formatted(.number.precision(.fractionLength(0))) }
  var short: String { formatted(.number.precision(.fractionLength(0...1))) }
}

extension Day {
  var title: String {
    switch self {
    case .today: "Today"
    case Day.today.adding(-1): "Yesterday"
    case Day.today.adding(1): "Tomorrow"
    default: date.formatted(.dateTime.weekday(.wide))
    }
  }
  var subtitle: String { date.formatted(.dateTime.month(.wide).day()) }
}

/// The one large number on a screen. It grows with the reader's text size.
private struct Hero: ViewModifier {
  @ScaledMetric(relativeTo: .largeTitle) private var size = 60.0
  func body(content: Content) -> some View {
    content.font(.system(size: min(size, 96), weight: .semibold, design: .monospaced)).kerning(-2)
      .lineLimit(1).minimumScaleFactor(0.5)
  }
}

/// The three macros, side by side, or stacked when the text is too large for columns.
struct MacroColumns: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  let nutrients: Nutrients
  var goals: Goals?

  var body: some View {
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    layout {
      ForEach(Macro.allCases) { macro in
        let grams = macro.grams(in: nutrients)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Circle().fill(macro.tint).frame(width: 7, height: 7)
            Text(macro.name).font(.footnote).foregroundStyle(Color.inkSecondary)
          }
          HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(goals == nil ? "\(grams.short)g" : grams.whole).font(.figure)
            if let goals { Text("/\(goals[macro].whole)g").font(.numberSmall).foregroundStyle(Color.inkSecondary) }
          }
          .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(macro.name), \(grams.whole)\(goals.map { " of \($0[macro].whole)" } ?? "") grams")
      }
    }
  }
}

struct PrimaryButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.body.weight(.semibold))
      .frame(maxWidth: .infinity, minHeight: 52)
      .foregroundStyle(Color.canvas)
      .background(Color.ink.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.25), in: .rect(cornerRadius: 14))
  }
}

struct ChipButton: ButtonStyle {
  var selected = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.subheadline.weight(.medium))
      .padding(.horizontal, 14).padding(.vertical, 8)
      .frame(minHeight: 36)
      .foregroundStyle(selected ? Color.canvas : .ink)
      .background(selected ? Color.ink : .raised, in: .capsule)
      .opacity(configuration.isPressed ? 0.7 : 1)
      .frame(minHeight: Metric.tap).contentShape(.rect)
  }
}

struct SectionLabel: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkSecondary)
      .textCase(nil)
  }
}

extension View {
  func hero() -> some View { modifier(Hero()) }
  /// The one list look: no system backgrounds, hairline separators, a shared gutter.
  func plainRows() -> some View {
    listStyle(.plain).scrollContentBackground(.hidden).background(Color.canvas)
      .environment(\.defaultMinListRowHeight, 1)
  }
  func row(_ separator: Visibility = .visible, gutter: CGFloat = Metric.gutter) -> some View {
    listRowBackground(Color.canvas)
      .listRowInsets(EdgeInsets(top: 0, leading: gutter, bottom: 0, trailing: gutter))
      .listRowSeparator(separator)
      .listRowSeparatorTint(.line)
      .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
  }
  func card() -> some View {
    padding(16).background(Color.surface, in: .rect(cornerRadius: Metric.radius))
  }
}

/// Calories eaten, colored by the macro they came from, against the day's goal.
struct EnergyBar: View {
  let nutrients: Nutrients
  let goal: Double
  var height: CGFloat = 10

  var body: some View {
    GeometryReader { geo in
      let parts = Macro.allCases.map { ($0, $0.grams(in: nutrients) * $0.caloriesPerGram) }
      let sum = parts.map(\.1).reduce(0, +)
      let filled = geo.size.width * min(max(nutrients.calories, 0) / max(goal, 1), 1)
      ZStack(alignment: .leading) {
        Capsule().fill(Color.raised)
        if filled > 0 {
          if sum > 0 {
            let active = parts.filter { $0.1 > 0 }
            let available = max(0, filled - CGFloat(max(active.count - 1, 0)) * 2)
            HStack(spacing: 2) {
              ForEach(active, id: \.0) { macro, calories in
                Rectangle().fill(macro.tint).frame(width: available * calories / sum)
              }
            }
            .frame(width: filled, alignment: .leading).clipShape(.capsule)
          } else {
            Capsule().fill(Color.ink).frame(width: filled)
          }
        }
      }
    }
    .frame(height: height)
    .animation(.snappy, value: nutrients)
    .accessibilityHidden(true)
  }
}

struct MacroLine: View {
  let nutrients: Nutrients
  var body: some View {
    HStack(spacing: 10) {
      ForEach(Macro.allCases) { macro in
        HStack(spacing: 4) {
          Circle().fill(macro.tint).frame(width: 6, height: 6)
          Text("\(macro.grams(in: nutrients).whole)g").font(.numberSmall).foregroundStyle(Color.inkSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(macro.name) \(macro.grams(in: nutrients).whole) grams")
      }
    }
  }
}
