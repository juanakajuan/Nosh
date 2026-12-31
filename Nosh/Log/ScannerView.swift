import NoshCore
import os
import PhotosUI
import SwiftUI
import Vision
import VisionKit

private let scannerLogger = Logger(subsystem: "app.nosh.ios", category: "Scanner")
var canUseCameraScanner: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

/// Scan, see the food, add it, scan the next one. The camera never closes in between.
struct ScannerView: View {
  enum Phase: Equatable {
    case scanning
    case looking(String)
    case found(FoodLine)
    case missing(String)
    case offline(String)
  }
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  let session: LogSession
  @State private var phase = Phase.scanning
  @State private var typed = ""
  @State private var typing = !canUseCameraScanner
  @State private var creating: String?
  @State private var adjusting: FoodLine?
  @FocusState private var focused: Bool

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.ignoresSafeArea()
      if canUseCameraScanner {
        CameraScanner(mode: .barcode, isActive: phase == .scanning && !typing, onBarcode: look).ignoresSafeArea()
        RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(phase == .scanning ? 0.9 : 0.25), lineWidth: 2)
          .frame(height: 170).padding(.horizontal, 44).frame(maxHeight: .infinity).allowsHitTesting(false)
      } else {
        ContentUnavailableView("No camera here", systemImage: "barcode.viewfinder", description: Text("Type the barcode number instead."))
          .foregroundStyle(.white)
      }
      panel
    }
    .overlay(alignment: .top) {
      HStack {
        Button("Close", systemImage: "xmark") { dismiss() }
        Spacer()
        if session.count > 0 { Text("\(session.count) added").font(.subheadline.weight(.semibold)).foregroundStyle(.white) }
        Spacer()
        Button("Type the number", systemImage: "keyboard") { typing.toggle(); focused = typing }
      }
      .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large).tint(.white).padding(.horizontal, 16)
    }
    .sensoryFeedback(.success, trigger: phase) { if case .found = $1 { true } else { false } }
    .sheet(item: $creating) { code in
      FoodEditor(barcode: code) { food in phase = .found(FoodLine(food: food)) }
    }
    .sheet(item: $adjusting, onDismiss: { phase = .scanning }) { line in
      NavigationStack { FoodDetailView(line: line, purpose: .add(session)) }
    }
  }

  @ViewBuilder private var panel: some View {
    VStack(alignment: .leading, spacing: 14) {
      switch phase {
      case .scanning:
        if typing {
          HStack {
            TextField("Barcode number", text: $typed).keyboardType(.numberPad).font(.figure).focused($focused)
              .padding(.horizontal, 14).frame(minHeight: 52).background(Color.raised, in: .rect(cornerRadius: 12))
            Button("Find") { focused = false; look(typed.filter(\.isNumber)) }.fontWeight(.semibold).disabled(typed.filter(\.isNumber).count < 6)
              .frame(minWidth: 60, minHeight: 52)
          }
        } else {
          Text("Point at a barcode").frame(maxWidth: .infinity).foregroundStyle(Color.inkSecondary)
        }
      case .looking(let code):
        HStack(spacing: 12) { ProgressView(); Text("Looking up \(code)").font(.number) }
      case .found(let line):
        Button { adjusting = line } label: { LineLabel(line: line) }.buttonStyle(.plain)
        MacroLine(nutrients: line.nutrients)
        QuantityField(value: Binding(get: { line.portion.quantity }, set: { var next = line; next.portion.quantity = $0; phase = .found(next) }))
        HStack(spacing: 10) {
          Button("Skip") { reset() }.buttonStyle(ChipButton())
          Button(session.isDiary ? "Add to \(session.meal.name)" : "Add ingredient") {
            session.add([line], key: line.food.id)
            reset()
          }.buttonStyle(PrimaryButton())
        }
      case .missing(let code):
        Text("No database has this barcode").font(.headline)
        Text("Add it once and it will scan from then on.").font(.subheadline).foregroundStyle(Color.inkSecondary)
        Button("Add this food") { creating = code }.buttonStyle(PrimaryButton())
        Button("Scan another") { reset() }.frame(maxWidth: .infinity, minHeight: Metric.tap)
      case .offline(let code):
        Text("Could not reach the food databases").font(.headline)
        Button("Try again") { look(code) }.buttonStyle(PrimaryButton())
        Button("Scan another") { reset() }.frame(maxWidth: .infinity, minHeight: Metric.tap)
      }
    }
    .padding(20).background(Color.canvas, in: .rect(cornerRadius: 24)).padding(.horizontal, 10).padding(.bottom, 8)
    .animation(.snappy, value: phase)
  }

  private func reset() {
    typed = ""
    phase = .scanning
  }

  private func look(_ code: String) {
    phase = .looking(code)
    if let known = app.store.food(barcode: code) {
      phase = .found(app.store.line(for: known))
      return
    }
    Task {
      do {
        let food = try await app.lookup.product(barcode: code)
        guard phase == .looking(code) else { return }
        if let food {
          app.store.cacheScan(food)
          phase = .found(FoodLine(food: food))
        } else { phase = .missing(code) }
      } catch { if phase == .looking(code) { phase = .offline(code) } }
    }
  }
}

