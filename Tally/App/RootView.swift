import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case today, plan, expenditure, coach
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .today: "house.fill"
        case .plan: "target"
        case .expenditure: "flame.fill"
        case .coach: "sparkles"
        }
    }
}

/// The app: four tabs in a floating bar, and a + that adds food from anywhere.
struct RootView: View {
    @State private var tab = AppTab.today
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var addingTo: Meal?
    /// Weigh-ins and food the Plan and Expenditure tabs share.
    @State private var bodyData = BodyData()
    /// Counts requests for the week, so Plan scrolls to it.
    @State private var weekRequests = 0
    /// What Add Food opens to: set by the widgets and controls (search, scanner).
    @State private var addStart = AddFoodView.Start.browse
    /// Words Add Food opens searching for (from Siri).
    @State private var addQuery = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        // Every tab stays alive so switching keeps its scroll position and state.
        ZStack {
            ForEach(AppTab.allCases) { t in
                screen(t)
                    .opacity(tab == t ? 1 : 0)
                    .allowsHitTesting(tab == t)
                    .accessibilityHidden(tab != t)
            }
        }
        .overlay(alignment: .bottom) {
            TabBar(tab: $tab) { addingTo = Meal.current() }
        }
        .background(Theme.background)
        // The widgets open tally://today and tally://week; the controls and Quick log's buttons use OpenTallyIntent.
        .onOpenURL { url in
            if let screen = url.host().flatMap(TallyScreen.init(rawValue:)) { open(screen) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppRoute.notification)) { _ in
            if let route = AppRoute.take() { open(route.screen, meal: route.meal, query: route.query) }
        }
        .onChange(of: phase, initial: true) { _, new in
            if new == .active, let route = AppRoute.take() { open(route.screen, meal: route.meal, query: route.query) }
        }
        .sheet(item: $addingTo, onDismiss: { addStart = .browse; addQuery = "" }) { meal in
            Group {
                AddFoodView(day: day, meal: meal, start: addStart, query: addQuery)
            }
            .presentationBackground(Theme.background)
        }
    }

    @ViewBuilder private func screen(_ t: AppTab) -> some View {
        switch t {
        case .today:
            TodayView(day: $day, addingTo: $addingTo)
        case .plan:
            PlanView(bodyData: bodyData, weekRequests: weekRequests) { picked in
                day = picked
                tab = .today
            }
        case .expenditure:
            ExpenditureView(bodyData: bodyData)
        case .coach:
            ComingSoonView(tab: .coach, text: "Tips and check-ins based on what you log.")
        }
    }

    /// Goes to a screen a widget or control asked for, on today.
    private func open(_ screen: TallyScreen, meal: Meal? = nil, query: String? = nil) {
        withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) }
        switch screen {
        case .today:
            tab = .today
        case .week:
            tab = .plan
            weekRequests += 1
        case .plan:
            tab = .plan
        case .expenditure:
            tab = .expenditure
        case .addFood, .search, .scan:
            // Already adding food: leave it as it is rather than reopening the sheet.
            guard addingTo == nil else { return }
            tab = .today
            addStart = screen == .scan ? .scan : screen == .search ? .search : .browse
            addQuery = query ?? ""
            addingTo = meal ?? Meal.current()
        }
    }
}

/// The floating capsule of tabs, with the round + beside it.
private struct TabBar: View {
    @Binding var tab: AppTab
    var add: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(AppTab.allCases) { t in
                    Button {
                        tab = t
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: t.icon).font(.system(size: 18, weight: .semibold))
                            Text(t.title).font(.caption2.weight(.medium))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(tab == t ? Color.white : Color(white: 0.55))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if tab == t { Capsule().fill(Theme.raised) }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                    .accessibilityIdentifier("tab.\(t.rawValue)")
                }
            }
            .padding(5)
            .background(Color(white: 0.1).opacity(0.94), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))

            Button(action: add) {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 60, height: 60)
                    .background(.white, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add food")
            .accessibilityIdentifier("addFood")
        }
        .sensoryFeedback(.selection, trigger: tab)
        .shadow(color: .black.opacity(0.7), radius: 14, y: 4)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(alignment: .bottom) {
            // Fades the content out under the bar.
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Room under a tab's scrolling content for the floating tab bar. Put it inside the tab's NavigationStack:
    /// a List there doesn't see insets added outside it.
    func tabBarSpace() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 76) }
    }
}

/// A tab that isn't built yet.
private struct ComingSoonView: View {
    let tab: AppTab
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: tab.icon)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Color(white: 0.4))
            Text(tab.title).font(.title2.bold())
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("Coming soon")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.card, in: Capsule())
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
