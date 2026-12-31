import NoshCore
import SwiftUI
import UniformTypeIdentifiers

private nonisolated struct BackupFile: FileDocument {
  static let readableContentTypes: [UTType] = [.json]
  let data: Data

  init(data: Data) { self.data = data }

  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw DiaryBackup.Failure.invalid }
    self.data = data
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct DiaryBackupRows: View {
  let store: Store
  @State private var document: BackupFile?
  @State private var exporting = false
  @State private var importing = false
  @State private var busy = false
  @State private var pending: DiaryBackup?
  @State private var message: String?

  var body: some View {
    Group {
      Button("Back up diary to Files") {
        busy = true
        Task {
          defer { busy = false }
          do {
            document = BackupFile(data: try await store.diaryBackup())
            exporting = true
          } catch { report(error, fallback: "Couldn’t prepare the backup. Try again.") }
        }
      }.frame(minHeight: 48).row()
      .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                    defaultFilename: "Nosh diary \(Day.today.key)") { result in
        document = nil
        if case .failure(let error) = result { report(error, fallback: "Couldn’t save the backup.") }
      }
      .onChange(of: exporting) { if !exporting { document = nil } }

      Button("Restore diary from Files") { importing = true }.frame(minHeight: 48).row()
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
          busy = true
          Task {
            defer { busy = false }
            do { pending = try await Self.read(result.get()) }
            catch { report(error, fallback: "Choose a valid Nosh diary backup. Your diary hasn’t changed.") }
          }
        }
        .confirmationDialog("Restore diary?", isPresented: shown($pending), titleVisibility: .visible,
                            presenting: pending) { backup in
          Button("Restore missing entries") {
            do {
              let added = try store.importDiary(backup)
              message = "Entries added: \(added). Already in your diary: \(backup.count - added)."
            } catch { message = "Couldn’t save the entries. Your diary hasn’t changed." }
          }
          Button("Cancel", role: .cancel) {}
        } message: { backup in
          Text("This backup contains \(backup.count) entries. Nosh skips entries already in your diary and keeps your edits.")
        }
      Text(busy ? "Preparing diary…" : "Backups contain diary entries only. Anyone with the file can read them.")
        .font(.detail).foregroundStyle(Color.inkSecondary).padding(.vertical, 10).row(.hidden)
        .alert("Diary backup", isPresented: shown($message)) {
          Button("OK") {}
        } message: { Text(message ?? "") }
    }.disabled(busy)
  }

  private func shown<T>(_ item: Binding<T?>) -> Binding<Bool> {
    Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
  }

  private func report(_ error: Error, fallback: String) {
    if (error as? CocoaError)?.code == .userCancelled { return }
    switch error {
    case DiaryBackup.Failure.tooLarge: message = "Backups are limited to 64 MB."
    case DiaryBackup.Failure.unsupported: message = "This version of Nosh can’t read that backup."
    default: message = fallback
    }
  }

  @concurrent private static func read(_ url: URL) async throws -> DiaryBackup {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    return try DiaryBackup(data: file.read(upToCount: DiaryBackup.byteLimit + 1) ?? Data())
  }
}
