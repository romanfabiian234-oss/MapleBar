import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

struct AgentMonitorFileTreeTests {
    @Test
    func `deleted file and its replacement directory remain separate selectable entries`() {
        let files = [
            GitChangedFile(path: "foo", status: " D", additions: 0, deletions: 1),
            GitChangedFile(path: "foo/bar", status: "??", additions: nil, deletions: nil),
            GitChangedFile(path: "foo/nested/baz", status: "??", additions: nil, deletions: nil),
        ]
        let tree = AgentFileTreeNode.build(files)
        #expect(tree.count == 2)
        #expect(tree[0].change?.path == "foo")
        #expect(tree[0].children == nil)
        #expect(tree[1].id == "foo/")
        #expect(tree[1].fileCount == 2)
        #expect(tree[1].children?.first?.change?.path == "foo/bar")
        #expect(tree[1].children?.last?.children?.first?.change?.path == "foo/nested/baz")
        #expect(Set(tree.map(\.id)).count == tree.count)
    }

    @Test
    func `directory placeholders and deeply nested replacements terminate without losing files`() {
        let files = [
            GitChangedFile(path: "newdir/", status: "??", additions: nil, deletions: nil),
            GitChangedFile(path: "a/b", status: " D", additions: 0, deletions: 1),
            GitChangedFile(path: "a/b/c", status: "??", additions: nil, deletions: nil),
        ]
        let tree = AgentFileTreeNode.build(files)
        #expect(tree.last?.change?.path == "newdir/")
        #expect(tree.first?.children?.count == 2)
        #expect(tree.first?.children?.first?.change?.path == "a/b")
        #expect(tree.first?.children?.last?.children?.first?.change?.path == "a/b/c")
    }
}
