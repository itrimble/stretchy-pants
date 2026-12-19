import Foundation

/// Runs a fixed tool with fixed arguments. Nothing here ever goes through a shell, and nothing a model
/// says is ever used as a program, a path or an argument.
enum Tool {
    struct Output { var status: Int32; var text: String }

    static func run(_ program: String, _ arguments: [String], timeout: TimeInterval = 60) -> Output? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_OPTIONAL_LOCKS"] = "0"     // looking must never write to someone's repository
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_NO_LAZY_FETCH"] = "1"      // nor may it download anything,
        environment["GIT_ALLOW_PROTOCOL"] = "none"  // whatever the repository's own settings allow
        environment["LC_ALL"] = "C"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        guard process.terminationReason == .exit else { return nil }
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }

    static func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
