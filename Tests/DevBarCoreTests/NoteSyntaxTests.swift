import Foundation
import Testing
@testable import DevBarCore

@Test func notesMixedSyntaxBoundaries() {
    let s = """
    Plain text 🙂
    {"key": ["}", true, 14]}
    SELECT a FROM (SELECT ')' FROM b /* ( */);
    User.find({age: {$gt: 4}}).populate('owner')
    prisma.user.findMany({ where: { active: true } })
    User.findAll({ id: 2 })
    repo.findBy({ id: 1 })
    TypeError: failed
        at foo (app.js:4:1)
        at bar (app.js:8:2)
    More prose
    """
    let scan = NoteSyntax(s)
    #expect(scan.folds.filter { $0.kind == .query }.count == 5)
    #expect(scan.folds.filter { $0.kind == .sql }.count == 2)
    #expect(scan.folds.filter { $0.kind == .stack }.count == 1)
    #expect(scan.folds.filter { $0.kind == .json }.count == 8)
    for style in [NoteSyntax.Style.key, .literal, .number, .keyword, .queryOperator, .method, .error, .location, .comment] {
        #expect(scan.tokens.contains { $0.style == style })
    }
    #expect(scan.folds.allSatisfy { NSMaxRange($0.range) <= (s as NSString).length })
    #expect(NoteSyntax("broken { \nSELECT 1;").folds.map(\.kind) == [.sql])
    #expect(NoteSyntax(String(repeating: "{", count: 100000)).tokens.isEmpty)
    #expect(NoteSyntax("just ordinary text").tokens.isEmpty)
}
