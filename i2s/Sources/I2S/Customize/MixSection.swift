// Customize, Mix: a theme put together from parts of others, then the effects that some themes bring, each by itself.
import Polymer

struct MixSection: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        var now = themes.theme
        now.style = LookStyle(tokens: store.tokens, layout: store.layout, settings: settings.data)
        let light = now.isLight
        let sources = AppTheme.presets.map { $0.lit(light) } + themes.saved
        return VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Mix", id: "mix", help: "Take any part from any theme. Save the result under Themes.")
            ForEach(LookPart.allCases, id: \.self) { part in
                let offered = sources.enumerated().filter { !part.inStyle || $0.element.style != nil }
                // Themes share parts: the one in use is named first when it is among those that match.
                let same = offered.filter { part.matches($0.element, now) }
                let shown = (same.first { $0.element.name == now.name } ?? same.first)?.offset ?? -1
                ui.prop(part.title) {
                    MenuField(ui: ui, id: "mix-\(part.rawValue)-menu") {
                        Text(shown < 0 ? "Custom" : sources[shown].name).font(ui.text)
                            .foregroundStyle(shown < 0 ? ui.theme.colors.textMuted : ui.theme.colors.textPrimary)
                    } menu: {
                        OptionList(ui: ui, options: offered.map { ($0.offset, $0.element.name) }, selected: shown, id: "mix-\(part.rawValue)") {
                            themes.take(part, from: sources[$0])
                        }
                    }
                }
                .help(part.help)
            }
            OptionGroup(settings: settings, ui: ui, group: .effects)
        }
    }
}
