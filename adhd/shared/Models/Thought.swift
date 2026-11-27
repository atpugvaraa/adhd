import Foundation

/// What set a thought off; picked (optionally) right after capture.
enum ThoughtTrigger: String, Codable, CaseIterable, Identifiable {
    case post, message, song, idle, person, studyStress, other

    var id: Self { self }

    /// Short chip label.
    var label: String {
        switch self {
        case .post: "post"
        case .message: "message"
        case .song: "song"
        case .idle: "idle"
        case .person: "person"
        case .studyStress: "study stress"
        case .other: "other"
        }
    }

    /// The trigger tagged most often on thoughts since `start`; ties go to the
    /// earlier case in the list. nil when nothing in range is tagged.
    static func mostCommon(in thoughts: [Thought], since start: Date) -> ThoughtTrigger? {
        var counts: [ThoughtTrigger: Int] = [:]
        for thought in thoughts where thought.createdAt >= start {
            if let trigger = thought.trigger { counts[trigger, default: 0] += 1 }
        }
        var best: ThoughtTrigger?
        var bestCount = 0
        for trigger in allCases where counts[trigger, default: 0] > bestCount {
            best = trigger
            bestCount = counts[trigger, default: 0]
        }
        return best
    }

    /// As it reads in a sentence ("Most common trigger this week: a post").
    var phrase: String {
        switch self {
        case .post: "a post"
        case .message: "a message"
        case .song: "a song"
        case .idle: "being idle"
        case .person: "a person"
        case .studyStress: "study stress"
        case .other: "something else"
        }
    }
}

/// A captured thought keeps the user's original wording unchanged.
struct Thought: Codable, Identifiable, Equatable {
    let id: UUID
    let text: String
    let createdAt: Date
    /// Optional; thoughts saved before triggers existed decode with nil.
    var trigger: ThoughtTrigger?

    init(id: UUID = UUID(), text: String, createdAt: Date = .now, trigger: ThoughtTrigger? = nil) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.trigger = trigger
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, createdAt, trigger
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        // Missing key (old files) or a value a newer build added: nil, never a failed load.
        trigger = (try? container.decodeIfPresent(String.self, forKey: .trigger)).flatMap { $0 }
            .flatMap(ThoughtTrigger.init(rawValue:))
    }
}

#if DEBUG
/// Self-check: old-format thoughts.json (no trigger) still decodes; new values round-trip.
enum ThoughtDecodingCheck {
    /// The shape thoughts.json had before triggers existed.
    static let oldFormatFixture = #"""
    [{"text":"remember to ask about X","id":"ECF38EB5-ABDC-4276-ACBB-DD5A46958A94","createdAt":814731485.561685}]
    """#
    static let newFormatFixture = #"""
    [{"text":"a","id":"0E0B5A7C-1F8E-4C51-8C3E-6B8F1D2A9C10","createdAt":814731485,"trigger":"studyStress"},
     {"text":"b","id":"5B1D2A9C-0E0B-4C51-8C3E-6B8F1F8E1A7C","createdAt":814731486,"trigger":"fromTheFuture"}]
    """#

    static func run() {
        let decoder = JSONDecoder()
        let old = try? decoder.decode([Thought].self, from: Data(oldFormatFixture.utf8))
        assert(old?.count == 1 && old?.first?.trigger == nil && old?.first?.text == "remember to ask about X",
               "old-format thoughts.json must still decode")
        let new = try? decoder.decode([Thought].self, from: Data(newFormatFixture.utf8))
        assert(new?.first?.trigger == .studyStress, "trigger must decode")
        assert(new?.count == 2 && new?[1].trigger == nil, "unknown trigger must decode as nil, not fail the file")
        let tagged = Thought(text: "x", trigger: .song)
        let roundTrip = try? decoder.decode(Thought.self, from: JSONEncoder().encode(tagged))
        assert(roundTrip == tagged, "thought must round-trip")

        let now = Date()
        let week = now.addingTimeInterval(-7 * 86_400)
        let sample = [
            Thought(text: "1", createdAt: now, trigger: .song),
            Thought(text: "2", createdAt: now, trigger: .post),
            Thought(text: "3", createdAt: now, trigger: .song),
            Thought(text: "4", createdAt: now.addingTimeInterval(-8 * 86_400), trigger: .post),
            Thought(text: "5", createdAt: now.addingTimeInterval(-8 * 86_400), trigger: .post),
            Thought(text: "6", createdAt: now)
        ]
        assert(ThoughtTrigger.mostCommon(in: sample, since: week) == .song, "older-than-a-week tags must not count")
        assert(ThoughtTrigger.mostCommon(in: [sample[0], sample[1]], since: week) == .post, "ties go to the earlier case")
        assert(ThoughtTrigger.mostCommon(in: [sample[5]], since: week) == nil, "no tags, no line")
    }
}
#endif
