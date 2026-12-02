import MarkneatTestSupport
import Testing

extension SnapshotTests {
    /// This suite's windows, like the editor's, are hosted with the main run loop kept running, so something that stops
    /// it under one can't end the test process, and a stop is reported with the test's name (`MainRunLoop`;
    /// `EditorWindowTests` stops it).
    @Test
    func windowsAreHostedWithTheMainRunLoopKeptRunning() {
        #expect(MainRunLoop.isKeptRunning)
        #expect(MainRunLoop.test == Test.current?.name)
    }
}
