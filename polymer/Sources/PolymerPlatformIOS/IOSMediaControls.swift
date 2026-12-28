// The Lock Screen, Control Center and headphone controls: what is playing (MPNowPlayingInfoCenter)
// and the commands back (MPRemoteCommandCenter), as on the Mac with UIImage for the cover.
#if os(iOS)
import Foundation
import MediaPlayer
import PolymerPlatform
import UIKit

@MainActor
private final class IOSMediaState {
    static let shared = IOSMediaState()
    var listening = false
    var artworkBytes: [UInt8]?
    var artwork: MPMediaItemArtwork?
}

public struct IOSMediaControls: MediaControls {
    public init() {}

    @MainActor public func setHandler(_ handler: (@MainActor @Sendable (MediaCommand) -> Void)?) {
        let center = MPRemoteCommandCenter.shared()
        let simple: [(MPRemoteCommand, MediaCommand)] = [
            (center.togglePlayPauseCommand, .playPause),
            (center.playCommand, .play),
            (center.pauseCommand, .pause),
            (center.stopCommand, .stop),
            (center.nextTrackCommand, .next),
            (center.previousTrackCommand, .previous),
        ]
        let all = simple.map(\.0) + [center.changePlaybackPositionCommand]
        if IOSMediaState.shared.listening {
            for c in all { c.removeTarget(nil) }
        }
        IOSMediaState.shared.listening = handler != nil
        for c in all { c.isEnabled = handler != nil }
        guard let handler else { return }
        for (command, media) in simple {
            command.addTarget { @Sendable _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { handler(media) } }
                return .success
            }
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            DispatchQueue.main.async { MainActor.assumeIsolated { handler(.seek(to: t)) } }
            return .success
        }
    }

    @MainActor public func publish(_ info: NowPlaying?) {
        let center = MPNowPlayingInfoCenter.default()
        guard let info else {
            center.nowPlayingInfo = nil
            return
        }
        var dict: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.artist,
            MPMediaItemPropertyAlbumTitle: info.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: info.position,
            MPNowPlayingInfoPropertyPlaybackRate: info.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let d = info.duration { dict[MPMediaItemPropertyPlaybackDuration] = d }
        let state = IOSMediaState.shared
        if let art = info.artwork {
            // Decode once per distinct cover, not on every publish.
            if state.artworkBytes != art.bytes {
                state.artworkBytes = art.bytes
                state.artwork = UIImage(data: Data(art.bytes)).map { image in
                    // The system asks for the picture off the main thread.
                    nonisolated(unsafe) let picture = image
                    return MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in picture }
                }
            }
            if let a = state.artwork { dict[MPMediaItemPropertyArtwork] = a }
        }
        center.nowPlayingInfo = dict
    }
}
#endif
