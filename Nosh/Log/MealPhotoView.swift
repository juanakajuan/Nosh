import NoshCore
import PhotosUI
import SwiftUI

/// Photograph a meal, then tap the estimate that looks right.
struct MealPhotoView: View {
  enum Phase: Equatable {
    case aiming
    case estimating
    case choosing(MealEstimate)
    case noFood
    case failed(MealEstimateError)
  }
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  let session: LogSession
  /// Opened straight from outside the log sheet, so logging closes all of it.
  let closesLog: Bool
  @State private var phase = Phase.aiming
  @State private var image: UIImage?
  @State private var name = ""
  @State private var capture = 0
  @State private var capturing = false
  @State private var picked: PhotosPickerItem?
  @State private var work: Task<Void, Never>?
  @State private var keyDraft = ""
  @State private var panelHeight: CGFloat?
  private struct Selection {
    let title: String
    let option: MealEstimate.Option
  }
  @State private var editing: Selection?
  @State private var logged = false

  private var needsKey: Bool { app.geminiKey.isEmpty }

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.ignoresSafeArea()
      if let image {
        // The whole photo stays above the panel, to judge the estimates against.
        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.bottom, (panelHeight ?? 0) + 16)
          .ignoresSafeArea(.keyboard)
          .accessibilityHidden(true)
      } else if !needsKey {
        if canUseCameraScanner {
          CameraScanner(mode: .photo, isActive: phase == .aiming, capture: capture, onPhoto: captured).ignoresSafeArea()
        } else {
          ContentUnavailableView("No camera here", systemImage: "camera", description: Text("Choose a photo of the meal."))
            .foregroundStyle(.white)
        }
      }
      // As tall as its content, and scrolls when the screen or keyboard leaves less than that.
      ScrollView {
        panel.padding(20).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: panelHeight)
      .background(Color.canvas).clipShape(.rect(cornerRadius: 24))
      .padding(.horizontal, 10).padding(.top, 60).padding(.bottom, 8)
      .animation(.snappy, value: phase)
    }
    .overlay(alignment: .topLeading) {
      Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large).tint(.white).padding(.horizontal, 16)
    }
    .onChange(of: picked) { load() }
    .onDisappear { work?.cancel() }
  }

  @ViewBuilder private var panel: some View {
    VStack(alignment: .leading, spacing: 14) {
      if needsKey {
        Text("Add a Gemini key to use photos").font(.headline)
        Text("It is used only for photo estimates and stays in this phone's Keychain.").font(.subheadline).foregroundStyle(Color.inkSecondary)
        Link("Get a key", destination: URL(string: "https://aistudio.google.com/apikey")!)
          .fontWeight(.semibold).frame(minHeight: Metric.tap)
        keyEntry {}
      } else {
        switch phase {
        case .aiming: aiming
        case .estimating:
          HStack(spacing: 12) { ProgressView(); Text("Estimating") }.frame(maxWidth: .infinity, minHeight: 52)
        case .choosing(let estimate):
          if let editing {
            EstimateEditor(title: editing.title, option: editing.option, cancel: { self.editing = nil }, add: log)
          } else {
            choices(estimate)
          }
        case .noFood:
          Text("No food in this photo").font(.headline)
          retakeButton
        case .failed(let error): failure(error)
        }
      }
    }
  }

  @ViewBuilder private var aiming: some View {
    Text("Get the whole plate in view").foregroundStyle(Color.inkSecondary).frame(maxWidth: .infinity)
    HStack(spacing: 10) {
      PhotosPicker(selection: $picked, matching: .images) { Image(systemName: "photo").frame(width: 52, height: 52) }
        .background(Color.raised, in: .rect(cornerRadius: 14))
        .accessibilityLabel("Choose a photo")
      if canUseCameraScanner {
        Button { capturing = true; capture += 1 } label: {
          if capturing { ProgressView().tint(Color.canvas) } else { Text("Estimate macros") }
        }
        .buttonStyle(PrimaryButton()).disabled(capturing)
      }
    }
  }

  @ViewBuilder private func choices(_ estimate: MealEstimate) -> some View {
    TextField("Name", text: $name).font(.headline).submitLabel(.done)
      .padding(.horizontal, 14).frame(minHeight: 48).background(Color.raised, in: .rect(cornerRadius: Metric.radius))
      .accessibilityLabel("Name")
    VStack(spacing: 0) {
      row("Low", estimate.low)
      Color.line.frame(height: 0.5)
      row("Likely", estimate.likely)
      Color.line.frame(height: 0.5)
      row("High", estimate.high)
    }
    Text("Estimates from a photo can be well off. Pick the one that looks right.")
      .font(.detail).foregroundStyle(Color.inkSecondary)
    retakeButton
  }

  private func row(_ title: String, _ option: MealEstimate.Option) -> some View {
    let n = option.nutrients
    return HStack(spacing: 8) {
      Button { log(n) } label: {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.item)
            Text(option.assumption).font(.detail).foregroundStyle(Color.inkSecondary).lineLimit(2)
            MacroLine(nutrients: n)
          }
          Spacer(minLength: 8)
          Text(n.calories.whole).font(.number)
        }
        .padding(.vertical, 10).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        "\(title) estimate, \(n.calories.whole) calories, with "
          + Macro.allCases.map { "\($0.grams(in: n).whole) grams of \($0.name.lowercased())" }.formatted(.list(type: .and))
          + ". \(option.assumption)")
      .accessibilityHint("Logs it")
      Button { editing = Selection(title: title, option: option) } label: {
        Image(systemName: "pencil").frame(width: Metric.tap, height: Metric.tap)
          .background(Color.raised, in: .circle)
      }
      .accessibilityLabel("Edit \(title) estimate")
    }
  }

  @ViewBuilder private func failure(_ error: MealEstimateError) -> some View {
    Text(headline(error)).font(.headline)
    if error == .badKey {
      keyEntry(then: retry)
    } else if image != nil {
      Button("Try again", action: retry).buttonStyle(PrimaryButton())
    }
    retakeButton
  }

  private func headline(_ error: MealEstimateError) -> String {
    switch error {
    case .badKey: "Google did not accept this key"
    case .limitReached: "Your Gemini limit or credit is used up"
    case .busy: "Gemini is busy right now"
    case .offline: "Could not reach Google"
    case .unreadable: "Could not read an estimate from this photo"
    }
  }

  @ViewBuilder private func keyEntry(then done: @escaping () -> Void) -> some View {
    GeminiKeyField(key: $keyDraft)
      .padding(.horizontal, 14).frame(minHeight: 52).background(Color.raised, in: .rect(cornerRadius: Metric.radius))
    Button("Save") {
      app.geminiKey = keyDraft
      keyDraft = ""
      done()
    }
    .buttonStyle(PrimaryButton()).disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  private var retakeButton: some View {
    Button("Retake", action: retake).frame(maxWidth: .infinity, minHeight: Metric.tap)
  }

  private func load() {
    guard let picked else { return }
    capturing = false
    phase = .estimating
    work?.cancel()
    work = Task {
      let data = try? await picked.loadTransferable(type: Data.self)
      guard !Task.isCancelled else { return }
      if let photo = data.flatMap(UIImage.init) { estimate(photo) } else { phase = .failed(.unreadable) }
    }
  }

  private func captured(_ photo: UIImage?) {
    // A chosen photo or a retake can get here first.
    guard capturing else { return }
    capturing = false
    if let photo { estimate(photo) }
  }

  private func retry() {
    if let image { estimate(image) } else { retake() }
  }

  private func estimate(_ photo: UIImage) {
    image = photo
    phase = .estimating
    let estimator = app.estimator
    work?.cancel()
    work = Task {
      do {
        let found = try await estimator.estimate(jpeg: Self.jpeg(photo))
        guard !Task.isCancelled else { return }
        if let found {
          name = found.name
          phase = .choosing(found)
        } else { phase = .noFood }
      } catch {
        if !Task.isCancelled { phase = .failed(error as? MealEstimateError ?? .unreadable) }
      }
    }
  }

  private func retake() {
    work?.cancel()
    image = nil
    picked = nil
    capture = 0
    capturing = false
    phase = .aiming
  }

  private func log(_ nutrients: Nutrients) {
    // A second tap while the screen is leaving must not log the meal twice.
    guard !logged else { return }
    logged = true
    let food = Food.photo(name: name, nutrients: nutrients)
    let line = FoodLine(food: food)
    withAnimation(.snappy) { session.add([line], key: food.id) }
    if closesLog {
      app.request = nil
      app.offerUndo("Added \(food.name)") { session.toggle([line], key: food.id) }
    } else {
      dismiss()
    }
  }

  /// At most 1536 pixels on the long side, turned upright.
  private static func jpeg(_ photo: UIImage) -> Data {
    let pixels = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
    let ratio = min(1, 1536 / max(pixels.width, pixels.height, 1))
    let size = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
      photo.draw(in: CGRect(origin: .zero, size: size))
    }
  }
}

