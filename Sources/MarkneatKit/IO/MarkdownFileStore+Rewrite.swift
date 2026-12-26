import Foundation

/// A note read, changed, and written back over only what was read, read again while another write lands in between.
extension MarkdownFileStore {
    /// What `rewrite(_:rewrites:_:)` did.
    enum Rewrite {
        case unread(any Error)
        /// `change` left it as it was.
        case unchanged
        case readOnly(ReadOnlyReason)
        /// What was read, and what took its place.
        case written(read: [UInt8], wrote: [UInt8])
        /// The write failed, or another write landed between each read and its write.
        case failed(any Error)
    }

    /// How many times a note changed while it was rewritten is read and rewritten again before it's left as it is.
    static let rewriteAttempts = 3

    /// Writes what `change` makes of `url`'s text (`nil` for nothing), with what that does to its links, told to `rewrites`
    /// first. Blocks while it reads and writes, so call it off the main actor.
    static func rewrite(
        _ url: URL,
        rewrites: RewriteExpectations?,
        _ change: (LoadedMarkdownFile) -> (bytes: [UInt8], renames: [MarkdownReferences.Rename])?
    ) -> Rewrite {
        var lastError: any Error = MarkdownFileError.changedOnDisk
        for _ in 0..<rewriteAttempts {
            let file: LoadedMarkdownFile
            do {
                file = try read(url, keys: rewrites?.keys)
            } catch {
                return .unread(error)
            }
            guard let (bytes, renames) = change(file) else {
                return .unchanged
            }
            if let reason = file.readOnlyReason {
                return .readOnly(reason)
            }
            rewrites?.expect(rewriting: file.source.bytes, into: bytes, at: url, renames: renames, isLocked: file.form.key != nil)
            do {
                try write(bytes, as: file.form, to: url, expecting: LinkFollower.expectation(for: file))
                return .written(read: file.source.bytes, wrote: bytes)
            } catch MarkdownFileError.changedOnDisk {
                lastError = MarkdownFileError.changedOnDisk
            } catch {
                return .failed(error)
            }
        }
        return .failed(lastError)
    }
}
