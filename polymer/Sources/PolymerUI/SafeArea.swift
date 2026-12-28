// The parts of the window the OS covers (status bar, home indicator, notch).
import PolymerBase

private struct SafeAreaInsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets.zero
}

extension EnvironmentValues {
    /// The window's edges that the OS covers, in points: the status bar and the notch at the
    /// top, the home indicator at the bottom. Set by `WindowHost` from the window
    /// (`WindowEvent.safeAreaChanged`); zero on desktops and headless. Views that draw to the
    /// edges (backdrops) ignore it; controls pad themselves by it.
    public var safeAreaInsets: EdgeInsets {
        get { self[SafeAreaInsetsKey.self] }
        set { self[SafeAreaInsetsKey.self] = newValue }
    }
}