/// The key entry used here and in Settings.
struct GeminiKeyField: View {
  @Binding var key: String
  var body: some View {
    SecureField("Gemini API key", text: $key).autocorrectionDisabled().textInputAutocapitalization(.never).font(.number)
  }
}

private struct EstimateEditor: View {
  let title: String
  let assumption: String
  let cancel: () -> Void
  let add: (Nutrients) -> Void
  @State private var draft: MealEstimateDraft

  init(title: String, option: MealEstimate.Option, cancel: @escaping () -> Void, add: @escaping (Nutrients) -> Void) {
    self.title = title
    assumption = option.assumption
    self.cancel = cancel
    self.add = add
    _draft = State(initialValue: MealEstimateDraft(option))
  }

  var body: some View {
    HStack {
      Text("\(title) estimate").font(.headline)
      Spacer()
      Button("Cancel", action: cancel).frame(minHeight: Metric.tap)
    }
    Text(assumption).font(.detail).foregroundStyle(Color.inkSecondary)
    VStack(spacing: 0) {
      field("Calories", "kcal", $draft.calories)
      field("Protein", "g", $draft.protein)
      field("Carbs", "g", $draft.carbs)
      field("Fat", "g", $draft.fat)
    }
    Button("Add") {
      if let nutrients = draft.nutrients { add(nutrients) }
    }
    .buttonStyle(PrimaryButton()).disabled(draft.nutrients == nil)
  }

  private func field(_ label: String, _ unit: String, _ value: Binding<String>) -> some View {
    HStack {
      Text(label)
      TextField("0", text: value).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        .font(.number).accessibilityLabel("\(label), \(unit)")
      Text(unit).font(.detail).foregroundStyle(Color.inkSecondary).frame(width: 32, alignment: .leading)
    }
    .frame(minHeight: Metric.tap)
  }
}
