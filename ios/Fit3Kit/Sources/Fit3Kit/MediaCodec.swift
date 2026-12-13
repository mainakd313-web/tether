// Tether for iPhone. The band's music controller, SAP service 9: the band asks what's playing and sends its
// play, pause, skip and volume buttons back. Port of Fit3MediaCodec.kt from yuriyurin/Fit3-App
// (GPL-3.0-only), whose ids come from Samsung's SMediaMessageContracts, cross-checked with Media.swift in
// Vinizera-ai/samsung-app-for-ios (GPL-3.0). See NOTICE.md.
//
// Not ported: artwork, app icons and the play queue. The band fetches those as files over Bluetooth Classic
// (RFCOMM), which iOS doesn't let an app open, so Tether names no artwork and answers queue requests empty.
import Foundation

public enum MediaCodec {
    /// What the band asks for or tells the phone.
    public enum Request: Equatable {
        /// The music screen closed (0), opened (1) or dimmed to always-on (2). Answer with
        /// `screenEcho`, then tell the band about the player.
        case screen(Int)
        case metadata
        case playbackState
        /// A button on the music screen. The band sends one message as the finger goes down
        /// (`pressed`) and one as it lifts; act only on the first.
        case remote(RemoteAction, pressed: Bool)
        case capability
        case volumeInfo
        /// The volume buttons or slider. `value` comes with `.set`, on the scale `capability` gave.
        case volume(VolumeAction, value: Int?)
        case appInfo(appId: String)
        case queue(appId: String)
        case skipToItem
    }

    public enum Playback: Int, Equatable {
        case stopped = 1, paused = 2, playing = 3
    }

    public enum RemoteAction: Int, Equatable {
        case stop = 1, playPause = 2, previous = 3, next = 4
    }

    public enum VolumeAction: Int, Equatable {
        case set = 1, up = 2, down = 3, muteOn = 4, muteOff = 5
    }

    /// What's playing, as the band shows it. An empty `appId` means no player: the band's music screen
    /// stays empty.
    public struct NowPlaying: Equatable {
        public var appId: String
        public var title: String
        public var artist: String
        public var durationMs: Int64
        public var positionMs: Int64
        public var playback: Playback

        public init(appId: String, title: String, artist: String, durationMs: Int64, positionMs: Int64,
                    playback: Playback) {
            self.appId = appId
            self.title = title
            self.artist = artist
            self.durationMs = durationMs
            self.positionMs = positionMs
            self.playback = playback
        }

        public static let nothing = NowPlaying(appId: "", title: "", artist: "", durationMs: 0, positionMs: 0,
                                               playback: .stopped)

        /// Changes when the track or the player changes, not when it plays on or pauses.
        public var identity: String { "\(appId)|\(title)|\(artist)|\(durationMs)" }
    }

    // Request ids (band to phone) and response ids (phone to band).
    enum Id {
        static let mediaChanged = 1, metadata = 2, playbackState = 3, remoteControl = 4, capability = 5
        static let volumeInfo = 6, volumeControl = 7, appInfo = 8, queue = 9, skipToItem = 16
        static let metadataReply = 17, playbackReply = 18, capabilityReply = 20, volumeReply = 21
        static let appInfoReply = 22, screenReply = 23, playerReply = 24, queueReply = 25
    }

    /// Titles and artists longer than this many UTF-8 bytes are cut, as Samsung's plugin does.
    static let textLimit = 100

    // MARK: Reading the band's requests

    /// The band's request, or nil for anything else: a response, an id Tether doesn't know, or a message
    /// cut short. Every read is bounds-checked.
    public static func parse(_ m: [UInt8]) -> Request? {
        guard let header = SAMessage.parseHeader(m), header.type == SAMessage.typeRequest else { return nil }
        // A variable-format message carries its parameter count after the header.
        let start = header.format == SAMessage.formatVariable ? 2 : 1
        switch header.id {
        case Id.mediaChanged:
            // Fit3-App answers 1 (open) when the state is missing, as the band expects an answer anyway.
            if m.count >= start + 2, m[start] == 1, m[start + 1] <= 2 { return .screen(Int(m[start + 1])) }
            return .screen(1)
        case Id.metadata: return .metadata
        case Id.playbackState: return .playbackState
        case Id.capability: return .capability
        case Id.volumeInfo: return .volumeInfo
        case Id.skipToItem: return .skipToItem
        case Id.remoteControl:
            var action: RemoteAction?
            var key = 2   // pressed, when the band leaves the key state out
            var i = start
            while i + 1 < m.count {
                switch m[i] {
                case 1: action = RemoteAction(rawValue: Int(m[i + 1]))
                case 2: key = Int(m[i + 1])
                default: break
                }
                i += 2
            }
            return action.map { .remote($0, pressed: key == 2) }
        case Id.volumeControl:
            guard m.count >= start + 2, m[start] == 1,
                  let action = VolumeAction(rawValue: Int(m[start + 1])) else { return nil }
            // The value is a little-endian Int32, or one byte in a short message.
            var value: Int?
            var i = start + 2
            while i + 1 < m.count {
                if m[i] == 2 {
                    value = SAMessage.readLEInt32(m, i + 1).map(Int.init) ?? Int(m[i + 1])
                    break
                }
                i += 2
            }
            return .volume(action, value: value)
        case Id.appInfo:
            return .appInfo(appId: appId(m, from: start) ?? "")
        case Id.queue:
            return .queue(appId: appId(m, from: start) ?? "")
        default:
            return nil
        }
    }

