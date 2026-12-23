import ArgumentParser

struct BuildTests: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "build-tests",
                                                    abstract: "Lints, then builds the unit and preview tests so that other machines can run them with --prebuilt.")
    
    @Flag(help: "Skip preview tests")
    var skipPreviews = false
    
    func run() async throws {
        try await CI.lint()
        
        try await RunTests.parse(UnitTests.testArguments + ["--build-only"]).run()
        if !skipPreviews {
            try await RunTests.parse(PreviewTests.testArguments + ["--build-only"]).run()
        }
    }
}
