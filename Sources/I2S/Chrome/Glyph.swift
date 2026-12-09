/// Nerd Symbols (Material Design) codepoints for the window chrome and the player bar.
enum Glyph {
    static let play = "\u{F040A}", pause = "\u{F03E4}", previous = "\u{F048}", next = "\u{F051}"
    static let shuffle = "\u{F049D}", repeatAll = "\u{F0456}", repeatOne = "\u{F0458}"
    static let lyrics = "\u{F1022}", queue = "\u{F0279}", equalizer = "\u{F1543}"
    static let volume = "\u{F057E}", volumeOff = "\u{F0581}"
    static let search = "\u{F0349}", command = "\u{F0633}"
    static let download = "\u{F0120}", library = "\u{F0333}", brush = "\u{F00E3}"

    /// The tooltip of an icon button showing `glyph`.
    static func help(_ glyph: String) -> String {
        switch glyph {
        case play: "Play"
        case pause: "Pause"
        case previous: "Previous"
        case next: "Next"
        case shuffle: "Shuffle"
        case repeatAll: "Repeat"
        case repeatOne: "Repeat One"
        case lyrics: "Lyrics"
        case queue: "Up Next"
        case equalizer: "Equalizer"
        case volume, volumeOff: "Mute"
        case download: "Downloads"
        case library: "Library Manager"
        case brush: "Customize"
        default: ""
        }
    }
}
