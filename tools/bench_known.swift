// From the repo root, compile this same driver against either revision:
// swiftc -O -whole-module-optimization -swift-version 6 NoshCore/Sources/NoshCore/{Nutrients,Diary,Food,SearchText,Store}.swift tools/bench_known.swift -o /tmp/known
// for n in 100 10000 50000; do /tmp/known "$n"; done
// On macOS, repeat with taskpolicy -b /tmp/known 10000 for background QoS.
import Foundation
import SwiftData

@main @MainActor struct BenchKnown {
  static func seed(_ url: URL, count: Int) throws {
    let schema = Schema([EntryRecord.self, FoodRecord.self, DishRecord.self])
    let config = ModelConfiguration("Nosh", schema: schema, url: url, cloudKitDatabase: .none)
    let context = ModelContext(try ModelContainer(for: schema, configurations: config))
    let names = ["Café crème chicken soup", "Brown rice with roasted peppers", "Whole wheat toast",
                 "Blueberry Greek yogurt", "Green beans and garlic"]
    for i in 0..<count {
      let food = Food(id: "f\(i)", source: .custom, name: "\(names[i % names.count]) \(i)",
                      brand: "Brand \(i % 177)", base: .zero, servings: [])
      let record = FoodRecord(food)
      record.useCount = 1 + i % 15
      record.lastUsed = Date(timeIntervalSince1970: Double(i))
      context.insert(record)
      if i % 1000 == 999 { try context.save() }
    }
    try context.save()
  }

  static func residentMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
      }
    }
    precondition(result == KERN_SUCCESS)
    return Double(info.resident_size) / 1_048_576
  }

  static func main() throws {
    let count = Int(CommandLine.arguments[1])!
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "known.store")
    try autoreleasepool { try seed(url, count: count) }
    let start = DispatchTime.now().uptimeNanoseconds
    let store = try Store(url: url)
    print(count, "open ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    let before = residentMB()
    func measure(_ query: String, runs: Int = 11) {
      var times = [Double]()
      var checksum = 0
      for _ in 0..<runs {
        let start = DispatchTime.now().uptimeNanoseconds
        let hits = store.searchKnown(query)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        checksum += hits.reduce(0) { $0 + $1.useCount }
      }
      print(query, "median ms", times.sorted()[runs / 2], "checksum", checksum)
    }
    measure("c", runs: 1)
    measure("nomatch", runs: 1)
    print("RSS MiB before/after full scan", before, residentMB())
    for query in ["chi", "roast pe", "nomatch", "b"] { measure(query) }
    store.toggleFavorite(store.known("f0")!.food)
    measure("nomatch", runs: 1)
  }
}
