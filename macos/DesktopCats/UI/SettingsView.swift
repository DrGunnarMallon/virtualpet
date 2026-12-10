import SwiftUI
import UniformTypeIdentifiers

/// Connects the settings window to the app: reads the live settings and applies every change right away.
final class SettingsModel: ObservableObject {
    unowned let app: CatApp
    /// The cat whose mixes the sliders show (its key).
    @Published var mixCat = ""
    private var observer: NSObjectProtocol?
    private var saveWork: DispatchWorkItem?

    init(app: CatApp) {
        self.app = app
        observer = NotificationCenter.default.addObserver(forName: .catsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    deinit { if let o = observer { NotificationCenter.default.removeObserver(o) } }

    var s: Settings { app.s }
    var kinds: [CatKind] { app.kinds }

    /// Keeps the chosen cat if it is still around, otherwise picks one that is on screen.
    func refresh() {
        if !kinds.contains(where: { $0.key == mixCat }) {
            mixCat = kinds.first(where: { app.isOut($0) })?.key ?? kinds.first?.key ?? ""
        }
        objectWillChange.send()
    }

    /// Saves a moment after the last change (sliders send many changes while dragging).
    func edited() {
        objectWillChange.send()
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveWork = nil; self?.app.settingsEdited() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func flush() {
        if let w = saveWork { w.cancel(); saveWork = nil; app.settingsEdited() }
    }

    /// Saves a toggle or picker change now.
    func changed() {
        objectWillChange.send()
        app.settingsEdited()
    }

    // ---- mixes ----
    private var mix: Settings.CatMix? { mixCat.isEmpty ? nil : s.mixFor(mixCat) }

    func values(_ solo: Bool) -> [Double] {
        guard let m = mix else { return solo ? Mix.soloDefaults : Mix.duoDefaults }
        return solo ? m.solo : m.duo
    }

    /// The slider sets this share; the others make room in proportion.
    func set(_ solo: Bool, _ i: Int, _ v: Double) {
        guard let m = mix else { return }
        if solo { Mix.set(&m.solo, i, v) } else { Mix.set(&m.duo, i, v) }
        edited()
    }

    func reset(_ solo: Bool) {
        guard let m = mix else { return }
        if solo { m.solo = Mix.soloDefaults } else { m.duo = Mix.duoDefaults }
        edited()
    }

    /// Gives every cat (and cats added later) the shown mix.
    func useForAll(_ solo: Bool) {
        guard let from = mix else { return }
        var targets = [s.newCatMix]
        for k in kinds { targets.append(s.mixFor(k.key)) }
        for m in targets where m !== from {
            if solo { m.solo = from.solo } else { m.duo = from.duo }
        }
        edited()
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                MixTab(model: model, solo: true)
                    .tabItem { Text("Activities") }
                MixTab(model: model, solo: false)
                    .tabItem { Text("Interactions") }
                GeneralTab(model: model)
                    .tabItem { Text("Cats & App") }
            }
            .padding([.top, .horizontal], 16)
            HStack {
                Text("Changes apply right away.").foregroundStyle(.secondary)
                Spacer()
                Button("Close") { model.app.closeSettings() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 620, height: 700)
    }
}

/// A column of linked sliders whose percentages always add up to 100.
private struct MixTab: View {
    @ObservedObject var model: SettingsModel
    let solo: Bool

    private var items: [Mix.Item] { solo ? Mix.solo : Mix.duo }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(solo
                     ? "How often a cat chooses each activity when it decides what to do next. Each cat has its own mix. The shares always add up to 100%: move one slider and the others make room in proportion. Cats still follow their moods, so a tired cat naps a bit more and an idle mouse makes them sleepy."
                     : "When this cat starts an interaction with another cat, which kind it picks. The shares always add up to 100%. How often it meets up with others at all is \"Time with other cats\" on the Activities tab. Only kinds the two cats have interaction sheets for are used.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Picker("Cat:", selection: $model.mixCat) {
                        ForEach(model.kinds, id: \.key) { k in Text(k.name).tag(k.key) }
                    }
                    .frame(width: 240)
                    Button("Use for All Cats") { model.useForAll(solo) }
                        .help(solo ? "Give every cat (and cats you add later) this activity mix."
                                   : "Give every cat (and cats you add later) this interaction mix.")
                }

                let values = model.values(solo)
                let shown = Mix.rounded(values)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(items.indices, id: \.self) { i in
                        GridRow {
                            let (name, hint, on) = label(i)
                            Text(name)
                                .foregroundStyle(on ? .primary : .secondary)
                                .frame(width: 180, alignment: .leading)
                                .help(hint)
                            Slider(value: Binding(get: { values[i] },
                                                  set: { model.set(solo, i, $0.rounded()) }),
                                   in: 0...100)
                                .help(hint)
                            Text("\(shown[i])%")
                                .font(.body.bold().monospacedDigit())
                                .foregroundStyle(Color(red: 120 / 255, green: 90 / 255, blue: 150 / 255))
                                .frame(width: 48, alignment: .trailing)
                        }
                    }
                }
                Button("Reset to Defaults") { model.reset(solo) }
                    .padding(.top, 4)
            }
            .padding(16)
        }
    }

    /// Marks activities that are switched off elsewhere (climbing, cursor chasing).
    private func label(_ i: Int) -> (String, String, Bool) {
        let it = items[i]
        if solo && i == Mix.climb && !model.s.climbWindows {
            return (it.name + " (off)", "Climbing on windows is switched off (Cats & App tab).", false)
        }
        if solo && i == Mix.chase && !model.s.chaseMouse {
            return (it.name + " (off)", "Chasing the cursor is switched off (Cats & App tab).", false)
        }
        return (it.name, it.hint, true)
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    @State private var dropping = false

    var body: some View {
        let app = model.app
        let s = model.s
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("Cats on screen") {
                    VStack(alignment: .leading, spacing: 8) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 6) {
                            ForEach(model.kinds, id: \.key) { k in
                                let on = app.isOut(k)
                                Toggle(k.name, isOn: Binding(get: { app.isOut(k) }, set: { app.setCatOut(k, $0) }))
                                    .disabled(on && app.catsOut == 1)
                            }
                        }
                        HStack {
                            Button("Add Cats…") { app.chooseSheets() }
                            Button("Open Cats Folder…") { app.openFolder() }
                        }
                        Text("Drop sprite sheets here or add them with the button. The file name becomes the cat's name; \"Name + Name\" files are two-cat interaction sheets.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !app.problems.isEmpty {
                            Text("Couldn't use: " + app.problems.joined(separator: "; "))
                                .foregroundStyle(Color(red: 180 / 255, green: 80 / 255, blue: 80 / 255))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: dropping ? 2 : 0))
                .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                    for p in providers {
                        _ = p.loadObject(ofClass: URL.self) { url, _ in
                            if let url = url { DispatchQueue.main.async { app.importSheets([url]) } }
                        }
                    }
                    return true
                }

                GroupBox("Size and energy") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Size", selection: Binding(get: { s.sizeIndex }, set: { app.setSize($0) })) {
                            ForEach(Settings.sizeNames.indices, id: \.self) { i in Text(Settings.sizeNames[i]).tag(i) }
                        }
                        .frame(width: 260)
                        Picker("Energy level", selection: Binding(get: { s.activityIndex }, set: { app.setEnergy($0) })) {
                            ForEach(Settings.activityNames.indices, id: \.self) { i in Text(Settings.activityNames[i]).tag(i) }
                        }
                        .frame(width: 260)
                        Text("Energy speeds everything up or slows it down. Each cat also has its own temperament.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                GroupBox("Options") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Chase the mouse cursor", isOn: Binding(get: { s.chaseMouse }, set: { s.chaseMouse = $0; model.changed() }))
                        Toggle("Climb on windows", isOn: Binding(get: { s.climbWindows }, set: { s.climbWindows = $0; model.changed() }))
                        Toggle("Speech bubbles and hearts", isOn: Binding(get: { s.showBubbles }, set: { s.showBubbles = $0; model.changed() }))
                        Toggle("Hide during full-screen apps (games, videos)", isOn: Binding(get: { s.hideInFullscreen }, set: { s.hideInFullscreen = $0; model.changed() }))
                        Toggle("Open at login", isOn: Binding(get: { Settings.startAtLogin }, set: { Settings.startAtLogin = $0; model.changed() }))
                        Button(app.hidden ? "Show the Cats Now" : "Hide the Cats for 15 Minutes") {
                            if app.hidden { app.showNow() } else { app.hideForAWhile() }
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
            }
            .padding(16)
        }
    }
}
