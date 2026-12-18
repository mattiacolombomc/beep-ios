import Foundation
import SwiftData

/// Brings the rows the screens already hold up to date after the index actor saved.
///
/// The actor writes on its own context. A model the main context has already loaded keeps the
/// list of its children as it was: a folder open on screen went on listing its old files, a
/// section its old modules, while a new fetch found the new rows. Fetching the parents again is
/// what makes the main context read their children again.
enum LoadedContent {
    static func refresh(courseIDs: Set<Int>, in context: ModelContext) {
        for id in courseIDs {
            _ = try? context.fetch(FetchDescriptor<Course>(predicate: #Predicate { $0.id == id }))
            _ = try? context.fetch(FetchDescriptor<CourseSection>(predicate: #Predicate { $0.course?.id == id }))
            _ = try? context.fetch(FetchDescriptor<CourseModule>(predicate: #Predicate { $0.section?.course?.id == id }))
        }
    }
}
