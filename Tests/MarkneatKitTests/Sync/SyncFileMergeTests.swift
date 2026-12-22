import Testing

@testable import MarkneatKit

struct SyncFileMergeTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        var ours = "a"
        var agreed: String? = "a"
        var theirs = "b"
        var hasBase = true
        var basedOn: String?
        var origin: String?
        var isWelcome = false
        var isLockedThere = false
        let expected: SyncFileMerge.Resolution

        var testDescription: String {
            name
        }
    }

    static let cases: [Case] = [
        Case(name: "the same both sides", theirs: "a", expected: .keepOurs),
        Case(name: "theirs is what was agreed", ours: "b", theirs: "a", expected: .keepOurs),
        Case(name: "unchanged here, agreed since", expected: .takeTheirs),
        Case(name: "unchanged here, theirs changed from it", hasBase: false, basedOn: "a", expected: .takeTheirs),
        Case(name: "unchanged here, theirs sent again from it", hasBase: false, origin: "a", expected: .takeTheirs),
        Case(name: "unchanged here, theirs may be older", hasBase: false, expected: .setAside),
        Case(name: "changed both sides", ours: "c", expected: .merge(overWelcomeTemplates: false, orElse: .keepTheirsBeside)),
        Case(name: "nothing agreed", ours: "c", agreed: nil, hasBase: false,
             expected: .merge(overWelcomeTemplates: false, orElse: .keepTheirsBeside)),
        Case(name: "changed here, locked there", ours: "c", isLockedThere: true,
             expected: .merge(overWelcomeTemplates: false, orElse: .setAside)),
        Case(name: "unchanged here, locked there", isLockedThere: true, expected: .takeTheirs),
        Case(name: "lock removed here", ours: "c", theirs: "a", isLockedThere: true, expected: .keepOurs),
        Case(name: "Welcome agreed since", isWelcome: true, expected: .takeTheirs),
        Case(name: "Welcome unchanged, theirs changed from it", hasBase: false, basedOn: "a", isWelcome: true, expected: .takeTheirs),
        Case(name: "Welcome changed both sides", ours: "c", isWelcome: true,
             expected: .merge(overWelcomeTemplates: false, orElse: .keepTheirsBeside)),
        Case(name: "Welcome unchanged, theirs may be older", hasBase: false, isWelcome: true,
             expected: .merge(overWelcomeTemplates: true, orElse: .setAside)),
        Case(name: "Welcome with nothing agreed", ours: "c", agreed: nil, hasBase: false, isWelcome: true,
             expected: .merge(overWelcomeTemplates: true, orElse: .keepTheirsBeside))
    ]

    @Test(arguments: cases)
    func resolves(_ sides: Case) {
        let resolution = SyncFileMerge.resolve(.init(
            ours: sides.ours, agreed: sides.agreed, theirs: sides.theirs, hasBase: sides.hasBase, basedOn: sides.basedOn,
            origin: sides.origin, isWelcome: sides.isWelcome, isLockedThere: sides.isLockedThere
        ))
        #expect(resolution == sides.expected)
    }
}
