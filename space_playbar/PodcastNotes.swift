import Foundation

nonisolated enum PodcastNotes {
    struct Episode: Equatable, Sendable {
        let show: String
        let title: String
    }

    static func pageID(_ input: String) -> String? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", ["www.xiaoyuzhoufm.com", "xiaoyuzhoufm.com"].contains(url.host),
              url.pathComponents.count == 3, url.pathComponents[1] == "podcast" else { return nil }
        let id = url.lastPathComponent
        return id.count == 24 && id.allSatisfy { $0.isASCII && $0.isHexDigit } ? id : nil
    }

    private struct Page: Decodable {
        let name: String
        let workExample: [Entry]
        struct Entry: Decodable { let name: String; let description: String? }
    }

    static func description(in html: String, for episode: Episode) -> String? {
        guard let marker = html.range(of: "type=\"application/ld+json\""),
              let start = html[marker.upperBound...].firstIndex(of: ">"),
              let end = html[start...].range(of: "</script>"),
              let page = try? JSONDecoder().decode(Page.self, from: Data(html[html.index(after: start)..<end.lowerBound].utf8)),
              page.name == episode.show else { return nil }
        let matches = page.workExample.filter { $0.name == episode.title }
        return matches.count == 1 ? matches.first?.description : nil
    }

    private struct Results: Decodable {
        let results: [Item]
        struct Item: Decodable {
            let collectionName: String?
            let collectionId: Int?
            let trackName: String?
            let description: String?
            let kind: String?
        }
    }

    static func fetch(_ episode: Episode, pageID: String?) async throws -> String? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        func get(_ url: URL) async throws -> Data {
            try Task.checkCancellation()
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_000_000 else {
                throw URLError(.badServerResponse)
            }
            return data
        }
        if let pageID, let url = URL(string: "https://www.xiaoyuzhoufm.com/podcast/" + pageID),
           Self.pageID(url.absoluteString) == pageID {
            return description(in: String(decoding: try await get(url), as: UTF8.self), for: episode)
        }
        let search = URL(string: "https://itunes.apple.com/search?entity=podcast&country=cn&limit=10")!
            .appending(queryItems: [URLQueryItem(name: "term", value: episode.show)])
        let shows = try JSONDecoder().decode(Results.self, from: await get(search))
            .results.filter { $0.collectionName == episode.show }
        guard shows.count == 1, let id = shows.first?.collectionId else { return nil }
        let url = URL(string: "https://itunes.apple.com/lookup?id=\(id)&entity=podcastEpisode&country=cn&limit=40")!
        let items = try JSONDecoder().decode(Results.self, from: await get(url)).results.filter {
            $0.collectionId == id && $0.kind == "podcast-episode" && $0.trackName == episode.title
        }
        return items.count == 1 ? items.first?.description : nil
    }
}
