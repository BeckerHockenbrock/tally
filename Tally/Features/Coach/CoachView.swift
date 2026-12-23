import PhotosUI
import SwiftData
import SwiftUI

/// The Coach tab: say what you ate and where, check what it found, and add it.
struct CoachView: View {
    /// Every tab stays alive, so this says when the coach is the one on screen.
    var isShown: Bool
    /// Goes back to the tab before the coach, which fills the screen.
    var back: () -> Void
    /// Opens the barcode scanner.
    var scan: () -> Void
    /// Opens Add Food searching for these words.
    var search: (String, Meal?) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var model = CoachModel()
    @State private var speech = SpeechInput()
    @State private var text = ""
    @State private var editing: Editing?
    /// Waiting to be sent, with any words about it.
    @State private var photo: CGImage?
    @State private var picked: PhotosPickerItem?
    @State private var isPicking = false
    @State private var isTaking = false
    @State private var photoFailed = false
    /// The food being given another name.
    @State private var renaming: Editing?
    @State private var newName = ""
    @FocusState private var focused: Bool

    /// The food whose amount is being changed.
    private struct Editing: Identifiable {
        var message: UUID
        var item: CoachModel.Lookup.Item
        var id: UUID { item.id }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(model.messages) { message in
                        row(message).id(message.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .overlay { if model.messages.isEmpty { mark } }
            // New answers scroll all the way into view, above the field.
            .onChange(of: model.isThinking) {
                guard let last = model.messages.last?.id else { return }
                Task {
                    // Once the answer has its size, and the keyboard is gone.
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.snappy) { scroll.scrollTo(last, anchor: .bottom) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", systemImage: "chevron.left") { leave(back) }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("coach.back")
                }
                if !model.messages.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear") { withAnimation(.snappy) { model.clear() } }
                            .accessibilityIdentifier("coach.clear")
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                input
            }
            }
        }
        .onChange(of: isShown, initial: true) { _, shown in
            if shown {
                Whereabouts.mayAsk = true
                MealReading.prewarm()
                // Ready to type, unless there's an answer to look at.
                if model.messages.isEmpty { focused = true }
            } else {
                focused = false
                speech.stop()
            }
        }
        .onChange(of: phase) { _, new in
            if new == .background { speech.stop() }
            // Siri can run with Tally closed, where the location question can't be shown.
            Whereabouts.mayAsk = isShown && new == .active
        }
        .alert("Can't listen", isPresented: Binding(get: { speech.problem != nil }, set: { if !$0 { speech.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(speech.problem ?? "")
        }
        // The next sentence gets a warm model too.
        .onChange(of: model.isThinking) { _, thinking in if !thinking { MealReading.prewarm() } }
        // Typing takes over from talking.
        .onChange(of: focused) { _, typing in if typing { speech.stop() } }
        .photosPicker(isPresented: $isPicking, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { await attach(data) } else { photoFailed = true }
            }
        }
        .fullScreenCover(isPresented: $isTaking) {
            MealCamera { data in
                isTaking = false
                if let data { Task { await attach(data) } }
            }
            .ignoresSafeArea()
        }
        .alert("Couldn't open that photo", isPresented: $photoFailed) { Button("OK", role: .cancel) {} }
        .alert("What is it?", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Hash browns", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Change") {
                guard let edit = renaming else { return }
                let name = newName
                Task { await model.rename(edit.item, to: name, in: edit.message, context: context) }
            }
        } message: {
            Text(renaming.map { "Instead of \($0.item.food.name)" } ?? "")
        }
        .sheet(item: $editing) { edit in
            NavigationStack {
                FoodDetailView(sourceID: edit.item.food.food.summary.sourceID,
                               mode: .adjust { quantity, portion in
                                   model.setAmount(quantity, portion, item: edit.item.id, in: edit.message)
                               },
                               initialQuantity: edit.item.food.quantity,
                               initialUnit: edit.item.food.portion.label) { editing = nil }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = nil } }
                    }
            }
            .presentationBackground(Theme.background)
        }
    }

    // MARK: Pieces

    /// The coach's mark, faint behind an empty conversation.
    private var mark: some View {
        Image(systemName: AppTab.coach.icon)
            .font(.system(size: 120, weight: .regular))
            .foregroundStyle(Color(white: 0.07))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    /// Laid out like the Siri app: + for other ways to add, the field, and the microphone, which is Send once
    /// there's something typed.
    private var input: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let photo { attached(photo) }
            fields
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// The photo waiting to be sent.
    private func attached(_ photo: CGImage) -> some View {
        Image(decorative: photo, scale: 1).resizable().scaledToFill()
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel("Photo of your meal")
            .overlay(alignment: .topTrailing) {
                Button { withAnimation(.snappy) { self.photo = nil } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Remove photo")
                .offset(x: 10, y: -10)
            }
            .padding(.leading, 55)
    }

    private var fields: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .bottom, spacing: 11) {
                Menu {
                    if PhotoReading.isAvailable {
                        if MealCamera.isAvailable {
                            Button("Take photo", systemImage: "camera") { attachFrom { isTaking = true } }
                        }
                        Button("Choose photo", systemImage: "photo") { attachFrom { isPicking = true } }
                    }
                    Button("Scan barcode", systemImage: "barcode.viewfinder") { leave { scan() } }
                    Button("Search foods", systemImage: "magnifyingglass") { leave { search("", nil) } }
                } label: {
                    circle("plus")
                }
                .accessibilityLabel("Add another way")
                .accessibilityIdentifier("coach.more")

                TextField(speech.isListening ? "Listening" : photo != nil ? "Where from? (optional)" : "What did you eat?", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .submitLabel(.return)
                    .onSubmit { send(text) }
                    .tint(.white)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 11)
                    .frame(minHeight: Self.control)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Self.control / 2))
                    .accessibilityIdentifier("coach.input")

                Button(action: trailing) {
                    circle(speech.isListening ? "stop.fill" : hasText ? "arrow.up" : "microphone.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .disabled(hasText && !speech.isListening && !canSend)
                .accessibilityLabel(speech.isListening ? "Stop listening" : hasText ? "Send" : "Speak")
                .accessibilityIdentifier("coach.send")
            }
        }
    }

    /// Puts the keyboard and microphone away, then opens the camera or the photo library.
    private func attachFrom(_ open: () -> Void) {
        focused = false
        speech.stop()
        open()
    }

    private func attach(_ data: Data) async {
        let image = await Task.detached { PhotoReading.image(from: data) }.value
        guard let image else {
            photoFailed = true
            return
        }
        withAnimation(.snappy) { photo = image }
    }

    private static let control: CGFloat = 44

    private func circle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: Self.control, height: Self.control)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
    }

    private func trailing() {
        if speech.isListening {
            speech.stop()
        } else if hasText {
            send(text)
        } else {
            focused = false
            Task { await speech.start(heard: { text = $0 }, finished: { send(text) }) }
        }
    }

    /// Puts the keyboard and microphone away before going somewhere else.
    private func leave(_ go: () -> Void) {
        focused = false
        speech.stop()
        go()
    }

    /// Something to send: words, a photo or both.
    private var hasText: Bool { photo != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSend: Bool {
        !model.isThinking && hasText
    }

    private func send(_ words: String) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        // Still answering: keep what's typed.
        guard !words.isEmpty || photo != nil, !model.isThinking else {
            text = words
            return
        }
        text = ""
        focused = false
        withAnimation(.snappy) {
            if let photo {
                self.photo = nil
                model.send(photo, words, context: context)
            } else {
                model.send(words, context: context)
            }
        }
    }

    private func said(_ words: String) -> some View {
        Text(words)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
    }

    private func progress(_ what: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(what).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private func row(_ message: CoachModel.Message) -> some View {
        switch message.content {
        case .said(let words): said(words)
        case .photo(let photo, let words):
            VStack(alignment: .trailing, spacing: 8) {
                Image(decorative: photo, scale: 1).resizable().scaledToFill()
                    .frame(width: 200, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityElement()
                    .accessibilityLabel("Photo of your meal")
                if !words.isEmpty { said(words) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .looking: progress("Looking at your photo")
        case .thinking(let place):
            progress(place.map { "Looking up \($0)" } ?? "Looking it up")
        case .found(let lookup):
            LookupCard(lookup: lookup,
                       setMeal: { meal in model.update(message.id) { $0.meal = meal } },
                       edit: { editing = Editing(message: message.id, item: $0) },
                       resize: { item, size in model.setSize(size, item: item.id, in: message.id) },
                       rename: { item in
                           newName = ""
                           renaming = Editing(message: message.id, item: item)
                       },
                       addSeen: { name in Task { await model.addSeen(name, in: message.id, context: context) } },
                       swap: { item, food in
                           Task { await model.swap(item, to: food, in: message.id, context: context) }
                       },
                       remove: { item in
                           withAnimation(.snappy) { model.update(message.id) { $0.items.removeAll { $0.id == item.id } } }
                       },
                       search: { search($0, lookup.meal) },
                       add: { withAnimation(.snappy) { model.add(message.id, actions: DiaryActions(context: context)) } },
                       undo: { withAnimation(.snappy) { model.undo(message.id, actions: DiaryActions(context: context)) } })
        case .asking(let question):
            Text(question).font(.subheadline).padding(.vertical, 6)
        case .notFound(let query, _):
            VStack(alignment: .leading, spacing: 12) {
                Text("I couldn't find \(query).").font(.subheadline)
                Button("Search foods") { search(query, nil) }.buttonStyle(.pill)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

/// What was found: each food with its amount, the total, and Add.
private struct LookupCard: View {
    let lookup: CoachModel.Lookup
    var setMeal: (Meal) -> Void
    var edit: (CoachModel.Lookup.Item) -> Void
    var resize: (CoachModel.Lookup.Item, CoachModel.Size) -> Void
    var rename: (CoachModel.Lookup.Item) -> Void
    var addSeen: (String) -> Void
    var swap: (CoachModel.Lookup.Item, FoodSummary) -> Void
    var remove: (CoachModel.Lookup.Item) -> Void
    var search: (String) -> Void
    var add: () -> Void
    var undo: () -> Void

    private var isLogged: Bool { lookup.logged != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(lookup.items) { item in
                VStack(alignment: .leading, spacing: 12) {
                    if let photo = item.food.photo { DishPhoto(photo: photo) }
                    food(item)
                    if let sizing = item.sizing, !isLogged, !lookup.isReplaced {
                        SizePicker(food: item.food.name, size: sizing.size) { resize(item, $0) }
                    }
                    if case .estimated(let source) = item.food.origin { 
                        SourceButton(title: source.menu == nil ? "Estimate · not found on a menu" : "Estimate", note: source.note(for: item.food.name),
                                     address: source.address, link: source.link, linkTitle: source.menu == nil ? "Open website" : "Open menu")
                    }
                }
            }

            if !lookup.alsoSeen.isEmpty, !isLogged, !lookup.isReplaced {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Also in the photo?").font(.footnote).foregroundStyle(.secondary)
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(lookup.alsoSeen, id: \.self) { name in
                                Button { addSeen(name) } label: {
                                    Label(name.prefix(1).uppercased() + name.dropFirst(), systemImage: "plus")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12).frame(minHeight: 36)
                                        .background(Theme.raised, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }

            // One line for the whole meal, however many foods came from the guide.
            if let source = published { SourceButton(title: "Restaurant's own numbers", note: "From \(source.restaurant)'s nutrition guide.",
                                                     address: source.address, link: source.link, linkTitle: "Open nutrition guide") }

            ForEach(lookup.missing, id: \.self) { name in
                HStack {
                    Text("I couldn't find \(name).").font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if !isLogged { Button("Search") { search(name) }.font(.subheadline.weight(.semibold)) }
                }
            }
            ForEach(lookup.notes, id: \.self) { note in
                Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if lookup.isPhoto, !isLogged, !lookup.isReplaced, !lookup.items.isEmpty {
                Text("Photos can't show amounts, and names can be wrong. Tap a size for each, or ⋯ to fix a food.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if !lookup.items.isEmpty {
                Divider().overlay(Theme.hairline)
                total
                if !lookup.isReplaced || isLogged { actions }
            }
        }
        .tint(.white)
        .card()
        .opacity(lookup.isReplaced ? 0.45 : 1)
        .sensoryFeedback(.success, trigger: isLogged) { _, new in new }
    }

    private var published: PublishedSource? {
        for item in lookup.items { if case .published(let source) = item.food.origin { return source } }
        return nil
    }

    private func food(_ item: CoachModel.Lookup.Item) -> some View {
        let f = item.food
        let summary = f.food.summary
        return HStack(spacing: 12) {
            Button { edit(item) } label: {
                HStack(spacing: 12) {
                    FoodIconView(key: summary.icon, brand: summary.brand, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(f.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                            if summary.verified { VerifiedBadge(size: .caption) }
                        }
                        Text(subtitle(f))
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Nutrition.labelKcal(f.kcal).kcalText).font(.subheadline.weight(.medium))
                        if case .estimated(let source) = f.origin {
                            let range = source.estimate.range
                            Text("\((range.lowerBound * f.quantity).kcalText)–\((range.upperBound * f.quantity).kcalText)")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("Probably \((range.lowerBound * f.quantity).kcalText) to \((range.upperBound * f.quantity).kcalText)")
                        }
                    }
                    .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLogged || lookup.isReplaced || item.isChanging)
            .opacity(item.isChanging ? 0.5 : 1)
            .accessibilityHint("Changes the amount")

            if item.isChanging {
                ProgressView().controlSize(.small).frame(width: 32, height: 40)
            } else if !isLogged, !lookup.isReplaced {
                Menu {
                    if lookup.isPhoto {
                        Button("It's something else", systemImage: "pencil") { rename(item) }
                    }
                    if !f.alternatives.isEmpty {
                        Section("Did you mean") {
                            ForEach(f.alternatives, id: \.sourceID) { other in
                                Button { swap(item, other) } label: {
                                    Text(other.name)
                                    Text(other.subtitle)
                                }
                            }
                        }
                    }
                    Button("Search foods", systemImage: "magnifyingglass") { search(f.said?.name ?? f.name) }
                    Button("Remove", systemImage: "trash", role: .destructive) { remove(item) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Change \(f.name)")
            }
        }
    }

    /// "1 serving" says nothing about an estimated dish, so it's left out until the amount changes.
    private func subtitle(_ f: ResolvedFood) -> String {
        if f.quantity == 1, f.portion.label == CustomFood.defaultServing {
            switch f.origin {
            case .estimated, .published: return f.food.summary.brand ?? ""
            default: break
            }
        }
        return [f.food.summary.brand, f.amount].compactMap { $0 }.joined(separator: " · ")
    }

    private var total: some View {
        let n = lookup.nutrition
        return HStack(alignment: .firstTextBaseline) {
            Text("\(Nutrition.labelKcal(lookup.kcal).kcalText)").font(.title3.bold()).monospacedDigit()
            Text("kcal").font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            macro("P", n.protein, Theme.protein)
            macro("C", n.carbs, Theme.carbs)
            macro("F", n.fat, Theme.fat)
        }
        .contentTransition(.numericText())
    }

    private func macro(_ name: String, _ grams: Double, _ color: Color) -> some View {
        Text("\(name) \(Int(grams.rounded()))g")
            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(color)
    }

    @ViewBuilder private var actions: some View {
        if let logged = lookup.logged {
            HStack {
                Label("Added to \(logged.meal.title)", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                Button("Undo", action: undo)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("coach.undo")
            }
        } else {
            HStack(spacing: 10) {
                Menu {
                    ForEach(Meal.allCases) { meal in
                        Button(meal.title, systemImage: meal.icon) { setMeal(meal) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(lookup.meal.title)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.raised, in: Capsule())
                }
                .accessibilityIdentifier("coach.meal")
                Button(action: add) { Text(lookup.items.contains(where: \.needsSize) ? "Pick sizes" : "Add").frame(maxWidth: .infinity) }
                    .buttonStyle(.primary)
                    .disabled(!lookup.isReady)
                    .accessibilityIdentifier("coach.add")
            }
        }
    }
}

/// How much there was, next to a usual serving.
private struct SizePicker: View {
    let food: String
    let size: CoachModel.Size?
    var pick: (CoachModel.Size) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CoachModel.Size.allCases) { option in
                let isOn = option == size
                Button { withAnimation(.snappy) { pick(option) } } label: {
                    Text(option.label)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(isOn ? .black : .white)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(isOn ? Color.white : Theme.raised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.spoken) of \(food)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("coach.size.\(option)")
            }
        }
        .sensoryFeedback(.selection, trigger: size)
    }
}

/// The restaurant's own photo, across the card.
private struct DishPhoto: View {
    let photo: CGImage

    var body: some View {
        Color.clear
            .frame(height: 150)
            .overlay { Image(decorative: photo, scale: 1).resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Says what kind of numbers these are; tapping it shows where the numbers come from, the address and the menu.
private struct SourceButton: View {
    let title: String
    let note: String
    let address: String?
    let link: URL?
    let linkTitle: String
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 5) {
                Text(title)
                Image(systemName: "info.circle")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows where the numbers come from")
        .accessibilityIdentifier("coach.estimate")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(note).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if let address {
                    Label(address, systemImage: "mappin").font(.subheadline).foregroundStyle(.secondary)
                }
                if let link {
                    Link(destination: link) {
                        Label(linkTitle, systemImage: "arrow.up.right")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .tint(.white)
            .padding(16)
            .frame(width: 300, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }
}
