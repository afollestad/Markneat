/// How much text a menu reads, as it opens, to tell whether a Format or Insert command would act: past these it says the
/// command would, and the command beeps if it can't. Both views' validation keeps within them.
package enum EditorLimits {
    /// The most blocks a menu reads.
    package static let validatedBlocks = 1_000
    /// The longest block or source line, in UTF-16 units shown or bytes written, whose content a menu reads.
    package static let validatedLength = 65_536
}
