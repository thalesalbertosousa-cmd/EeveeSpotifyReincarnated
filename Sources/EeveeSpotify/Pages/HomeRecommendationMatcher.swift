import Foundation

// Used only inside a Home section, never to filter songs by their titles.
enum HomeRecommendationMatcher {
    struct Metadata {
        let className: String
        let identifier: String?
        let text: String?
    }

    // View class names and identifiers present in Spotify 9.2.0's executable.
    // Prefer these to translated labels or broad words such as "video".
    private static let cardClasses = [
        "ActionCardCarouselElementUI",
        "EpisodeStatusOverMediaPillElementUI",
        "FullEpisodeElementUI",
        "VerticalVideoCardElementUI",
        "VideoPreviewCarouselElementUI",
        "VideoPreviewCarouselCell",
        "VideoRowElementUI",
    ]
    private static let cardIdentifiers: Set<String> = [
        "ActionCardCarouselElement", "Music-Videos.Video-Card-Carousel",
    ]

    static func isShortcut(_ metadata: Metadata) -> Bool {
        metadata.className.contains("Home_AnchorsAndShortcutsKit")
    }

    static func isBlockedCard(_ metadata: Metadata) -> Bool {
        if isShortcut(metadata) { return false }
        if let identifier = metadata.identifier, cardIdentifiers.contains(identifier) { return true }
        if cardClasses.contains(where: metadata.className.hasSuffix) { return true }
        if metadata.className.contains("MusicVideos_ECMKit"),
           metadata.className.hasSuffix("CarouselCardCollectionView") { return true }
        return ["preview episode", "previa do episodio", "previsualizar episodio", "previa de episodio"].contains(normalized(metadata.text) ?? "")
    }

    // Exact section labels only: never search arbitrary text for "podcast" or "video".
    private static let blockedHeadings: Set<String> = [
        "videos you might like", "music videos you might like",
        "recommended videos", "recommended music videos",
        "podcasts you might like", "recommended podcasts", "podcasts for you",
        "episodes you might like", "recommended episodes",
        "videos que voce talvez curta", "videos que voce pode gostar",
        "videos que voce talvez goste", "videos recomendados",
        "podcasts que voce talvez curta", "podcasts que voce pode gostar",
        "podcasts que voce talvez goste", "podcasts recomendados", "podcasts para voce",
        "episodios que voce talvez curta", "episodios recomendados",
    ]

    static func isBlockedHeading(_ text: String?) -> Bool {
        guard let title = normalized(text) else { return false }
        return blockedHeadings.contains(title)
    }

    // Inspect all content roots, but only classify cards inside the HomeStructure
    // subtree. A wrapper added around it must not disable the filter.
    static func containsBlockedHomeCard<Node>(in root: Node,
                                              children: (Node) -> [Node],
                                              metadata: (Node) -> Metadata) -> Bool {
        scan(in: root, children: children, metadata: metadata, requireHomeStructure: true)
    }

    // Read only, bounded, and reevaluated on every fitting pass: reused cells
    // and cards populated after the first pass must not keep stale verdicts.
    // In particular, never call layoutIfNeeded while UIKit is fitting a cell.
    static func containsBlockedCard<Node>(in root: Node,
                                         children: (Node) -> [Node],
                                         metadata: (Node) -> Metadata) -> Bool {
        scan(in: root, children: children, metadata: metadata, requireHomeStructure: false)
    }

    private static func scan<Node>(in root: Node, children: (Node) -> [Node],
                                   metadata: (Node) -> Metadata, requireHomeStructure: Bool) -> Bool {
        let limit = 512
        var queue: [(Node, Int, Bool)] = [(root, 0, !requireHomeStructure)]
        var index = 0
        while index < queue.count {
            let (node, depth, parentInHome) = queue[index]
            index += 1
            let info = metadata(node)
            if isShortcut(info) { continue }
            let inHome = parentInHome || (info.className.contains("Home_EvoPageImpl") && info.className.contains("HomeStructure"))
            if inHome && (isBlockedCard(info) || isBlockedHeading(info.text)) { return true }
            if depth < 24, queue.count < limit {
                queue.append(contentsOf: children(node).prefix(limit - queue.count).map { ($0, depth + 1, inHome) })
            }
        }
        return false
    }

    private static func normalized(_ text: String?) -> String? {
        text?.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
