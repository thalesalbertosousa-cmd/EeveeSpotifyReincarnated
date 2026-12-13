import Foundation

// Spotify 9.2.0: ResolvedHome.structure (1) -> HomeStructure.sections (1).
// Section contains sectionInfo (1) and a feature oneof: shortcuts is field 2,
// anchors is field 7. ImageLink shelves (3) have Heading in field 1.
// Slot-content responses carry repeated Section directly in field 1.
// See Tests/HomeFeedFilter/README.md for the client-side schema evidence.
enum HomeFeedFilter {
    struct Result {
        let data: Data
        let kept: Int
        let removed: Int // Sections removed
        let removedItems: Int
        var changed: Bool { removed > 0 || removedItems > 0 }
    }

    static func handles(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased().hasSuffix(".spotify.com") == true else { return false }
        let path = url.path.lowercased()
        return path == "/casita/v1/home" || path.hasPrefix("/casita/v1/home/")
            || path == "/casita/v1-beta/slot-content" || path.hasPrefix("/casita/v1-beta/slot-content/")
    }

    static func filter(_ data: Data, url: URL, hiddenTitles: [String]? = HomeShelfPolicy.defaultHiddenTitles,
                       hideRecommendations: Bool = false) -> Result? {
        guard handles(url), !data.isEmpty, data.count <= 4 * 1024 * 1024,
              let fields = parse(data) else { return nil }
        // Try the direct Section list before the wrapped ResolvedHome form.
        let policy = hiddenTitles.map(HomeShelfPolicy.init(hiddenTitles:))
        if let result = filterSections(data, fields: fields, policy: policy, hideRecommendations: hideRecommendations) {
            return result.changed ? result : nil
        }
        let structures = fields.filter { $0.number == 1 }
        guard structures.count == 1, let structure = structures.first,
              let range = structure.payload else { return nil }
        let original = data.subdata(in: range)
        guard let innerFields = parse(original),
              let result = filterSections(original, fields: innerFields, policy: policy, hideRecommendations: hideRecommendations), result.changed else { return nil }
        return Result(data: updating(data, field: structure, body: result.data), kept: result.kept,
                      removed: result.removed, removedItems: result.removedItems)
    }

    // Numeric wire structure only, for diagnosing a new response layout.
    // Never includes field values, IDs, titles, URLs or raw response bytes.
    static func schemaSummary(_ data: Data) -> String {
        guard data.count <= 4 * 1024 * 1024, let root = parse(data) else { return "unparsed" }
        func summary(_ fields: [Field]) -> String {
            fields.prefix(12).map { "\($0.number)/\($0.wire)" }.joined(separator: ",")
        }
        var output = "root=[\(summary(root))]"
        var bytes = data
        var fields = root
        for level in 1...2 {
            guard let range = fields.first(where: { $0.number == 1 })?.payload else { break }
            bytes = bytes.subdata(in: range)
            guard let child = parse(bytes) else { break }
            output += " child\(level)=[\(summary(child))]"
            fields = child
        }
        return output
    }

    private static func filterSections(_ data: Data, fields: [Field], policy: HomeShelfPolicy?,
                                       hideRecommendations: Bool) -> Result? {
        let sections = fields.filter { $0.number == 1 }
        guard !sections.isEmpty else { return nil }
        var result = Data()
        var removedItems = 0
        var kept = sections.count
        var recognized = false
        for field in fields {
            guard field.number == 1 else {
                result.append(data.subdata(in: field.range))
                continue
            }
            guard let payload = field.payload else { return nil }
            let bytes = data.subdata(in: payload)
            let kind = sectionKind(bytes)
            if kind != nil { recognized = true }
            guard kind == 3 else {
                result.append(data.subdata(in: field.range))
                continue
            }
            if let policy, let heading = imageLinkHeading(bytes),
               policy.hides(heading.title, sponsored: heading.sponsored) {
                kept -= 1
                continue
            }
            guard hideRecommendations, let edit = filterImageLink(bytes) else {
                result.append(data.subdata(in: field.range))
                continue
            }
            removedItems += edit.count
            if let updated = edit.section {
                result.append(replacing(field, in: data, with: updated))
            } else {
                kept -= 1
            }
        }
        return recognized ? Result(data: result, kept: kept, removed: sections.count - kept,
                                   removedItems: removedItems) : nil
    }

    private static func replacing(_ field: Field, in data: Data, with body: Data) -> Data {
        guard let payload = field.payload else { return data.subdata(in: field.range) }
        let tag = data.subdata(in: field.range.lowerBound..<(payload.lowerBound - field.lengthBytes))
        return tag + varint(UInt64(body.count)) + body
    }

    private static func updating(_ data: Data, field: Field, body: Data) -> Data {
        data.prefix(field.range.lowerBound) + replacing(field, in: data, with: body)
            + data.suffix(from: field.range.upperBound)
    }

