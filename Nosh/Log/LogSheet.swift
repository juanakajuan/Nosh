import NoshCore
import SwiftUI

struct LogSheet: View {
  @Environment(AppModel.self) private var app
  let request: LogRequest
  @State private var session: LogSession?

  var body: some View {
    Group {
      if let session { FoodPicker(session: session, start: request.start) } else { Color.canvas }
    }
    .onAppear { if session == nil { session = LogSession(store: app.store, meal: request.meal, day: request.day) } }
  }
}

enum LogRoute: Hashable {
  case food(FoodLine)
  case menu(Restaurant)
  case restaurants
}

struct FoodPicker: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Bindable var session: LogSession
  var start: LogRequest.Start = .search

  @State private var text = ""
  @State private var path: [LogRoute] = []
  @State private var results = SearchResults()
  @State private var review = Catalog.MealReview()
  @State private var correcting: Catalog.MealReview.Issue?
  @State private var searched = ""
  @State private var packaged: [Food] = []
  @State private var packagedState = PackagedState.idle
  @State private var scanning = false
  @State private var photo: PhotoStart?
  @State private var quickAdding = false
  @State private var creating = false
  @State private var didStart = false
  @FocusState private var focused: Bool

  private enum PackagedState { case idle, loading, failed }
  private enum PhotoStart: Identifiable {
    case request, picker
    var id: Self { self }
  }
  private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    NavigationStack(path: $path) {
      List {
        if query.isEmpty { emptyQuery } else if searched == query { matches }
        Color.clear.frame(height: 8).row(.hidden)
      }
      .plainRows()
      .scrollDismissesKeyboard(.immediately)
      .safeAreaInset(edge: .bottom, spacing: 0) { searchBar }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { toolbar }
      .navigationDestination(for: LogRoute.self) { route in
        switch route {
        case .food(let line): FoodDetailView(line: line, purpose: .add(session))
        case .menu(let restaurant): RestaurantMenuView(restaurant: restaurant, session: session)
        case .restaurants: RestaurantListView()
        }
      }
    }
    .task(id: query) { await search() }
    .sensoryFeedback(.success, trigger: session.count) { $1 > $0 }
    .onAppear {
      guard !didStart else { return }
      didStart = true
      switch start {
      case .search: focused = true
      case .scan: scanning = true
      case .quick: quickAdding = true
      case .photo: photo = .request
      }
    }
    .onDisappear { session.finish() }
    .fullScreenCover(isPresented: $scanning) { ScannerView(session: session) }
    .fullScreenCover(item: $photo) { MealPhotoView(session: session, closesLog: $0 == .request) }
    .sheet(item: $correcting) { issue in
      MealCorrectionView(issue: issue, review: $review, session: session)
    }
    .sheet(isPresented: $quickAdding) { QuickAddView(session: session) }
    .sheet(isPresented: $creating) {
      FoodEditor(name: query) { food in session.add([FoodLine(food: food)], key: food.id) }
    }
  }

  // MARK: Nothing typed yet

  @ViewBuilder private var emptyQuery: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        Button("Scan", systemImage: "barcode.viewfinder") { scanning = true }
        if session.isDiary { Button("Photo", systemImage: "camera") { photo = .picker } }
        Button("Restaurants", systemImage: "storefront") { path.append(.restaurants) }
        if session.isDiary { Button("Quick add", systemImage: "bolt") { quickAdding = true } }
        Button("New food", systemImage: "square.and.pencil") { creating = true }
      }
      .buttonStyle(ChipButton()).padding(.horizontal, Metric.gutter).padding(.vertical, 10)
    }
    .scrollIndicators(.hidden).row(.hidden, gutter: 0)

    if session.isDiary {
      let previous = app.store.log(session.day.adding(-1)).entries(in: session.meal)
      let prevKey = "previous:\(session.day.key):\(session.meal.key)"
      if !previous.isEmpty {
        Section {
          AddRow(
            title: "Same \(session.meal.name) as the day before",
            detail: previous.map(\.line.food.name).formatted(.list(type: .and)),
            calories: previous.map(\.nutrients).total().calories, isAdded: session.isAdded(prevKey), emoji: "🍱",
            add: { session.toggle(previous.map(\.line), key: prevKey) }, open: nil)
        }
      }
    }
    let usual = app.store.suggestions(for: session.meal)
    if !usual.isEmpty {
      Section { ForEach(usual) { lineRow($0.line) } } header: { SectionLabel("Your usual") }
    }
    if !app.store.dishes.isEmpty {
      Section { ForEach(app.store.dishes) { dishRow($0) } } header: { SectionLabel("Saved meals and recipes") }
    }
    let shown = Set(usual.map(\.id))
    let favorites = app.store.favorites.filter { !shown.contains($0.id) }
    if !favorites.isEmpty {
      Section { ForEach(favorites) { lineRow($0.line) } } header: { SectionLabel("Favorites") }
    }
    if usual.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text("Type it the way you would say it").font(.headline)
        ForEach(["chick-fil-a sandwich, fries and a coke", "two eggs and a cup of blueberries", "150g chicken breast"], id: \.self) { example in
          Button { text = example } label: {
            Text(example).foregroundStyle(Color.inkSecondary)
              .frame(maxWidth: .infinity, minHeight: Metric.tap, alignment: .leading)
          }.buttonStyle(.plain)
        }
      }
      .padding(.vertical, 12).row(.hidden)
    }
  }

  // MARK: Results

  @ViewBuilder private var matches: some View {
    if review.single == nil {
      Section {
        if let notice = review.notice {
          Label(notice, systemImage: "exclamationmark.circle").font(.detail).padding(.vertical, 10).row()
        } else if review.issues.isEmpty && review.suggestions.isEmpty {
          Text("All foods skipped. Edit the description to start over.").font(.detail).row()
        }
        ForEach(review.issues) { issue in
          Button {
            focused = false
            correcting = issue
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              Label(issue.message, systemImage: "exclamationmark.circle").font(.detail)
              Text(issue.food == nil ? "Find food" : "Choose portion").font(.item).foregroundStyle(Color.accentColor)
            }.padding(.vertical, 10)
          }.row()
        }
        ForEach(review.suggestions) { item in lineRow(item.line) }
        let missing = review.suggestions.filter { !session.isAdded($0.line.food.id) }
        if review.issues.isEmpty && !missing.isEmpty {
          let action = missing.count == review.suggestions.count ? "Add all" : "Add remaining"
          Button("\(action) \(missing.count) · \(missing.map(\.line.nutrients).total().calories.whole) cal") {
            withAnimation(.snappy) {
              for item in missing where !session.isAdded(item.line.food.id) {
                session.add([item.line], key: item.line.food.id)
              }
            }
          }
          .buttonStyle(PrimaryButton()).padding(.vertical, 12).row(.hidden)
        }
      } header: { SectionLabel("Review foods and portions") }
    } else if let part = review.single {
      singleMatches(part)
    }
  }

  @ViewBuilder private func singleMatches(_ part: PhrasePart) -> some View {
    if let restaurant = results.restaurant {
      NavigationLink(value: LogRoute.menu(restaurant)) {
        HStack(spacing: 12) {
          RestaurantMark(name: restaurant.name)
          Text("\(restaurant.name) menu")
          Spacer()
        }.frame(minHeight: 52)
      }.row()
    }
    let known = app.store.searchKnown(part.query)
    let dishes = app.store.dishes.filter { $0.name.localizedStandardContains(query) }
    if !known.isEmpty || !dishes.isEmpty {
      Section {
        ForEach(dishes) { dishRow($0) }
        ForEach(known) { searchRow($0.line, part: part) }
      } header: { SectionLabel("Yours") }
    }
    let seen = Set(known.map(\.id))
    let foods = results.foods.filter { !seen.contains($0.id) }
    if !foods.isEmpty {
      Section { ForEach(foods.prefix(25)) { searchRow(app.store.line(for: $0), part: part) } } header: { SectionLabel("All foods") }
    }
    let local = seen.union(foods.prefix(25).map(\.id))
    let extra = packaged.filter { !local.contains($0.id) }
    Section {
      ForEach(extra) { searchRow(app.store.line(for: $0), part: part) }
      switch packagedState {
      case .loading: ProgressView().frame(maxWidth: .infinity, minHeight: 44).row(.hidden)
      case .failed:
        Text("Packaged products need a connection. Everything above works offline.")
          .font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 12).row(.hidden)
      case .idle: EmptyView()
      }
    } header: { if !extra.isEmpty || packagedState == .loading { SectionLabel("Packaged products") } }
    Button("Create \u{201C}\(query)\u{201D}", systemImage: "square.and.pencil") { creating = true }
      .frame(minHeight: 52).row(.hidden)
  }

  @ViewBuilder private func searchRow(_ line: FoodLine, part: PhrasePart) -> some View {
    if let portion = line.food.portion(for: part) {
      lineRow(FoodLine(food: line.food, portion: portion))
    } else if let unit = part.unit {
      Button { path.append(.food(line)) } label: {
        VStack(alignment: .leading, spacing: 3) {
          Text(line.food.name).font(.item)
          Text("No \(unit) measure. Choose a portion.").font(.detail).foregroundStyle(Color.inkSecondary)
        }.padding(.vertical, 10)
      }.row()
    } else {
      lineRow(line)
    }
  }

  private func lineRow(_ line: FoodLine) -> some View {
    let key = line.food.id
    let added = session.addedLine(key)
    return AddRow(line: added ?? line, isAdded: added != nil) {
      session.toggle([line], key: key)
    } open: {
      path.append(.food(added ?? line))
    }
  }

  private func dishRow(_ dish: Dish) -> some View {
    AddRow(
      title: dish.name, detail: dish.kind == .meal ? "Meal, \(dish.lines.count) foods" : "Recipe, 1 serving",
      calories: dish.logLines.map(\.nutrients).total().calories, isAdded: session.isAdded(dish.id.uuidString),
      emoji: FoodGlyph.emoji(for: dish),
      add: { session.toggle(dish.logLines, key: dish.id.uuidString) },
      open: dish.kind == .recipe ? { path.append(.food(app.store.line(for: dish.asFood))) } : nil)
  }

  private func search() async {
    guard !Task.isCancelled else { return }
    packaged = []
    packagedState = .idle
    searched = ""
    guard !query.isEmpty else { return }
    let asked = query
    let parsed = await app.catalog.review(asked)
    guard !Task.isCancelled, query == asked else { return }
    review = parsed
    guard let part = parsed.single else {
      searched = asked
      return
    }
    let found = await app.catalog.search(part.query)
    guard !Task.isCancelled, query == asked else { return }
    searched = asked
    results = found
    guard found.restaurant == nil, part.query.count >= 3 else { return }
    try? await Task.sleep(for: .milliseconds(450))
    guard !Task.isCancelled, query == asked else { return }
    packagedState = .loading
    do {
      let products = try await app.lookup.search(part.query) { @MainActor partial in
        guard !Task.isCancelled, query == asked else { return }
        packaged = partial
      }
      guard !Task.isCancelled, query == asked else { return }
      packaged = products
      packagedState = .idle
    } catch { if !Task.isCancelled, query == asked { packagedState = .failed } }
  }

  // MARK: Bars

  private var searchBar: some View {
    VStack(spacing: 0) {
      if session.count > 0 {
        HStack {
          Text("\(session.count) added").fontWeight(.medium)
          Text("\(session.calories.whole) cal").font(.number).foregroundStyle(Color.inkSecondary)
          Spacer()
          Button("Done") { dismiss() }.fontWeight(.semibold).frame(minWidth: Metric.tap, minHeight: Metric.tap)
        }
        .font(.subheadline).padding(.horizontal, Metric.gutter)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
      HStack(spacing: 0) {
        TextField("Food, restaurant or a whole meal", text: $text, prompt: Text("Food, restaurant or meal").foregroundStyle(Color.inkSecondary))
          .focused($focused).submitLabel(.search).autocorrectionDisabled()
          .padding(.leading, 16).frame(minHeight: 50)
        if text.isEmpty {
          Button("Scan barcode", systemImage: "barcode.viewfinder") { scanning = true }
            .labelStyle(.iconOnly).font(.title3).frame(width: 52, height: 50)
        } else {
          Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
            .labelStyle(.iconOnly).foregroundStyle(Color.inkSecondary).frame(width: 52, height: 50)
        }
      }
      .background(Color.raised, in: .rect(cornerRadius: 14))
      .padding(.horizontal, 12).padding(.vertical, 8)
    }
    .background(Color.canvas)
    .overlay(alignment: .top) { Color.line.frame(height: 0.5) }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
    ToolbarItem(placement: .principal) {
      if session.isDiary {
        Menu {
          let meals = Meal.first(max(app.mealChoices(on: session.day).count, session.meal.number))
          Picker("Meal", selection: $session.meal) { ForEach(meals) { Text($0.name).tag($0) } }
          Picker("Day", selection: $session.day) {
            ForEach(Set([Day.today, Day.today.adding(-1), session.day]).sorted(by: >)) { Text($0.title).tag($0) }
          }
        } label: {
          HStack(spacing: 5) {
            Text(session.day == .today ? session.meal.name : "\(session.meal.name), \(session.day.title)").font(.headline)
            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.inkSecondary)
          }
          .padding(.horizontal, 8).frame(minHeight: Metric.tap).contentShape(.rect)
        }
        .buttonStyle(.plain)
      } else {
        Text("Add ingredients").font(.headline)
      }
    }
  }
}

