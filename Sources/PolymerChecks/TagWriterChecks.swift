// Round trips through TagWriter on generated FLAC, ID3v2 (v2.3 and v2.4) and MP4 bytes:
// the edited fields read back, unknown frames/comments/atoms are kept, artwork is
// replaced, and the audio bytes (and MP4 chunk offsets) still point at the same media.
import PolymerBase
import PolymerAudio

@MainActor public let tagWriterChecks: [Check] = [
    Check("audio.tag-writer") { c in
        let audio: [UInt8] = (0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
        let oldArt: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 1, count: 40)
        // A JPEG with a SOF0 marker giving 300x200.
        let newArt: [UInt8] = [0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0xC8, 0x01, 0x2C, 0x03] + [UInt8](repeating: 2, count: 60)
        let fields = TagFields(title: "New Title", artist: "Björk", album: "Post", albumArtist: "Björk", genre: "Electronic",
                               composer: "Composer", year: 1995, trackNumber: 7, discNumber: 2, lyrics: "la la")

        func common(_ m: AudioMetadata, _ what: String) {
            c.expectEqual(m.title, "New Title", "\(what) title")
            c.expectEqual(m.artist, "Björk", "\(what) artist")
            c.expectEqual(m.album, "Post", "\(what) album")
            c.expectEqual(m.albumArtist, "Björk", "\(what) album artist")
            c.expectEqual(m.genre, "Electronic", "\(what) genre")
            c.expectEqual(m.year, 1995, "\(what) year")
            c.expectEqual(m.trackNumber, 7, "\(what) track")
            c.expectEqual(m.discNumber, 2, "\(what) disc")
            c.expectEqual(m.artwork ?? [], newArt, "\(what) artwork replaced")
            c.expectEqual(m.extraTags["LYRICS"], "la la", "\(what) lyrics")
            c.expectEqual(m.extraTags["COMPOSER"], "Composer", "\(what) composer (TCOM, ©wrt, COMPOSER)")
        }

        // FLAC: unknown comments and an APPLICATION-like block kept, audio frames unchanged.
        let flacHead = AudioMetadataParser.makeFLACMetadata(comments: [
            ("TITLE", "Old"), ("ARTIST", "Old Artist"), ("REPLAYGAIN_TRACK_GAIN", "-6.50 dB"), ("ENCODER", "PolymerFLAC")],
            artwork: oldArt, artworkMIME: "image/jpeg")
        let flac = flacHead + audio
        do {
            let out = try TagWriter.write(fields, artwork: newArt, to: flac)
            let m = AudioMetadataParser.parse(out)
            common(m, "flac")
            c.expectEqual(m.extraTags["ENCODER"], "PolymerFLAC", "flac unknown comment kept")
            c.expectClose(m.replayGainTrackDB ?? 0, -6.5, tolerance: 0.001, "flac ReplayGain kept")
            c.expectEqual(m.sampleRate, 44_100, "flac STREAMINFO kept")
            c.expectEqual(Array(out.suffix(audio.count)), audio, "flac audio unchanged")
            c.expectEqual(m.extraTags["COMPOSER"], "Composer", "flac composer")
            // A second write with the cover kept and lyrics left alone keeps both.
            var keep = fields
            keep.lyrics = nil
            keep.title = "Again"
            let again = AudioMetadataParser.parse(try TagWriter.write(keep, artwork: nil, to: out))
            c.expectEqual(again.title, "Again", "flac rewrite")
            c.expectEqual(again.artwork ?? [], newArt, "flac cover kept when nil")
            c.expectEqual(again.extraTags["LYRICS"], "la la", "flac lyrics kept when nil")
            var clear = keep
            clear.lyrics = ""
            clear.composer = ""
            let cleared = AudioMetadataParser.parse(try TagWriter.write(clear, artwork: nil, to: out))
            c.expect(cleared.extraTags["LYRICS"] == nil && cleared.extraTags["COMPOSER"] == nil, "flac empty removes")
        } catch {
            c.fail("flac write: \(error)")
        }

        // ID3v2.4 and v2.3: TXXX and COMM kept, APIC replaced, MPEG frames unchanged.
        for v4 in [true, false] {
            let frames: [(id: String, body: [UInt8])] = [
                ("TIT2", AudioMetadataParser.makeID3TextBody("Old")),
                ("TXXX", AudioMetadataParser.makeID3TXXXBody(description: "MOOD", value: "Calm")),
                ("COMM", AudioMetadataParser.makeID3COMMBody(text: "kept comment")),
                ("APIC", AudioMetadataParser.makeID3APICBody(imageData: oldArt)),
            ]
            let mp3 = (v4 ? AudioMetadataParser.makeID3v24(frames: frames) : AudioMetadataParser.makeID3v23(frames: frames)) + audio
            let what = v4 ? "id3v2.4" : "id3v2.3"
            do {
                let out = try TagWriter.write(fields, artwork: newArt, to: mp3)
                let m = AudioMetadataParser.parse(out)
                common(m, what)
                c.expectEqual(m.extraTags["MOOD"], "Calm", "\(what) TXXX kept")
                c.expectEqual(m.comment, "kept comment", "\(what) COMM kept")
                c.expectEqual(Array(out.suffix(audio.count)), audio, "\(what) audio unchanged")
                c.expectEqual(out[3], 4, "\(what) written as v2.4")
            } catch {
                c.fail("\(what) write: \(error)")
            }
        }
        // An MP3 with no tag gets one in front of the audio.
        do {
            let bare: [UInt8] = [0xFF, 0xFB, 0x90, 0x64] + audio
            let out = try TagWriter.write(fields, artwork: nil, to: bare)
            c.expectEqual(AudioMetadataParser.parse(out).title, "New Title", "untagged mp3 tagged")
            c.expectEqual(Array(out.suffix(bare.count)), bare, "untagged mp3 audio unchanged")
        } catch {
            c.fail("untagged mp3: \(error)")
        }

        // MP4 with moov before mdat: unknown atoms kept, chunk offsets follow the media.
        func box(_ t: String, _ p: [UInt8]) -> [UInt8] {
            let n = p.count + 8
            return [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
                + t.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + p
        }
        func item(_ k: String, _ type: UInt8, _ v: [UInt8]) -> [UInt8] { box(k, box("data", [0, 0, 0, type, 0, 0, 0, 0] + v)) }
        func mp4(offset: Int) -> [UInt8] {
            let stco = box("stco", [0, 0, 0, 0, 0, 0, 0, 1] + [UInt8(offset >> 24 & 0xFF), UInt8(offset >> 16 & 0xFF), UInt8(offset >> 8 & 0xFF), UInt8(offset & 0xFF)])
            let trak = box("trak", box("mdia", box("minf", box("stbl", stco))))
            let ilst = box("ilst", item("©nam", 1, Array("Old".utf8)) + item("©cmt", 1, Array("kept comment".utf8))
                + item("covr", 13, oldArt) + item("tmpo", 21, [0, 120]))
            let hdlr = box("hdlr", [UInt8](repeating: 0, count: 8) + Array("mdirappl".utf8) + [UInt8](repeating: 0, count: 9))
            let moov = box("moov", trak + box("udta", box("meta", [0, 0, 0, 0] + hdlr + ilst)))
            return box("ftyp", Array("M4A ".utf8) + [0, 0, 0, 0]) + moov + box("mdat", audio)
        }
        var probe = mp4(offset: 0)
        let mediaStart = probe.count - audio.count
        probe = mp4(offset: mediaStart)
        do {
            let out = try TagWriter.write(fields, artwork: newArt, to: probe)
            let m = AudioMetadataParser.parse(out)
            common(m, "mp4")
            c.expectEqual(m.comment, "kept comment", "mp4 unknown item kept")
            let tmpo: [UInt8] = Array("tmpo".utf8)
            c.expect(out.indices.contains { i in i + 4 <= out.count && Array(out[i..<(i + 4)]) == tmpo }, "mp4 tmpo atom kept")
            // Find the new stco entry and check it points at the media.
            let tag: [UInt8] = Array("stco".utf8)
            if let at = out.indices.first(where: { $0 + 4 <= out.count && Array(out[$0..<($0 + 4)]) == tag }) {
                let offset = Int(out.u32(at: at + 12))
                c.expect(offset + audio.count <= out.count && Array(out[offset..<(offset + audio.count)]) == audio,
                         "mp4 chunk offset follows the media (\(offset))")
            } else {
                c.fail("mp4 stco lost")
            }
        } catch {
            c.fail("mp4 write: \(error)")
        }
        // MP4 with no udta gets one.
        do {
            let bare = box("ftyp", Array("M4A ".utf8) + [0, 0, 0, 0]) + box("moov", box("mvhd", [UInt8](repeating: 0, count: 100))) + box("mdat", audio)
            let out = try TagWriter.write(fields, artwork: nil, to: bare)
            c.expectEqual(AudioMetadataParser.parse(out).title, "New Title", "untagged mp4 tagged")
            c.expectEqual(Array(out.suffix(audio.count)), audio, "untagged mp4 audio unchanged")
        } catch {
            c.fail("untagged mp4: \(error)")
        }

        // WAV is refused with the meimei message, never silently rewritten.
        do {
            _ = try TagWriter.write(fields, artwork: nil, to: AudioMetadataParser.makeWAVMetadata())
            c.fail("wav should be refused")
        } catch {
            c.expectEqual(error as? TagWriteError, TagWriteError.unsupported("WAV"), "wav refused")
        }
    },
]
