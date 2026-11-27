import Foundation

struct CaptureThought {
    private let repository: any ThoughtRepository

    init(repository: any ThoughtRepository = LocalThoughtStore()) {
        self.repository = repository
    }

    @discardableResult
    func callAsFunction(_ text: String) throws -> Thought {
        let thought = Thought(text: text)
        try repository.save(thought)
        return thought
    }

    func setTrigger(_ trigger: ThoughtTrigger, on thought: Thought) throws {
        var tagged = thought
        tagged.trigger = trigger
        try repository.update(tagged)
    }

    func recent() throws -> [Thought] {
        try repository.fetchAll()
    }
}
