import Foundation
import NoshCore
import SwiftUI
import UIKit
import UserNotifications

@Observable final class Reminders {
  struct Slot: Codable, Equatable {
    var isOn: Bool
    var hour: Int
    var minute: Int
  }

  static let meals: [Meal] = [.breakfast, .lunch, .dinner]

  var denied = false
  private let defaults: UserDefaults
  private var slots: [Meal: Slot]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    slots = [
      .breakfast: Self.load(.breakfast, defaults: defaults, fallback: Slot(isOn: false, hour: 9, minute: 0)),
      .lunch: Self.load(.lunch, defaults: defaults, fallback: Slot(isOn: false, hour: 13, minute: 0)),
      .dinner: Self.load(.dinner, defaults: defaults, fallback: Slot(isOn: false, hour: 19, minute: 30)),
    ]
  }

  func isOn(_ meal: Meal) -> Bool { slots[meal]?.isOn ?? false }

  func time(_ meal: Meal) -> Date {
    let slot = slots[meal] ?? Slot(isOn: false, hour: 12, minute: 0)
    return Calendar.current.date(from: DateComponents(hour: slot.hour, minute: slot.minute)) ?? Date()
  }

  func setOn(_ meal: Meal, _ on: Bool) {
    var slot = slots[meal] ?? Slot(isOn: false, hour: 12, minute: 0)
    if !on {
      slot.isOn = false
      save(meal, slot)
      UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier(meal)])
      return
    }
    Task {
      let granted = await requestAuthorization()
      guard granted else {
        denied = true
        slot.isOn = false
        save(meal, slot)
        return
      }
      denied = false
      slot.isOn = true
      save(meal, slot)
      await schedule(meal, slot: slot)
    }
  }

  func setTime(_ meal: Meal, _ date: Date) {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    var slot = slots[meal] ?? Slot(isOn: false, hour: 12, minute: 0)
    slot.hour = c.hour ?? slot.hour
    slot.minute = c.minute ?? slot.minute
    save(meal, slot)
    guard slot.isOn else { return }
    Task { await schedule(meal, slot: slot) }
  }

  private func requestAuthorization() async -> Bool {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    switch settings.authorizationStatus {
    case .authorized, .provisional, .ephemeral:
      return true
    case .denied:
      return false
    case .notDetermined:
      return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    @unknown default:
      return false
    }
  }

  private func schedule(_ meal: Meal, slot: Slot) async {
    let center = UNUserNotificationCenter.current()
    let id = Self.identifier(meal)
    center.removePendingNotificationRequests(withIdentifiers: [id])

    let content = UNMutableNotificationContent()
    content.title = meal.name
    content.body = "What did you eat? Log it in a few seconds."
    content.sound = .default
    content.userInfo = ["url": "nosh://log?meal=\(meal.rawValue)"]

    let components = DateComponents(hour: slot.hour, minute: slot.minute)
    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
    let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    try? await center.add(request)
  }

  private func save(_ meal: Meal, _ slot: Slot) {
    slots[meal] = slot
    defaults.set(try? JSONEncoder().encode(slot), forKey: Self.storageKey(meal))
  }

  private static func load(_ meal: Meal, defaults: UserDefaults, fallback: Slot) -> Slot {
    defaults.data(forKey: storageKey(meal))
      .flatMap { try? JSONDecoder().decode(Slot.self, from: $0) } ?? fallback
  }

  private static func storageKey(_ meal: Meal) -> String { "reminder.\(meal.rawValue)" }
  private static func identifier(_ meal: Meal) -> String { "nosh.reminder.\(meal.rawValue)" }
}

final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    guard let raw = response.notification.request.content.userInfo["url"] as? String,
      let url = URL(string: raw)
    else { return }
    await MainActor.run { UIApplication.shared.open(url) }
  }
}

struct ReminderRows: View {
  @Bindable var reminders: Reminders

  var body: some View {
    ForEach(Reminders.meals) { meal in
      HStack(spacing: 12) {
        Toggle(meal.name, isOn: Binding(
          get: { reminders.isOn(meal) },
          set: { reminders.setOn(meal, $0) }))
        if reminders.isOn(meal) {
          DatePicker(
            "\(meal.name) time",
            selection: Binding(
              get: { reminders.time(meal) },
              set: { reminders.setTime(meal, $0) }),
            displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.compact)
        }
      }
      .frame(minHeight: 44)
      .row(reminders.denied || meal != Reminders.meals.last ? .visible : .hidden)
    }

    if reminders.denied {
      HStack(spacing: 12) {
        Text("Notifications are off in Settings.")
          .font(.footnote)
          .foregroundStyle(Color.inkSecondary)
        Spacer()
        Button("Open Settings") {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
        }
        .font(.footnote.weight(.medium))
      }
      .frame(minHeight: 44)
      .row(.hidden)
    }
  }
}
