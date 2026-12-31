import Foundation
import NoshCore
import os
import SwiftUI
import UIKit
import UserNotifications

private let reminderLogger = Logger(subsystem: "app.nosh.ios", category: "Reminders")

@Observable final class Reminders {
  struct Slot: Codable, Equatable {
    var isOn: Bool
    var hour: Int
    var minute: Int
  }

  var denied = false
  private let defaults: UserDefaults
  private let isDemo: Bool
  private var slots: [Meal: Slot] = [:]
  private var generations: [Meal: Int] = [:]

  init(defaults: UserDefaults = .standard, isDemo: Bool = false) {
    self.defaults = defaults
    self.isDemo = isDemo
    let usual = [(9, 0), (13, 0), (19, 30), (21, 0), (11, 0), (16, 0), (17, 30), (22, 0)]
    for (meal, time) in zip(Meal.first(Meal.limit), usual) {
      slots[meal] = load(Self.storageKey(meal)) ?? Slot(isOn: false, hour: time.0, minute: time.1)
    }
    if !isDemo { renameOldReminders() }
  }

  /// Turns off reminders for meals the person no longer plans to eat.
  func limit(to count: Int) {
    for meal in Meal.first(Meal.limit) where meal.number > count && isOn(meal) { setOn(meal, false) }
  }

  /// Reminders set before meals had numbers would still say "Lunch". Moves each one to its number once.
  private func renameOldReminders() {
    for (name, meal) in [("breakfast", Meal(1)), ("lunch", Meal(2)), ("dinner", Meal(3))] {
      guard let old = load("reminder.\(name)") else { continue }
      defaults.removeObject(forKey: "reminder.\(name)")
      UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["nosh.reminder.\(name)"])
      save(meal, old)
      if old.isOn { Task { await schedule(meal, slot: old) } }
    }
  }

  func isOn(_ meal: Meal) -> Bool { slots[meal]?.isOn ?? false }

  func time(_ meal: Meal) -> Date {
    let slot = slots[meal] ?? Slot(isOn: false, hour: 12, minute: 0)
    return Calendar.current.date(from: DateComponents(hour: slot.hour, minute: slot.minute)) ?? Date()
  }

  func setOn(_ meal: Meal, _ on: Bool) {
    let gen = (generations[meal] ?? 0) + 1
    generations[meal] = gen
    var slot = slots[meal] ?? Slot(isOn: false, hour: 12, minute: 0)
    if !on {
      slot.isOn = false
      save(meal, slot)
      if !isDemo {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier(meal)])
      }
      return
    }
    if isDemo {
      slot.isOn = true
      save(meal, slot)
      return
    }
    Task {
      let granted = await requestAuthorization()
      guard generations[meal] == gen else { return }
      var latest = slots[meal] ?? slot
      guard granted else {
        denied = true
        latest.isOn = false
        save(meal, latest)
        return
      }
      denied = false
      latest.isOn = true
      save(meal, latest)
      await schedule(meal, slot: latest)
    }
  }

  func setTime(_ meal: Meal, _ date: Date) {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    var slot = slots[meal] ?? Slot(isOn: false, hour: 12, minute: 0)
    slot.hour = c.hour ?? slot.hour
    slot.minute = c.minute ?? slot.minute
    save(meal, slot)
    guard slot.isOn, !isDemo else { return }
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
    content.userInfo = ["url": "nosh://log?meal=\(meal.key)"]

    let components = DateComponents(hour: slot.hour, minute: slot.minute)
    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
    let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    do {
      try await center.add(request)
    } catch {
      reminderLogger.error("Failed to schedule reminder for \(meal.key): \(error)")
      var reverted = slots[meal] ?? slot
      reverted.isOn = false
      save(meal, reverted)
    }
  }

  private func save(_ meal: Meal, _ slot: Slot) {
    slots[meal] = slot
    defaults.set(try? JSONEncoder().encode(slot), forKey: Self.storageKey(meal))
  }

  private func load(_ key: String) -> Slot? {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Slot.self, from: $0) }
  }

  private static func storageKey(_ meal: Meal) -> String { "reminder.\(meal.key)" }
  private static func identifier(_ meal: Meal) -> String { "nosh.reminder.\(meal.key)" }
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
  let reminders: Reminders
  let meals: [Meal]

  var body: some View {
    ForEach(meals) { meal in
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
      .row(reminders.denied || meal != meals.last ? .visible : .hidden)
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