extension String: @retroactive Identifiable { public var id: String { self } }
extension FoodLine: @retroactive Identifiable { public var id: Int { hashValue } }

/// Takes one photo of a nutrition label and reads the values from it.
struct LabelScanView: View {
  @Environment(\.dismiss) private var dismiss
  let onRead: (ParsedLabel) -> Void
  @State private var capture = 0
  @State private var reading = false
  @State private var picked: PhotosPickerItem?

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.ignoresSafeArea()
      if canUseCameraScanner {
        CameraScanner(mode: .photo, isActive: !reading, capture: capture, onPhoto: read).ignoresSafeArea()
      } else {
        ContentUnavailableView("No camera here", systemImage: "text.viewfinder", description: Text("Choose a photo of the label."))
          .foregroundStyle(.white)
      }
      VStack(spacing: 14) {
        Text(reading ? "Reading the label" : "Fit the whole nutrition label in view").foregroundStyle(Color.inkSecondary)
        HStack(spacing: 10) {
          PhotosPicker(selection: $picked, matching: .images) { Image(systemName: "photo").frame(width: 52, height: 52) }
            .background(Color.raised, in: .rect(cornerRadius: 14))
            .accessibilityLabel("Choose a photo")
          if canUseCameraScanner {
            Button { reading = true; capture += 1 } label: { if reading { ProgressView().tint(Color.canvas) } else { Text("Read label") } }
              .buttonStyle(PrimaryButton()).disabled(reading)
          }
        }
      }
      .padding(20).background(Color.canvas, in: .rect(cornerRadius: 24)).padding(.horizontal, 10).padding(.bottom, 8)
    }
    .overlay(alignment: .topLeading) {
      Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large).tint(.white).padding(.horizontal, 16)
    }
    .onChange(of: picked) {
      guard let picked else { return }
      reading = true
      Task {
        do {
          let data = try await picked.loadTransferable(type: Data.self)
          read(data.flatMap(UIImage.init))
        } catch {
          scannerLogger.error("Failed to load picked label photo: \(error)")
          read(nil)
        }
      }
    }
  }

  private func read(_ image: UIImage?) {
    Task {
      var lines: [String] = []
      if let data = image?.jpegData(compressionQuality: 0.9) {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
          let found = try await request.perform(on: data)
          lines = LabelRows.join(found.compactMap { item in item.topCandidates(1).first.map { ($0.string, item.boundingBox.cgRect) } })
        } catch {
          scannerLogger.error("Vision text recognition failed: \(error)")
        }
      }
      onRead(LabelParser.parse(lines))
      dismiss()
    }
  }
}

enum LabelRows {
  /// Text recognition returns "Total Fat" and "8g" as separate boxes. Boxes at the same height are one printed row.
  static func join(_ boxes: [(String, CGRect)]) -> [String] {
    var rows: [[(String, CGRect)]] = []
    for box in boxes.sorted(by: { $0.1.midY > $1.1.midY }) {
      if let last = rows.last?.first, abs(last.1.midY - box.1.midY) < min(last.1.height, box.1.height) * 0.5 {
        rows[rows.count - 1].append(box)
      } else { rows.append([box]) }
    }
    return rows.map { $0.sorted { $0.1.minX < $1.1.minX }.map(\.0).joined(separator: " ") }
  }
}

struct CameraScanner: UIViewControllerRepresentable {
  /// `.photo` takes a still on each new `capture` value.
  enum Mode { case barcode, photo }
  let mode: Mode
  let isActive: Bool
  var capture = 0
  var onBarcode: (String) -> Void = { _ in }
  var onPhoto: (UIImage?) -> Void = { _ in }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let types: Set<DataScannerViewController.RecognizedDataType> =
      mode == .barcode ? [.barcode(symbologies: [.ean13, .ean8, .upce, .itf14, .code128])] : [.text()]
    let scanner = DataScannerViewController(
      recognizedDataTypes: types, qualityLevel: mode == .barcode ? .balanced : .accurate,
      isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: false)
    scanner.delegate = context.coordinator
    return scanner
  }

  func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
    context.coordinator.parent = self
    if isActive {
      do {
        try scanner.startScanning()
      } catch {
        scannerLogger.error("Failed to start DataScanner: \(error)")
      }
    } else if mode == .barcode {
      scanner.stopScanning()
    }
    if capture != context.coordinator.captured {
      context.coordinator.captured = capture
      Task {
        do {
          let photo = try await scanner.capturePhoto()
          onPhoto(photo)
        } catch {
          scannerLogger.error("Failed to capture label photo: \(error)")
          onPhoto(nil)
        }
      }
    }
  }

  static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

  final class Coordinator: NSObject, DataScannerViewControllerDelegate {
    var parent: CameraScanner?
    var captured = 0
    func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
      guard let parent, parent.mode == .barcode, parent.isActive else { return }
      for case .barcode(let code) in items {
        if let value = code.payloadStringValue, value.count >= 6, value.allSatisfy(\.isNumber) {
          scanner.stopScanning()
          parent.onBarcode(value)
          return
        }
      }
    }
  }
}
