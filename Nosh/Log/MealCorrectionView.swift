import NoshCore
import SwiftUI

struct MealCorrectionView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  let issue: Catalog.MealReview.Issue
  @Binding var review: Catalog.MealReview
  let session: LogSession
  @State private var query: String
  @State private var draft: FoodLine?
  @State private var foods: [Food] = []
  @State private var searched: String?

  init(issue: Catalog.MealReview.Issue, review: Binding<Catalog.MealReview>, session: LogSession) {
    self.issue = issue
    _review = review
    self.session = session
    _query = State(initialValue: issue.part.query)
    _draft = State(initialValue: issue.food.map { issue.draft(for: $0) })
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          VStack(alignment: .leading, spacing: 4) {
            Text(issue.message)
            if let quantity = issue.part.quantity {
              let amount = quantity.formatted(.number.precision(.fractionLength(0...2)))
              Text("Requested amount: " + [amount, issue.part.unit].compactMap { $0 }.joined(separator: " "))
            }
          }.font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 10).row(.hidden)
          if let line = Binding($draft) {
            portion(line)
          } else {
            search
          }
        }
      }
      .plainRows()
      .scrollDismissesKeyboard(.immediately)
      .navigationTitle(draft == nil ? "Find food" : "Choose portion")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          Button("Skip item") {
            review.skip(issue)
            dismiss()
          }
        }
      }
    }
  }

  private func conflict(_ food: Food) -> String? {
    if session.isAdded(food.id) { return "Already added" }
    if review.suggestions.contains(where: { $0.id == food.id }) { return "Already in this review" }
    return nil
  }

  @ViewBuilder private func portion(_ line: Binding<FoodLine>) -> some View {
    let food = line.wrappedValue.food
    VStack(alignment: .leading, spacing: 8) {
      Text(food.name).font(.item)
      if let brand = food.brand { Text(brand).font(.detail) }
      if let unit = issue.part.unit, food.portion(for: issue.part) == nil {
        Text("No \(unit) measure. Choose an equivalent amount below.").font(.detail)
      }
      Button("Find another food") { draft = nil }.frame(minHeight: Metric.tap)
    }.row(.hidden)
    if let reason = conflict(food) {
      Text(reason).font(.detail).row()
    } else {
      PortionPicker(portion: line.portion, servings: food.servings).card().row(.hidden)
      Button("Use portion · \(line.wrappedValue.nutrients.calories.whole) cal") {
        guard conflict(food) == nil else { return }
        review.resolve(issue, with: line.wrappedValue)
        dismiss()
      }
      .buttonStyle(PrimaryButton()).disabled(line.wrappedValue.portion.quantity <= 0)
      .padding(.vertical, 12).row(.hidden)
    }
  }

  @ViewBuilder private var search: some View {
    TextField("Search foods", text: $query)
      .autocorrectionDisabled().textFieldStyle(.roundedBorder).padding(.vertical, 8).row(.hidden)
      .task(id: query) {
        let asked = query
        let known = app.store.searchKnown(asked).map(\.food)
        let found = asked.isEmpty ? [] : await app.catalog.search(asked).foods
        guard !Task.isCancelled, query == asked else { return }
        let ids = Set(known.map(\.id))
        foods = known + found.filter { !ids.contains($0.id) }
        searched = asked
      }
    if searched == query {
      if foods.isEmpty && !query.isEmpty {
        Text("No foods found. Try another name.").font(.detail).row()
      }
      ForEach(foods) { food in
        let reason = conflict(food)
        Button { draft = issue.draft(for: food) } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(food.name).font(.item)
            if let brand = food.brand { Text(brand).font(.detail) }
            if let reason { Text(reason).font(.detail) }
          }.padding(.vertical, 10)
        }.disabled(reason != nil).row()
      }
    }
  }
}
