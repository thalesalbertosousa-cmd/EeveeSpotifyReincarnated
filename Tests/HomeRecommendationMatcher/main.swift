import Foundation

for kind in ["podcast", "episode", "show", "musicvideo", "video", "preview", "music-video", "episode-preview"] {
    precondition(HomeRecommendationMatcher.blocks(Data("spotify:\(kind):abc".utf8)))
}
for uri in ["spotify:track:episode", "spotify:artist:video", "spotify:album:a", "spotify:playlist:p",
            "spotify:episode:", "spotify:unknown:x", "Preview episode", "Vídeos para você", "foo:episode:123"] {
    precondition(!HomeRecommendationMatcher.blocks(Data(uri.utf8)))
}
let prefix = "Home_EvoPageImpl.HomeStructure."
for model in ["RecentsData", "AnchorsData", "ShortcutsData", "ActionCardCarouselData", "ShelfData"] {
    precondition(!HomeRecommendationMatcher.isDedicatedSection(prefix + model))
}
for model in ["VideoRecommendationsData", "SinglePreviewData", "PodcastHeroCarouselData", "MusicPreviewData"] {
    precondition(HomeRecommendationMatcher.isDedicatedSection(prefix + model))
    precondition(!HomeRecommendationMatcher.isDedicatedSection("Search." + model))
}
precondition(HomeRecommendationMatcher.isDedicatedSection("_TtCO16Home_EvoPageImpl13HomeStructure19PreviewCarouselData"))
print("HomeRecommendationMatcher passed")
