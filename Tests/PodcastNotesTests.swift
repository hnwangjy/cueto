import Foundation

@main
struct PodcastNotesTests {
    static func main() {
        let id = "1234567890abcdef12345678"
        let url = "https://www.xiaoyuzhoufm.com/podcast/" + id
        assert(PodcastNotes.pageID(url + "?share=1") == id)
        assert(PodcastNotes.pageID(url + "/episode") == nil)
        assert(PodcastNotes.pageID(url.replacingOccurrences(of: ".com", with: ".com.example.org")) == nil)
        let item = #"{"name":"Episode","description":"OpenAI"}"#
        func page(_ items: String) -> String {
            #"<script type="application/ld+json">{"name":"Show","workExample":[\#(items)]}</script>"#
        }
        let episode = PodcastNotes.Episode(show: "Show", title: "Episode")
        assert(PodcastNotes.description(in: page(item), for: episode) == "OpenAI")
        assert(PodcastNotes.description(in: page(item + "," + item), for: episode) == nil)
        assert(PodcastNotes.description(in: page(item), for: .init(show: "Other", title: "Episode")) == nil)
        assert(PodcastNotes.description(in: page(item), for: .init(show: "Show", title: "Missing")) == nil)
        assert(PodcastNotes.description(in: "", for: episode) == nil)
        var terms = MediaVocabulary([])
        terms.includeNotes("本期嘉宾：彭林、森森、彭林\nOpenAI")
        assert(terms.terms.contains("彭林") && terms.terms.contains("OpenAI"))
        assert(terms.terms.count == Set(terms.terms).count)
        print("Podcast notes passed")
    }
}
