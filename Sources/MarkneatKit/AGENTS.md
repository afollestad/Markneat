## MarkneatKit

These instructions cover `Sources/MarkneatKit/`: the document model, parsing and serialization, files, workspaces, and every other non-UI service.

- **Import neither AppKit nor SwiftUI.** Anything that needs `NSImage`, `NSFont`, or a view lives in `MarkneatEditor` or the app; Kit takes plain values (paths, strings, sRGB components) instead.
- Keep public model types `Sendable` value types, so the editor can parse and serialize off the main actor.
- Inject the file system, clock, and other machine state that tests must not touch (`Tests/AGENTS.md`).
