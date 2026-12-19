package enum FileWork {
    /// Runs `work` off the main actor: coordination can wait on other processes, and copies take their time.
    @concurrent
    package static func offMain<Result: Sendable>(_ work: @Sendable () throws -> Result) async throws -> Result {
        try work()
    }
}
