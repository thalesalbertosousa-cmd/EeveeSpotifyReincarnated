import Foundation

enum HomeRecommendationMatcher {
    // Model names in Symbols/baseline-9.1.84.txt. Generic action cards,
    // Recents and shortcuts can carry several media types.
    private static let dedicatedModels = [
        "PodcastHeroCarouselData", "VideoRecommendationsData", "MusicPreviewData",
        "SinglePreviewData", "PreviewCarouselData", "PrereleasePreviewData",
        "MediumAssociatedPreviewData", "PreviewPromotionCarouselData"
    ]

    static func isDedicatedSection(_ name: String) -> Bool {
        guard name.contains("Home_EvoPageImpl"), name.contains("HomeStructure") else { return false }
        return dedicatedModels.contains { name.contains(".\($0).") || name.contains("\($0.count)\($0)") || name.hasSuffix(".\($0)") }
    }

    private static let blocked: Set<String> = [
        "show", "podcast", "episode", "video", "musicvideo", "music-video",
        "music_video", "preview", "video-preview", "episode-preview", "music-preview"
    ]

    // Only pass the primary URI field, never labels or secondary links.
    static func blocks(_ bytes: Data) -> Bool {
        guard bytes.count <= 1024, let uri = String(data: bytes, encoding: .utf8),
              !uri.contains(where: { $0.isWhitespace || $0.isNewline }) else { return false }
        let parts = uri.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0] == "spotify" && !parts[2].isEmpty
            && blocked.contains(String(parts[1]))
    }
}
