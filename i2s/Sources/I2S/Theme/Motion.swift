import Polymer

// How the app moves (Customize, Animations): the choices, and the one place views read the
// animations made from them. Speeds and "off" reach every animation through Polymer's
// `Animation.motionSpeed`; reduced motion through `accessibilityReduceMotion`.

/// How much moves at all.
enum MotionLevel: String, Codable, CaseIterable, Sendable {
    /// Everything as designed.
    case full
    /// Fades only: nothing slides or glides.
    case reduced
    /// Every change shows at once.
    case off

    var label: String { rawValue.capitalizedFirst }
}

/// How fast controls answer the pointer.
enum HoverMotion: String, Codable, CaseIterable, Sendable {
    case instant, quick, soft
    var label: String { rawValue.capitalizedFirst }
    var duration: Double { switch self { case .instant: 0; case .quick: 0.12; case .soft: 0.28 } }
}

/// What a button does while it is pressed.
enum PressMotion: String, Codable, CaseIterable, Sendable {
    case none, soft, strong
    var label: String { rawValue.capitalizedFirst }
    /// How far a pill sinks, in points, and what is left of an icon.
    var sink: Double { switch self { case .none: 0; case .soft: 1; case .strong: 2 } }
    var dim: Double { switch self { case .none: 1; case .soft: 0.7; case .strong: 0.4 } }
}

/// How a page comes in. A slide only answers Back and Forward, which have a direction.
enum PageMotion: String, Codable, CaseIterable, Sendable {
    case slide, rise, fade, none
    var label: String { rawValue.capitalizedFirst }

    /// `move`: 1 forward, -1 back, 0 a new place.
    func transition(move: Double) -> AnyTransition {
        let settle = Animation.spring(response: 0.42, dampingFraction: 0.84)
        let fade = AnyTransition.opacity.animation(.easeOut(duration: 0.24))
        switch self {
        case .none: return .identity
        case .slide:
            guard move != 0 else { return .identity }
            return .asymmetric(insertion: AnyTransition.offset(x: move * 44).animation(settle).combined(with: fade), removal: .identity)
        case .rise: return .asymmetric(insertion: AnyTransition.offset(y: 14).animation(settle).combined(with: fade), removal: .identity)
        case .fade: return .asymmetric(insertion: fade, removal: .identity)
        }
    }
}

/// How the line being sung stands out. None of them changes the text's size, so nothing reflows.
enum LyricsHighlight: String, Codable, CaseIterable, Sendable {
    /// Full strength while the lines around it fade back.
    case spotlight
    /// It steps in from the others.
    case step
    /// On a soft card.
    case card
    /// In the accent.
    case accent
    /// Lit word by word as it is sung.
    case words

    var label: String { self == .words ? "Word by word" : rawValue.capitalizedFirst }
}

/// How a line answers the pointer.
enum LyricsHover: String, Codable, CaseIterable, Sendable {
    case none, brighten, step, card
    var label: String { self == .brighten ? "Bright" : rawValue.capitalizedFirst }
}

/// How the lyrics follow the song.
enum LyricsFollow: String, Codable, CaseIterable, Sendable {
    case glide, quick, jump
    var label: String { rawValue.capitalizedFirst }

    /// The scroll to the next line; `clicked` after a click on a line, which is always brisk.
    func animation(clicked: Bool) -> Animation? {
        switch self {
        case .jump: nil
        case .quick: .spring(response: 0.42, dampingFraction: 0.86)
        case .glide: clicked ? .spring(response: 0.42, dampingFraction: 0.86) : .spring(response: 0.75, dampingFraction: 1)
        }
    }
}

/// The options in force, for the small animations views make themselves. Not observed: a view takes
/// the new value the next time it draws.
@MainActor
enum Motion {
    private(set) static var level: MotionLevel = .full
    private static var hoverMotion: HoverMotion = .quick
    private(set) static var press: PressMotion = .soft

    static func apply(_ d: AppSettingsData) {
        level = d.motion
        hoverMotion = d.hoverMotion
        press = d.pressMotion
        Animation.motionSpeed = d.motion == .off ? 0 : d.motionSpeed
    }

    /// The change under the pointer; nil shows it at once.
    static var hover: Animation? { hoverMotion == .instant ? nil : .easeOut(duration: hoverMotion.duration) }
}

/// The operating system's display preferences as the window follows them.
@MainActor
@Observable
final class SystemLook {
    static let shared = SystemLook()
    private(set) var preferences = SystemPreferences.standard

    /// Follows the system's settings; `changed` runs now and on every change.
    func follow(_ source: any SystemPreferencesSource = Platform.systemPreferences, _ changed: @escaping @MainActor @Sendable (SystemPreferences) -> Void) {
        preferences = source.current
        changed(preferences)
        source.setChangeHandler { [weak self] p in
            guard let self else { return }
            if self.preferences != p { self.preferences = p }
            changed(p)
        }
    }

    /// Moves become fades: the app's own choice, or the system's.
    func reducesMotion(_ level: MotionLevel) -> Bool { level != .full || preferences.reduceMotion }
}