/// Tap the row to adjust the amount, or the plus to add it as shown.
struct AddRow: View {
  let title: String
  let detail: String
  let calories: Double
  let isAdded: Bool
  let emoji: String
  let brand: String?
  let add: () -> Void
  let open: (() -> Void)?

  init(title: String, detail: String, calories: Double, isAdded: Bool, emoji: String = "🍽️", brand: String? = nil, add: @escaping () -> Void, open: (() -> Void)?) {
    self.title = title
    self.detail = detail
    self.calories = calories
    self.isAdded = isAdded
    self.emoji = emoji
    self.brand = brand
    self.add = add
    self.open = open
  }

  init(line: FoodLine, isAdded: Bool, add: @escaping () -> Void, open: @escaping () -> Void) {
    self.init(
      title: line.food.name, detail: [line.food.brand, line.portion.text].compactMap(\.self).joined(separator: ", "),
      calories: line.nutrients.calories, isAdded: isAdded, emoji: FoodGlyph.emoji(for: line.food),
      brand: line.food.source == .restaurant ? line.food.brand : nil, add: add, open: open)
  }

  var body: some View {
    HStack(spacing: 4) {
      Button(action: open ?? add) {
        HStack(spacing: 12) {
          FoodRowIcon(emoji: emoji, brand: brand)
          VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.item).lineLimit(2)
            Text(detail).font(.detail).foregroundStyle(Color.inkSecondary).lineLimit(1)
          }
          Spacer(minLength: 4)
          Text(calories.whole).font(.number)
        }
        .padding(.vertical, 8).contentShape(.rect)
      }
      .accessibilityHint(open == nil ? "" : "Change the amount")
      Button(action: add) {
        Image(systemName: isAdded ? "checkmark" : "plus")
          .font(.subheadline.weight(.bold)).contentTransition(.symbolEffect(.replace))
          .foregroundStyle(isAdded ? Color.canvas : .ink)
          .frame(width: 32, height: 32).background(isAdded ? Color.good : .raised, in: .circle)
          .frame(width: 48, height: 52, alignment: .trailing).contentShape(.rect)
      }
      .accessibilityLabel(isAdded ? "Remove \(title)" : "Add \(title)")
    }
    .buttonStyle(.plain)
    .row()
  }
}
