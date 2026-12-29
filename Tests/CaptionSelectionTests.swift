@main
struct CaptionSelectionTests {
    static func main() {
        let cosmos = "app.podcast.cosmos"
        func pick(_ native: String?) -> CaptionSelection? {
            .choose(source: cosmos, native: native, generated: "ASR")
        }
        assert(pick("Native") == .cosmos("Native"))
        assert(pick(nil) == .speech("ASR"))
        assert(pick("  ") == .speech("ASR"))
        assert(pick("Next") == .cosmos("Next"))
        assert(CaptionSelection.choose(source: "other", native: "Old", generated: "ASR") == .speech("ASR"))
        assert(CaptionSelection.choose(source: "other", native: "Old", generated: nil) == nil)
        assert(CaptionSelection.choose(source: cosmos, native: "Native", generated: nil) == .cosmos("Native"))
        print("Caption priority passed")
    }
}