    // ImageLink.itemSource (2). Support inline repeated field 1 containing
    // primary URIs or records with a single URI field 1. Leave opaque sources alone.
    private static func filterImageLink(_ section: Data) -> (section: Data?, count: Int)? {
        guard let feature = parse(section)?.first(where: { $0.number == 3 }),
              let range = feature.payload else { return nil }
        let image = section.subdata(in: range)
        guard let sources = parse(image)?.filter({ $0.number == 2 }),
              sources.count == 1, let sourceRange = sources[0].payload else { return nil }
        let source = image.subdata(in: sourceRange)
        guard let fields = parse(source) else { return nil }
        var remaining = Data()
        var removed = 0
        var kept = 0
        for item in fields {
            if item.number == 1 {
                guard let payload = item.payload else { return nil }
                let record = source.subdata(in: payload)
                var uri = record
                if let keys = parse(record)?.filter({ $0.number == 1 }),
                   keys.count == 1, let key = keys[0].payload {
                    uri = record.subdata(in: key)
                }
                if HomeRecommendationMatcher.blocks(uri) {
                    removed += 1
                    continue
                }
                kept += 1
            }
            remaining.append(source.subdata(in: item.range))
        }
        guard removed > 0 else { return nil }
        if kept == 0 { return (nil, removed) }
        let updated = updating(image, field: sources[0], body: remaining)
        return (updating(section, field: feature, body: updated), removed)
    }

    private static func imageLinkHeading(_ section: Data) -> (title: String, sponsored: Bool)? {
        guard let sectionFields = parse(section), let featureRange = sectionFields.first(where: { $0.number == 3 })?.payload else { return nil }
        let imageLink = section.subdata(in: featureRange)
        guard let imageFields = parse(imageLink) else { return nil }
        let headings = imageFields.filter { $0.number == 1 }
        guard headings.count == 1, let headingRange = headings[0].payload else { return nil }
        let heading = imageLink.subdata(in: headingRange)
        guard let headingFields = parse(heading), headingFields.count == 1,
              let variant = headingFields.first, (2...6).contains(variant.number), let contentRange = variant.payload else { return nil }
        let content = heading.subdata(in: contentRange)
        guard let contentFields = parse(content) else { return nil }
        let texts = contentFields.filter { $0.number == 1 }
        if texts.isEmpty, variant.number == 4 { return ("", true) }
        guard texts.count == 1, let textRange = texts[0].payload,
              let title = String(data: content.subdata(in: textRange), encoding: .utf8) else { return nil }
        return (title, variant.number == 4)
    }

    private static func sectionKind(_ data: Data) -> UInt64? {
        guard let fields = parse(data), fields.allSatisfy({ $0.payload != nil }) else { return nil }
        let info = fields.filter { $0.number == 1 }
        let features = fields.filter { (2...45).contains($0.number) }
        // Future/ambiguous feature layouts stay intact rather than deleting data.
        guard info.count == 1, features.count == 1,
              fields.allSatisfy({ $0.number <= 45 }),
              let infoRange = info.first?.payload,
              let metadata = parse(data.subdata(in: infoRange)),
              let id = metadata.first(where: { $0.number == 1 }), let idRange = id.payload else { return nil }
        let infoData = data.subdata(in: infoRange)
        guard let name = String(data: infoData.subdata(in: idRange), encoding: .utf8),
              !name.isEmpty, name.utf8.count <= 1024,
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              let featureRange = features[0].payload,
              parse(data.subdata(in: featureRange)) != nil else { return nil }
        return features[0].number
    }

    private struct Field {
        let number: UInt64
        let wire: UInt64
        let range: Range<Int>
        let payload: Range<Int>?
        let lengthBytes: Int
    }

    private static func parse(_ data: Data) -> [Field]? {
        var cursor = 0
        var fields = [Field]()
        while cursor < data.count {
            guard fields.count < 4096 else { return nil }
            let start = cursor
            guard let tag = readVarint(data, cursor: &cursor), tag >> 3 > 0,
                  tag >> 3 <= 0x1fffffff else { return nil }
            var payload: Range<Int>?
            var lengthBytes = 0
            switch tag & 7 {
            case 0:
                guard readVarint(data, cursor: &cursor) != nil else { return nil }
            case 1:
                guard data.count - cursor >= 8 else { return nil }
                cursor += 8
            case 2:
                let lengthStart = cursor
                guard let length = readVarint(data, cursor: &cursor), length <= UInt64(data.count - cursor) else { return nil }
                lengthBytes = cursor - lengthStart
                payload = cursor..<cursor + Int(length)
                cursor += Int(length)
            case 5:
                guard data.count - cursor >= 4 else { return nil }
                cursor += 4
            default: return nil
            }
            fields.append(Field(number: tag >> 3, wire: tag & 7, range: start..<cursor, payload: payload, lengthBytes: lengthBytes))
        }
        return fields
    }

    private static func readVarint(_ data: Data, cursor: inout Int) -> UInt64? {
        var value: UInt64 = 0
        for byte in 0..<10 {
            guard cursor < data.count else { return nil }
            let next = data[cursor]
            cursor += 1
            if byte == 9, next > 1 { return nil }
            value |= UInt64(next & 0x7f) << (7 * byte)
            if next & 0x80 == 0 { return value }
        }
        return nil
    }

    private static func varint(_ input: UInt64) -> Data {
        var number = input
        var bytes = Data()
        while number >= 0x80 {
            bytes.append(UInt8(number & 0x7f) | 0x80)
            number >>= 7
        }
        bytes.append(UInt8(number))
        return bytes
    }
}
