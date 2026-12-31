import SwiftUI

struct RootView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    @Bindable var app = app
    TabView {
      Tab("Today", systemImage: "fork.knife") { TodayView() }
      Tab("Library", systemImage: "books.vertical") { LibraryView() }
      Tab("Trends", systemImage: "chart.bar") { TrendsView() }
    }
    .tabViewBottomAccessory { LogBar() }
    .overlay(alignment: .bottom) {
      if let undo = app.undo {
        HStack {
          Text(undo.text).lineLimit(1)
          Spacer()
          Button("Undo") {
            withAnimation(.snappy) {
              undo.action()
              app.undo = nil
            }
          }.fontWeight(.semibold)
        }
        .font(.subheadline).foregroundStyle(Color.canvas).tint(Color.canvas)
        .padding(.horizontal, 16).frame(minHeight: 48)
        .background(Color.ink, in: .rect(cornerRadius: 14))
        .padding(.horizontal, Metric.gutter).padding(.bottom, 128)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .sheet(item: $app.request) { LogSheet(request: $0) }
  }
}

/// Always on screen: one tap to type a food, one to photograph it, one to scan.
struct LogBar: View {
  @Environment(AppModel.self) private var app
  var body: some View {
    HStack(spacing: 0) {
      Button { app.startLogging() } label: {
        HStack(spacing: 10) {
          Image(systemName: "plus").fontWeight(.semibold)
          Text("What did you eat?").foregroundStyle(Color.inkSecondary)
          Spacer(minLength: 0)
        }
        .padding(.leading, 18).frame(maxHeight: .infinity).contentShape(.rect)
      }
      .accessibilityLabel("Log food")
      Button { app.startLogging(.photo) } label: {
        Image(systemName: "camera").font(.title3).frame(width: 52).frame(maxHeight: .infinity).contentShape(.rect)
      }
      .accessibilityLabel("Photograph a meal")
      Button { app.startLogging(.scan) } label: {
        Image(systemName: "barcode.viewfinder").font(.title3).frame(width: 56).frame(maxHeight: .infinity).contentShape(.rect)
      }
      .accessibilityLabel("Scan barcode")
    }
    .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }
}
