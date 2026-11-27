import Foundation

protocol ThoughtRepository {
    func save(_ thought: Thought) throws
    /// Replaces the stored thought with the same id (e.g. to add its trigger).
    func update(_ thought: Thought) throws
    func fetchAll() throws -> [Thought]
}
