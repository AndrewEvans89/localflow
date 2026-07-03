import Foundation

/// Supervises one local inference server as a child process: launch, health
/// checks, restart-on-crash with a cap, and clean shutdown. Servers bind to
/// 127.0.0.1 only — nothing is exposed off the machine.
public final class ManagedServer: @unchecked Sendable {
    public struct Spec {
        public let name: String
        public let executable: URL
        public let arguments: [String]
        public let port: Int
        /// Path polled for readiness ("/health" for llama-server, "/" for whisper-server).
        public let healthPath: String
        /// llama-server returns 503 on /health while loading, 200 when ready.
        /// whisper-server loads its model before binding, so any response means ready.
        public let requireHTTP200: Bool
        public let logFile: URL

        public init(name: String, executable: URL, arguments: [String], port: Int,
                    healthPath: String, requireHTTP200: Bool, logFile: URL) {
            self.name = name
            self.executable = executable
            self.arguments = arguments
            self.port = port
            self.healthPath = healthPath
            self.requireHTTP200 = requireHTTP200
            self.logFile = logFile
        }
    }

    public let spec: Spec
    private var process: Process?
    private var stopping = false
    private var restartCount = 0
    private let maxRestarts = 5
    private let queue = DispatchQueue(label: "localflow.server")

    public init(spec: Spec) {
        self.spec = spec
    }

    public var isRunning: Bool {
        queue.sync { process?.isRunning ?? false }
    }

    public func start() throws {
        try queue.sync {
            guard process?.isRunning != true else { return }
            stopping = false
            try launchLocked()
        }
    }

    private func launchLocked() throws {
        FileManager.default.createFile(atPath: spec.logFile.path, contents: nil)
        let logHandle = try? FileHandle(forWritingTo: spec.logFile)

        let p = Process()
        p.executableURL = spec.executable
        p.arguments = spec.arguments
        p.standardOutput = logHandle
        p.standardError = logHandle
        p.terminationHandler = { [weak self] proc in
            try? logHandle?.close()
            self?.handleTermination(status: proc.terminationStatus)
        }
        try p.run()
        process = p
        NSLog("LocalFlow: started \(spec.name) (pid \(p.processIdentifier)) on port \(spec.port)")
    }

    private func handleTermination(status: Int32) {
        queue.async { [self] in
            process = nil
            guard !stopping else { return }
            restartCount += 1
            guard restartCount <= maxRestarts else {
                NSLog("LocalFlow: \(spec.name) crashed too many times (status \(status)); giving up. See \(spec.logFile.path)")
                return
            }
            NSLog("LocalFlow: \(spec.name) exited unexpectedly (status \(status)); restarting (\(restartCount)/\(maxRestarts))")
            queue.asyncAfter(deadline: .now() + 2.0) { [self] in
                guard !stopping, process == nil else { return }
                try? launchLocked()
            }
        }
    }

    public func stop() {
        queue.sync {
            stopping = true
            process?.terminate() // SIGTERM; both servers exit cleanly on it
            process = nil
        }
    }

    // MARK: - Health

    public static func checkHealth(port: Int, path: String, require200: Bool) async -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.timeoutInterval = 2
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 2
        let session = URLSession(configuration: config)
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return require200 ? http.statusCode == 200 : true
        } catch {
            return false
        }
    }

    public func checkHealth() async -> Bool {
        await Self.checkHealth(port: spec.port, path: spec.healthPath, require200: spec.requireHTTP200)
    }

    /// Polls until healthy or timeout. Model loading takes a few seconds.
    public func waitUntilHealthy(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await checkHealth() { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }
}
