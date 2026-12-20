import SwiftData
import SwiftUI
import UserNotifications

/// Notifications, opened from Goals: meal reminders, the evening wrap-up, nudges, and the Plan's weigh-ins and check-ins.
struct NotificationSettingsView: View {
    @AppStorage(NotificationSettings.key) private var stored = Stored<NotificationSettings>()
    @AppStorage(BodyPlan.key) private var plan = Stored<BodyPlan>()
    @Environment(\.scenePhase) private var phase
    @Query private var recent: [LogEntry]
    @State private var status: UNAuthorizationStatus?

    init() {
        let start = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .distantPast
        _recent = Query(filter: #Predicate<LogEntry> { $0.date >= start })
    }

    var body: some View {
        Form {
            permission

            Section {
                Toggle("Meal reminders", isOn: setting(\.mealsOn))
                    .accessibilityIdentifier("notifications.meals")
                if settings.mealsOn {
                    Toggle(isOn: setting(\.usualTimes)) {
                        Text("At my usual times")
                        Text("Learned from when you log each meal")
                    }
                    .accessibilityIdentifier("notifications.usualTimes")
                    ForEach(Meal.allCases) { meal in mealRow(meal) }
                }
            } header: {
                Text("Meals")
            } footer: {
                Text("Only sent while the meal is still empty. Logging it cancels the reminder. Buttons log your usual saved meal or copy yesterday's.")
            }

            Section {
                timeToggle("Evening wrap-up", detail: "Calories and protein left", on: \.wrapUpOn, time: \.wrapUp,
                           id: "wrapUp")
                timeToggle("Protein nudge", detail: "When you're under half your protein", on: \.proteinOn,
                           time: \.protein, id: "protein")
                timeToggle("Missed day", detail: "Once, the morning after a day with nothing logged",
                           on: \.missedDayOn, time: \.missedDay, id: "missedDay")
            } header: {
                Text("Your day")
            }

            if plan.value != nil {
                Section {
                    timeToggle("Weigh-in reminder", detail: "Skipped once you've weighed in", on: \.weighInOn,
                               time: \.weighIn, id: "weighIn")
                    if settings.weighInOn { weekdays }
                    timeToggle("Weekly check-in", detail: "When new targets are ready", on: \.checkInOn,
                               time: \.checkIn, id: "checkIn")
                } header: {
                    Text("Plan")
                }
            }

            Section {
                Toggle(isOn: setting(\.packOn)) {
                    Text("New grocery database")
                    Text("Once, when newer grocery brands are out")
                }
                .accessibilityIdentifier("notifications.pack")
            } footer: {
                Text("Learned times never fall between 9:30 PM and 7 AM. Times you set yourself are always used.")
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phase) { status = await NotificationRefresh.status() }
    }

    // MARK: Permission

    @ViewBuilder private var permission: some View {
        switch status {
        case .notDetermined:
            Section {
                Button("Turn on notifications") { Task { await ask() } }
                    .accessibilityIdentifier("notifications.allow")
            } footer: {
                Text("Tally only sends the reminders you leave on below. Nothing is sent from a server.")
            }
        case .denied:
            Section {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } footer: {
                Text("Notifications are off for Tally. Turn them on in Settings to get these reminders.")
            }
        default:
            EmptyView()
        }
    }

    private func ask() async {
        await NotificationRefresh.requestPermission()
        status = await NotificationRefresh.status()
        stored = Stored(settings)  // re-plans now that it's allowed
    }

    // MARK: Rows

    private func mealRow(_ meal: Meal) -> some View {
        let reminder = settings.meal(meal)
        let learned = settings.usualTimes ? usualTimes[meal] : nil
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(meal.title, isOn: Binding(get: { reminder.on }, set: { on in
                update { $0.setMeal(meal, .init(on: on, time: reminder.time)) }
            }))
            .accessibilityIdentifier("notifications.meal.\(meal.rawValue)")
            if reminder.on {
                if let learned {
                    Text(NotificationPlanner.isQuiet(learned)
                         ? "Usually logged late, so no reminder"
                         : "Around \(learned.date().formatted(date: .omitted, time: .shortened)), if still empty")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    DatePicker("Time", selection: Binding(get: { reminder.time.date() }, set: { date in
                        update { $0.setMeal(meal, .init(on: true, time: .init(date))) }
                    }), displayedComponents: .hourAndMinute)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func timeToggle(_ title: String, detail: String, on: WritableKeyPath<NotificationSettings, Bool>,
                            time: WritableKeyPath<NotificationSettings, NotificationSettings.Time>,
                            id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: setting(on)) {
                Text(title)
                Text(detail)
            }
            .accessibilityIdentifier("notifications.\(id)")
            if settings[keyPath: on] {
                DatePicker("Time", selection: Binding(get: { settings[keyPath: time].date() }, set: { date in
                    update { $0[keyPath: time] = .init(date) }
                }), displayedComponents: .hourAndMinute)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    /// S M T W T F S, in the calendar's week order.
    private var weekdays: some View {
        let cal = Calendar.current
        let symbols = cal.veryShortWeekdaySymbols
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 6) {
            ForEach(order, id: \.self) { day in
                let on = settings.weighInDays.contains(day)
                Button {
                    update { s in
                        if on, s.weighInDays.count > 1 { s.weighInDays.remove(day) } else { s.weighInDays.insert(day) }
                    }
                } label: {
                    Text(symbols[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(on ? Theme.background : Palette.gray)
                        .background(on ? Palette.white : Theme.track, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(cal.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Settings

    private var settings: NotificationSettings { stored.value ?? NotificationSettings() }

    private var usualTimes: [Meal: NotificationSettings.Time] {
        NotificationPlanner.usualTimes(
            NotificationPlanner.firstLogTimes(recent.map { ($0.date, $0.meal) }, calendar: .current), calendar: .current)
    }

    private func setting(_ key: WritableKeyPath<NotificationSettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: key] }, set: { on in update { $0[keyPath: key] = on } })
    }

    /// Saves a change; turning something on asks for permission the first time.
    private func update(_ change: (inout NotificationSettings) -> Void) {
        var s = settings
        change(&s)
        stored = Stored(s)
        if status == .notDetermined, s.anyOn { Task { await ask() } }
    }
}
