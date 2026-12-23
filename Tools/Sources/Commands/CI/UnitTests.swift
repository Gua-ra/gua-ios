import ArgumentParser
import Foundation

struct UnitTests: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "unit-tests",
                                                    abstract: "Runs the unit test CI workflow: lint, unit tests, preview tests, and result collection.")
    
    @Flag(help: "Skip preview tests")
    var skipPreviews = false
    
    @Flag(help: "Run the unit tests on a saturated CPU to reproduce the flakiness of a busy CI runner.")
    var constrained = false
    
    @Flag(help: "Run the tests that build-tests has built. Skips the lint, which build-tests runs.")
    var prebuilt = false
    
    static let testArguments = [
        "--scheme", "UnitTests",
        "--device", "iPhone 17",
        "--os-version", CI.defaultOSVersion
    ]
    
    func run() async throws {
        if !prebuilt {
            try await CI.lint()
        }
        
        var failures: [String] = []
        
        // Run unit tests
        do {
            logger.info("\n🧪 Running unit tests…\n")
            
            var arguments = Self.testArguments + ["--retries", "3"]
            if constrained {
                arguments.append("--constrained")
            }
            if prebuilt {
                arguments.append("--prebuilt")
            }
            
            try await RunTests.parse(arguments).run()
        } catch {
            failures.append("UnitTests")
            logger.error("\n❌ Unit tests failed. \(error)\n")
        }
        
        if !skipPreviews {
            do {
                try await PreviewTests.parse(prebuilt ? ["--prebuilt"] : []).run()
            } catch {
                failures.append("PreviewTests")
                logger.error("\n❌ Preview tests failed. \(error)\n")
            }
        }
        
        // Collect coverage and JUnit results for unit tests
        await CI.collectCoverage(resultBundle: "UnitTests.xcresult", outputName: "unit-cobertura.xml")
        await CI.collectTestResults(resultBundle: "UnitTests.xcresult", outputName: "unit-junit.xml")
        
        if !failures.isEmpty {
            let failedSuites = "[\(failures.joined(separator: ","))]"
            logger.error("\n❌ \(failures.count) test suite(s) failed \(failedSuites)\n")
            CI.annotateError(title: "\(failures.count) test suite(s) failed", "Failing suites: \(failedSuites). Download the artifacts for the xcresult bundles.")
            throw ExitCode.failure
        }
        
        logger.info("\n✅ All unit test suites passed.\n")
    }
}