    /// Parameter 1 as text: id, length, UTF-8 bytes.
    private static func appId(_ m: [UInt8], from start: Int) -> String? {
        guard m.count >= start + 2, m[start] == 1 else { return nil }
        let end = start + 2 + Int(m[start + 1])
        guard end <= m.count else { return nil }
        return String(decoding: m[(start + 2)..<end], as: UTF8.self)
    }

    // MARK: Answers

    /// Echoes the music screen's state back, as Samsung's plugin does.
    public static func screenEcho(_ state: Int) -> [UInt8] {
        fixed(Id.screenReply, [byte(1, min(max(state, 0), 2))])
    }

    /// Tells the band which player is active; "" for none. Send it before the metadata, or the band can
    /// ignore the track.
    public static func player(appId: String) -> [UInt8] {
        variable(Id.playerReply, [byte(1, appId.isEmpty ? 0 : 1), text(2, appId)])
    }

    /// The track: its length, title and artist. No artwork (see the top of this file).
    public static func metadata(_ now: NowPlaying) -> [UInt8] {
        variable(Id.metadataReply, [
            long(1, max(now.durationMs, 0)),
            text(2, now.title, limit: textLimit),
            text(3, now.artist, limit: textLimit),
            text(4, ""),
            text(5, now.appId),
        ])
    }

    /// Playing, paused or stopped, and how far into the track. No queue, so no queue item (-1).
    public static func playbackState(_ now: NowPlaying) -> [UInt8] {
        variable(Id.playbackReply, [
            byte(1, now.playback.rawValue),
            long(2, max(now.positionMs, 0)),
            long(4, -1),
            text(3, now.appId),
        ])
    }

    /// The volume scale: its top and the level the band warns at.
    public static func capability(maxVolume: Int, warningVolume: Int) -> [UInt8] {
        let top = max(maxVolume, 1)
        return fixed(Id.capabilityReply, [int(1, top), int(2, min(max(warningVolume, 0), top))])
    }

    /// The current volume, on the scale `capability` gave, and whether headphones are in use.
    public static func volumeInfo(_ volume: Int, headphones: Bool) -> [UInt8] {
        fixed(Id.volumeReply, [int(1, max(volume, 0)), byte(2, headphones ? 2 : 1)])
    }

    /// The player's name for the band. No icon (see the top of this file).
    public static func appInfo(appId: String, title: String) -> [UInt8] {
        variable(Id.appInfoReply, [text(1, appId), text(2, title, limit: textLimit), text(3, "")])
    }

    /// An empty play queue: iOS doesn't tell other apps what's queued in Music.
    public static func emptyQueue(appId: String, title: String) -> [UInt8] {
        variable(Id.queueReply, [text(1, appId), text(2, title, limit: textLimit), int(3, 0), text(4, "")])
    }

    /// A few words for the log. Never includes titles or artists.
    public static func describe(_ m: [UInt8]) -> String? {
        guard let header = SAMessage.parseHeader(m) else { return nil }
        if header.type == SAMessage.typeRequest {
            switch parse(m) {
            case .screen(let state)?: return "music screen " + (state == 0 ? "closed" : state == 2 ? "always-on" : "open")
            case .metadata?: return "asks for the track"
            case .playbackState?: return "asks if it's playing"
            case .remote(let action, let pressed)?: return "\(action) \(pressed ? "pressed" : "released")"
            case .capability?: return "asks for the volume scale"
            case .volumeInfo?: return "asks for the volume"
            case .volume(let action, let value)?: return "volume \(action)" + (value.map { " \($0)" } ?? "")
            case .appInfo?: return "asks for the player's name"
            case .queue?: return "asks for the queue"
            case .skipToItem?: return "picked a queued track"
            case nil: return "music request \(header.id)"
            }
        }
        switch header.id {
        case Id.metadataReply: return "track"
        case Id.playbackReply: return "playback"
        case Id.capabilityReply: return "volume scale"
        case Id.volumeReply: return "volume"
        case Id.appInfoReply: return "player name"
        case Id.screenReply: return "screen echo"
        case Id.playerReply: return m.count > 3 && m[3] == 1 ? "player" : "no player"
        case Id.queueReply: return "empty queue"
        default: return "music reply \(header.id)"
        }
    }

    // MARK: Building

    /// A fixed-format response. Samsung's plugin writes the parameter count here too, unlike other services.
    static func fixed(_ id: Int, _ params: [[UInt8]]) -> [UInt8] {
        [SAMessage.header(format: SAMessage.formatFixed, type: SAMessage.typeResponse, id: id),
         UInt8(params.count)] + params.flatMap { $0 }
    }

    static func variable(_ id: Int, _ params: [[UInt8]]) -> [UInt8] {
        [SAMessage.header(format: SAMessage.formatVariable, type: SAMessage.typeResponse, id: id),
         UInt8(params.count)] + params.flatMap { $0 }
    }

    static func byte(_ id: UInt8, _ value: Int) -> [UInt8] {
        [id, UInt8(truncatingIfNeeded: value)]
    }

    static func int(_ id: UInt8, _ value: Int) -> [UInt8] {
        [id] + SAMessage.le(UInt32(truncatingIfNeeded: value))
    }

    static func long(_ id: UInt8, _ value: Int64) -> [UInt8] {
        [id] + SAMessage.le(UInt64(bitPattern: value))
    }

    /// id, length, then the text's UTF-8 bytes, cut at a whole character so it fits `limit` bytes.
    static func text(_ id: UInt8, _ value: String, limit: Int = 255) -> [UInt8] {
        var bytes: [UInt8] = []
        for character in value {
            let piece = Array(String(character).utf8)
            guard bytes.count + piece.count <= min(limit, 255) else { break }
            bytes += piece
        }
        return [id, UInt8(bytes.count)] + bytes
    }
}
