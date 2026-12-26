import AppKit
import PadCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    /// Held here so switching the edited layout keeps the tab.
    @State var tab = "General"
    /// Taller for rendering to a file, to show all of a tab.
    var height: CGFloat = 500

    static func window(_ model: SettingsModel) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        window.title = "Padlark Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    var body: some View {
        VStack {
            Picker("Editing layout", selection: $model.editing) {
                Text("Global").tag(String?.none)
                ForEach(model.settings.apps) { Text($0.name).tag(Optional($0.bundleID)) }
            }
            TabView(selection: $tab) {
                general.tabItem { Text("General") }.tag("General")
                activation.tabItem { Text("Activation") }.tag("Activation")
                sliders.tabItem { Text("Sliders") }.tag("Sliders")
                ButtonsView(model: model).tabItem { Text("Buttons") }.tag("Buttons")
                ShapesView(model: model).tabItem { Text("Shapes") }.tag("Shapes")
                indicator.tabItem { Text("Indicator") }.tag("Indicator")
                island.tabItem { Text("Island") }.tag("Island")
                LayoutsView(model: model).tabItem { Text("Layouts") }.tag("Layouts")
            }
            // Rows keep no state from the layout edited before.
            .id(model.editing)
        }
        .padding()
        .frame(width: 560, height: height)
    }

    private var island: some View {
        // Scrolls: there are more switches than fit.
        Form { IslandSettings(settings: $model.settings) }.formStyle(.grouped)
    }

    private var indicator: some View {
        Form {
            Picker("Show", selection: $model.settings.indicator) {
                Text("What was just done").tag(IndicatorMode.indicator)
                Text("The full pad while held").tag(IndicatorMode.fullPad)
                Text("Nothing").tag(IndicatorMode.none)
            }
            Picker("Where", selection: $model.settings.indicatorPosition) {
                Text("Bottom of the screen").tag(IndicatorPosition.bottom)
                Text("Beside the pointer").tag(IndicatorPosition.pointer)
            }
            .disabled(model.settings.indicator == .none)
        }
    }

    private var general: some View {
        Form {
            Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
            if model.loginStatus == .requiresApproval {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let problem = model.problem { Text(problem).foregroundStyle(.red) }
        }
    }

    /// Each modifier is off, left, right or either; the chosen ones must be held together.
    private var activation: some View {
        Form {
            ForEach(ActivationKey.Kind.allCases, id: \.self) { kind in
                Picker(kind == .fn ? "fn" : kind.rawValue.capitalized, selection: side(of: kind)) {
                    // The last chosen key cannot be turned off.
                    if model.settings.activation.keys.map(\.kind) != [kind] {
                        Text("Off").tag(ActivationKey.Side?.none)
                    }
                    if kind == .fn {
                        Text("On").tag(Optional(ActivationKey.Side.either))
                    } else {
                        ForEach(ActivationKey.Side.allCases, id: \.self) {
                            Text($0.rawValue.capitalized).tag(Optional($0))
                        }
                    }
                }
            }
            Text("Hold \(model.settings.activation.title) for pad mode. At least one key stays on.")
                .foregroundStyle(.secondary)
            Text("For fn, set System Settings > Keyboard > \u{201C}Press 🌐 key to\u{201D} to \u{201C}Do Nothing\u{201D}.")
                .foregroundStyle(.secondary)
        }
    }

    private func side(of kind: ActivationKey.Kind) -> Binding<ActivationKey.Side?> {
        Binding {
            model.settings.activation.keys.first { $0.kind == kind }?.side
        } set: { side in
            var keys = model.settings.activation.keys.filter { $0.kind != kind }
            if let side { keys.insert(ActivationKey(kind, side)) }
            if !keys.isEmpty { model.settings.activation = ActivationKeys(keys) }
        }
    }

    private var sliders: some View {
        Form {
            ForEach(Edge.allCases, id: \.self) { edge in
                Picker("\(edge.rawValue.capitalized) edge", selection: $model.layout.sliders[edge].function) {
                    ForEach(SliderFunction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Slider(value: $model.layout.sliders[edge].sensitivity, in: EdgeSlider.sensitivityRange) {
                    Text("Sensitivity")
                }
                .disabled(model.layout.sliders[edge].function == .off)
            }
            Slider(value: $model.settings.edgeWidth, in: SliderEngine.edgeWidthRange) {
                Text("Edge width (all layouts)")
            }
            Picker("Buttons (all layouts)", selection: $model.settings.buttonPosition) {
                Text("Bottom of the trackpad").tag(ButtonPosition.bottom)
                Text("Top of the trackpad").tag(ButtonPosition.top)
            }
            Slider(value: $model.settings.rowHeight, in: SliderEngine.rowHeightRange) {
                Text("Button row height (all layouts)")
            }
            Toggle("Haptic tick per step", isOn: $model.settings.haptics)
        }
    }
}
