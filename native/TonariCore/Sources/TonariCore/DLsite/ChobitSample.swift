import Foundation

/// A work's preview, hosted on chobit (DLsite's sample service): the audio
/// tracks the circle put up, each a short m4a, and any preview videos.
public struct ChobitSample: Codable, Sendable, Equatable {
    public struct Track: Codable, Sendable, Equatable, Identifiable {
        public let title: String
        public let url: URL
        /// As chobit writes it, `mm:ss`.
        public let playtime: String

        public var id: URL { url }
    }

    public struct Video: Codable, Sendable, Equatable, Identifiable {
        public let title: String
        /// The rendition chobit plays by default (720p), else the first.
        public let url: URL
        public let poster: URL?

        public var id: URL { url }
    }

    public let tracks: [Track]
    public let videos: [Video]

    public init(tracks: [Track], videos: [Video]) {
        self.tracks = tracks
        self.videos = videos
    }

    public var isEmpty: Bool { tracks.isEmpty && videos.isEmpty }
}
