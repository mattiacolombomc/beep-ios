import Foundation
import SwiftData
import Testing
@testable import Beep

private func fixture(_ name: String) throws -> Data {
    final class Anchor {}
    let url = try #require(Bundle(for: Anchor.self).url(forResource: name, withExtension: "json"))
    return try Data(contentsOf: url)
}

/// The sync writes on its own context; a course screen that is already open holds the same rows
/// on the main one. What the sync adds must reach the lists the screen is showing
/// (0.3.0 (30): a file added to an open folder was downloaded but never listed).
@MainActor
struct LiveFolderTests {
    private typealias JSON = [String: Any]

    /// `course_contents` after `change` edited its sections.
    private func contents(_ change: (inout [JSON]) throws -> Void = { _ in }) throws -> [SectionDTO] {
        var sections = try #require(JSONSerialization.jsonObject(with: try fixture("course_contents")) as? [JSON])
        try change(&sections)
        return try MoodleClient.decode([SectionDTO].self, from: JSONSerialization.data(withJSONObject: sections))
    }

    private func editModules(of sectionID: Int, in sections: inout [JSON], _ edit: (inout [JSON]) throws -> Void) throws {
        let s = try #require(sections.firstIndex { $0["id"] as? Int == sectionID })
        var modules = try #require(sections[s]["modules"] as? [JSON])
        try edit(&modules)
        sections[s]["modules"] = modules
    }

    /// A store on disk, as in the app, already indexed once and with the course on screen.
    private func openCourse() async throws -> (index: IndexActor, main: ModelContext, course: Course, cleanup: URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "LiveFolderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = ModelConfiguration(schema: StoreContainer.schema, url: dir.appending(path: "Beep.store"))
        let container = try ModelContainer(for: StoreContainer.schema, configurations: [config])
        let index = IndexActor(modelContainer: container)
        try await index.upsertCourses(try MoodleClient.decode([CourseDTO].self, from: try fixture("users_courses")),
                                      categories: try MoodleClient.decode([CategoryDTO].self, from: try fixture("categories")))
        _ = try await index.upsertContents(try contents(), courseID: 41213, token: "TOK")
        let main = container.mainContext
        let course = try #require(try main.fetch(FetchDescriptor<Course>(predicate: #Predicate { $0.id == 41213 })).first)
        return (index, main, course, dir)
    }

    @Test func aFileAddedToAFolderReachesTheFolderOnScreen() async throws {
        let (index, main, course, dir) = try await openCourse()
        defer { try? FileManager.default.removeItem(at: dir) }
        // What the screen has read: the folder's files and the course's.
        let folder = try #require(course.sections.flatMap(\.modules).first { $0.id == 5004 })
        #expect(folder.liveFiles.count == 2)
        let courseFiles = course.liveFiles.count

        let more = try contents { sections in
            try editModules(of: 901, in: &sections) { modules in
                let m = try #require(modules.firstIndex { $0["id"] as? Int == 5004 })
                var files = try #require(modules[m]["contents"] as? [JSON])
                var added = files[0]
                added["filename"] = "ex03.pdf"
                added["fileurl"] = "https://webeep.polimi.it/webservice/pluginfile.php/4/mod_folder/content/0/ex03.pdf?forcedownload=1"
                files.append(added)
                modules[m]["contents"] = files
            }
        }
        let result = try #require(try await index.upsertContents(more, courseID: 41213, token: "TOK"))
        #expect(result.diff.newFiles.count == 1)
        #expect(result.diff.changesLists)

        LoadedContent.refresh(courseIDs: [41213], in: main)
        #expect(folder.liveFiles.count == 3)
        #expect(course.liveFiles.count == courseFiles + 1)
    }

    @Test func aNewModuleAndANewSectionReachTheCourseOnScreen() async throws {
        let (index, main, course, dir) = try await openCourse()
        defer { try? FileManager.default.removeItem(at: dir) }
        let materials = try #require(course.sections.first { $0.id == 901 })
        #expect(materials.modules.count == 4)
        #expect(course.sections.count == 2)

        let more = try contents { sections in
            try editModules(of: 901, in: &sections) { modules in
                var link = try #require(modules.first { $0["id"] as? Int == 5005 })
                link["id"] = 5099
                link["name"] = "Another link"
                modules.append(link)
            }
            var extra = sections[0]
            extra["id"] = 999
            extra["name"] = "Exams"
            extra["modules"] = [JSON]()
            sections.append(extra)
        }
        let result = try #require(try await index.upsertContents(more, courseID: 41213, token: "TOK"))
        #expect(result.diff.newFiles.isEmpty)
        #expect(result.diff.changesLists)

        LoadedContent.refresh(courseIDs: [41213], in: main)
        #expect(materials.modules.count == 5)
        #expect(course.sections.count == 3)
    }

    @Test func aSyncThatFindsNothingNewDoesNotChangeTheLists() async throws {
        let (index, _, _, dir) = try await openCourse()
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = try #require(try await index.upsertContents(try contents(), courseID: 41213, token: "TOK"))
        #expect(!result.diff.changesLists)
    }
}
