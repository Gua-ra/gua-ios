import ArgumentParser
import Foundation

struct RunTests: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Runs xcodebuild tests with simulator management, retries, and formatting.",
                                                    discussion: """
                                                    Uses xcodebuild's native -retry-tests-on-failure flag to retry only \
                                                    failing tests instead of re-running the entire suite.
                                                    
                                                    Examples:
                                                      swift run tools run-tests --scheme UnitTests
                                                      swift run tools run-tests --scheme UITests --device iPhone --os-version 27.0
                                                      swift run tools run-tests --scheme PreviewTests --create-simulator-name "iPhone SE (3rd generation)" \
                                                        --create-simulator-type com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation
                                                    """)
    
    @Option(help: "The Xcode scheme to test.")
    var scheme: String
    
    @Option(help: "The simulator device name to run tests on (e.g. 'iPhone 17').")
    var device = "iPhone 17"
    
    @Option(help: "The iOS version to use for the simulator runtime (e.g. '27.0').")
    var osVersion = CI.defaultOSVersion
    
    var runtime: String {
        osVersion.split(separator: ".").prefix(2).joined(separator: ".")
    }
    
    @Option(help: "Number of times to retry failed tests. Only the failing tests are re-run, not the entire suite.")
    var retries = 0
    
    @Option(help: "When set, create a simulator with this name if one doesn't already exist.")
    var createSimulatorName: String?
    
    @Option(help: "The simulator device type identifier for creating a new simulator (e.g. 'com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation').")
    var createSimulatorType: String?
    
    @Option(help: "Only run a specific test (format: 'ClassName/testName').")
    var testName: String?
    
    @Option(help: "Only run this configuration of the scheme's test plan.")
    var configuration: String?
    
    @Flag(help: "Build the tests into test_output/<scheme>.xctestproducts without running them.")
    var buildOnly = false
    
    @Flag(help: "Run the tests from test_output/<scheme>.xctestproducts without building them.")
    var prebuilt = false
    
    @Flag(help: "Run the tests on a saturated CPU to reproduce the flakiness of a busy CI runner.")
    var constrained = false
    
    private var isCI: Bool {
        ProcessInfo.processInfo.environment["CI"] != nil
    }
    
    private var resultBundlePath: String {
        "test_output/\(scheme).xcresult"
    }
    
    private var testProductsPath: String {
        "test_output/\(scheme).xctestproducts"
    }
    
    private var formatter: String {
        "xcbeautify -q --disable-logging --is-ci --renderer github-actions"
    }
    
    private var simulatorRuntime: String {
        "com.apple.CoreSimulator.SimRuntime.iOS-\(runtime.replacingOccurrences(of: ".", with: "-"))"
    }
    
    func validate() throws {
        if buildOnly, prebuilt {
            throw ValidationError("--build-only and --prebuilt can't be used together.")
        }
    }
    
    func run() async throws {
        if let createName = createSimulatorName {
            guard let createType = createSimulatorType else {
                throw ValidationError("--create-simulator-type must be provided when --create-simulator-name is set.")
            }
            try await createSimulatorIfNecessary(name: createName, type: createType)
        }
        
        // Remove any previous bundle at this path
        let outputURL = URL.projectDirectory.appendingPathComponent(buildOnly ? testProductsPath : resultBundlePath)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        
        // Ensure the output directory exists
        let outputDirectory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        
        if buildOnly {
            try await buildTests()
            logger.info("\n✅ Tests built.\n")
            return
        }
        
        let cpuConstraint = CPUConstraint()
        if constrained {
            cpuConstraint.start()
        }
        defer { cpuConstraint.stop() }
        
        do {
            try await executeXcodeBuild()
        } catch {
            // A simulator left running would slow down whatever runs next on this machine.
            try? await shutdownSimulator()
            throw error
        }
        try await shutdownSimulator()
        
        logger.info("\n✅ Tests passed.\n")
    }
    
    // MARK: - Simulator Management
    
    private func createSimulatorIfNecessary(name: String, type: String) async throws {
        logger.info("Checking for simulator '\(name)'…")
        
        guard let simulators = try await CI.run(.path("/bin/zsh"), ["-cu", "xcrun simctl list devices \"iOS \(runtime)\" available"],
                                                output: .string(limit: 4096)).standardOutput else {
            logger.info("No simulators found for iOS \(runtime). Creating '\(name)'…")
            try await createSimulator(name: name, type: type)
            return
        }
        
        // Use a `(` to avoid matching e.g. "iPhone 14 Pro" on "iPhone 14 Pro Max"
        let hasExisting = simulators.components(separatedBy: "\n").contains { line in
            line.contains("\(name) (")
        }
        
        if hasExisting {
            logger.info("Simulator '\(name)' already exists.")
        } else {
            logger.info("Simulator '\(name)' not found. Creating…")
            try await createSimulator(name: name, type: type)
        }
    }
    
    private func createSimulator(name: String, type: String) async throws {
        let deviceID = try await CI.run(.path("/bin/zsh"), ["-cu", "xcrun simctl create '\(name)' \(type) \(simulatorRuntime)"],
                                        output: .string(limit: 4096)).standardOutput
        logger.info("Created simulator '\(name)' (\(deviceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown")).")
    }
    
    // MARK: - Simulator Shutdown
    
    private func shutdownSimulator() async throws {
        print("Shutting down simulator '\(device)'…")
        
        // CI machines have a simulator with this name for more than one iOS version.
        let command = "xcrun simctl shutdown '\(isCI ? "all" : device)' 2>/dev/null || true"
        try await CI.run(.path("/bin/zsh"), ["-cu", command])
        
        print("Simulator shut down.")
    }
    
    // MARK: - Test Running
    
    /// The device matters when building too, as Xcode only keeps the assets that match its screen scale.
    private var destinationArgument: String {
        " -destination 'platform=iOS Simulator,name=\(device),OS=\(osVersion),arch=arm64'"
    }
    
    private var buildArguments: String {
        // The stale ElementX.xcodeproj is still tracked next to the generated one, so xcodebuild can't pick on its own.
        var arguments = " -project Gua.xcodeproj"
        arguments += " -scheme \(scheme)"
        
        // Use a dedicated compilation cache for incremental builds on CI (as Xcode's DerivedData
        // is invalidated by a fresh checkout).
        arguments += " COMPILATION_CACHE_ENABLE_CACHING=YES"
        // Store it outside DerivedData so CI can cache just what it needs.
        arguments += " COMPILATION_CACHE_CAS_PATH=$HOME/Library/Developer/Xcode/CompilationCache.noindex"
        return arguments
    }
    
    private func buildTests() async throws {
        var command = "set -o pipefail && xcodebuild build-for-testing"
        command += buildArguments
        command += destinationArgument
        command += " -testProductsPath \(testProductsPath)"
        command += " | \(formatter)"
        
        try await CI.run(.path("/bin/zsh"), ["-cu", command])
    }
    
    private func executeXcodeBuild() async throws {
        var command = "set -o pipefail && xcodebuild"
        command += prebuilt ? " test-without-building -testProductsPath \(testProductsPath)" : " test\(buildArguments)"
        command += destinationArgument
        command += " -resultBundlePath \(resultBundlePath)"
        
        // Use xcodebuild's native retry support to re-run only failing tests
        // instead of re-running the entire suite. retries=0 means no retries (single run).
        if retries > 0 {
            // -test-iterations is the total number of attempts (initial + retries)
            command += " -retry-tests-on-failure"
            command += " -test-iterations \(retries + 1)"
            // Ensure retries still happen when a runner exits early.
            command += " -test-repetition-relaunch-enabled YES"
        }
        
        if let testName {
            command += " -only-testing:\(scheme)/\(testName)"
        }
        
        if let configuration {
            command += " -only-test-configuration '\(configuration)'"
        }
        
        command += " | \(formatter)"
        
        try await CI.run(.path("/bin/zsh"), ["-cu", command])
    }
}
