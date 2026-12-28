// Customize, Animations: how the window moves, with a small working sample of the ones that are
// hard to picture. The choices are settings (Theme/Motion.swift), so undo and themes carry them.
import Polymer

struct AnimationsSection: View {
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        let d = settings.data, s = AppSettingsData()
        let moving = d.motion != .off
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Motion", id: "motion", help: "Reduced replaces movement with fades. The system's own Reduce Motion setting does the same.",
                            reset: ui.when(d.motion != s.motion || d.motionSpeed != s.motionSpeed) {
                                settings.data.motion = s.motion; settings.data.motionSpeed = s.motionSpeed
                            })
            segments("Amount", MotionLevel.allCases, \.label, d.motion, id: "motion") { settings.data.motion = $0 }
            if moving {
                ui.propSlider("Speed", d.motionSpeed, 0.5...2, step: 0.05, text: ui.percent(d.motionSpeed), id: "motion-speed",
                              { settings.data.motionSpeed = ($0 * 20).rounded() / 20 }, ended: {})
            }
            ui.sheetSection("Pages and covers", id: "motion-pages", reset: ui.when(d.pageMotion != s.pageMotion || d.coverFade != s.coverFade) {
                settings.data.pageMotion = s.pageMotion; settings.data.coverFade = s.coverFade
            })
            segments("Pages", PageMotion.allCases, \.label, d.pageMotion, id: "page-motion") { settings.data.pageMotion = $0 }
            ui.propSlider("Cover fade", d.coverFade, 0...3, step: 0.1, text: Format.decimal(d.coverFade, places: 1) + " s", id: "cover-fade",
                          { settings.data.coverFade = ($0 * 10).rounded() / 10 }, ended: {})
            ui.sheetSection("Controls", id: "motion-controls", reset: ui.when(d.hoverMotion != s.hoverMotion || d.pressMotion != s.pressMotion) {
                settings.data.hoverMotion = s.hoverMotion; settings.data.pressMotion = s.pressMotion
            })
            segments("Hover", HoverMotion.allCases, \.label, d.hoverMotion, id: "hover-motion") { settings.data.hoverMotion = $0 }
            segments("Press", PressMotion.allCases, \.label, d.pressMotion, id: "press-motion") { settings.data.pressMotion = $0 }
            ui.sheetSection("Lyrics", id: "motion-lyrics",
                            reset: ui.when(LyricsMotion(d) != LyricsMotion(s) || d.lyricsFollow != s.lyricsFollow) {
                                settings.data.lyricsHighlight = s.lyricsHighlight; settings.data.lyricsHover = s.lyricsHover
                                settings.data.lyricsFade = s.lyricsFade; settings.data.lyricsFollow = s.lyricsFollow
                            })
            ui.tiles {
                ForEach(LyricsHighlight.allCases, id: \.self) { h in
                    PictureTile(ui: ui, title: h.label, on: d.lyricsHighlight == h, id: "lyrics-highlight-\(h.rawValue)", height: 52,
                                action: { settings.data.lyricsHighlight = h }) {
                        LyricsPicture(highlight: h, fade: d.lyricsFade, colors: ui.theme.colors)
                    }
                }
            }
            segments("Hover", LyricsHover.allCases, \.label, d.lyricsHover, id: "lyrics-hover") { settings.data.lyricsHover = $0 }
            segments("Follow", LyricsFollow.allCases, \.label, d.lyricsFollow, id: "lyrics-follow") { settings.data.lyricsFollow = $0 }
            ui.propSlider("Fade others", d.lyricsFade, 0...1, step: 0.05, text: ui.percent(d.lyricsFade), id: "lyrics-fade",
                          { settings.data.lyricsFade = ($0 * 20).rounded() / 20 }, ended: {})
        }
    }

    private func segments<T: Hashable>(_ name: String, _ all: [T], _ label: (T) -> String, _ selected: T, id: String,
                                       _ set: @escaping @MainActor (T) -> Void) -> some View {
        ui.prop(name) {
            IconSegments(ui: ui, all.map { ($0, label($0), label($0)) }, selected: selected, isText: true, id: id, set)
        }
    }
}

/// Three lines of a song, the middle one being sung, drawn as `highlight` draws it.
struct LyricsPicture: View, Equatable {
    let highlight: LyricsHighlight
    let fade: Double
    let colors: ThemeColors

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            line(44).opacity(1 - 0.6 * fade)
            HStack(spacing: 3) {
                line(18, highlight == .accent ? colors.accent : colors.textPrimary)
                line(14, highlight == .accent ? colors.accent : colors.textPrimary)
                line(16, highlight == .accent ? colors.accent : highlight == .words ? colors.textMuted : colors.textPrimary)
            }
            .padding(horizontal: 5, vertical: 5)
            .box(colors.textPrimary.opacity(highlight == .card ? 0.14 : 0))
            .padding(EdgeInsets(top: 0, leading: highlight == .step ? 6 : 0, bottom: 0, trailing: 0))
            line(50).opacity(1 - 0.5 * fade)
        }
        .padding(horizontal: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func line(_ width: Double, _ color: Color? = nil) -> some View {
        (color ?? colors.textSecondary).frame(width: width, height: 2.5)
            .padding(EdgeInsets(top: 0, leading: color == nil ? 5 : 0, bottom: 0, trailing: 0))
    }
}
