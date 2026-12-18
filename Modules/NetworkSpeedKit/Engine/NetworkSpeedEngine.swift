import Foundation

public struct SpeedThroughputResult: Sendable, Equatable {
    public let averageMbps: Double
    public let peakMbps: Double

    public init(averageMbps: Double, peakMbps: Double) {
        self.averageMbps = averageMbps
        self.peakMbps = peakMbps
    }
}

public struct PingProbeResult: Sendable, Equatable {
    public let averagePingMs: Double
    public let jitterMs: Double
    public let serverName: String

    public init(averagePingMs: Double, jitterMs: Double, serverName: String) {
        self.averagePingMs = averagePingMs
        self.jitterMs = jitterMs
        self.serverName = serverName
    }
}

public protocol SpeedTestTransport: Sendable {
    func measurePing() async throws -> PingProbeResult
    func measureDownload(
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) async throws -> SpeedThroughputResult
    func measureUpload(
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) async throws -> SpeedThroughputResult
}

/// Real HTTP/HTTPS speed test transport using Cloudflare Global Edge with Apple fallback.
public final class DefaultSpeedTestTransport: SpeedTestTransport {
    private let pingEndpoints: [(name: String, url: URL)]
    private let downloadURL: URL
    private let uploadURL: URL
    private let uploadPayloadBytes: Int
    private let maxDownloadDuration: TimeInterval

    public init(
        uploadPayloadBytes: Int = 4 * 1024 * 1024,
        maxDownloadDuration: TimeInterval = 6.5
    ) {
        self.pingEndpoints = [
            ("Cloudflare Edge", URL(string: "https://speed.cloudflare.com/__down?bytes=0")!),
            ("Apple CDN", URL(string: "https://www.apple.com/library/test/success.html")!),
        ]
        self.downloadURL = URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")!
        self.uploadURL = URL(string: "https://speed.cloudflare.com/__up")!
        self.uploadPayloadBytes = uploadPayloadBytes
        self.maxDownloadDuration = maxDownloadDuration
    }

    private func makeEphemeralSession(timeout: TimeInterval = 15) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 5
        return URLSession(configuration: config)
    }

    public func measurePing() async throws -> PingProbeResult {
        let session = makeEphemeralSession(timeout: 6)
        defer { session.invalidateAndCancel() }

        for endpoint in pingEndpoints {
            var rtts: [Double] = []
            // Warmup + 4 measurement probes
            for i in 0..<5 {
                try Task.checkCancellation()
                var req = URLRequest(url: endpoint.url)
                req.httpMethod = "GET"
                req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                let start = CFAbsoluteTimeGetCurrent()
                do {
                    let (_, response) = try await session.data(for: req)
                    let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                    if let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
                        if i > 0 { // Skip first TCP/TLS handshake warmup
                            rtts.append(elapsedMs)
                        }
                    }
                } catch {
                    if i == 0 { break }
                }
            }

            if !rtts.isEmpty {
                let avg = rtts.reduce(0, +) / Double(rtts.count)
                let jitter = Self.computeJitter(rtts)
                return PingProbeResult(
                    averagePingMs: avg,
                    jitterMs: jitter,
                    serverName: endpoint.name
                )
            }
        }

        throw URLError(.notConnectedToInternet)
    }

    public func measureDownload(
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) async throws -> SpeedThroughputResult {
        let session = makeEphemeralSession(timeout: 15)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: downloadURL)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let (bytesStream, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let start = CFAbsoluteTimeGetCurrent()
        var lastSampleTime = start
        var totalBytes: Int64 = 0
        var windowBytes: Int64 = 0
        var peakMbps: Double = 0

        let targetBytes: Double = 25_000_000

        for try await _ in bytesStream {
            if Task.isCancelled { throw CancellationError() }
            totalBytes += 1
            windowBytes += 1

            // Check clock every 32 KB to avoid per-byte CFAbsoluteTimeGetCurrent overhead
            if (totalBytes & 0x7FFF) == 0 {
                let now = CFAbsoluteTimeGetCurrent()
                let elapsedTotal = now - start
                let windowDelta = now - lastSampleTime

                if windowDelta >= 0.22 {
                    let instantMbps = (Double(windowBytes) * 8.0) / (windowDelta * 1_000_000.0)
                    peakMbps = max(peakMbps, instantMbps)
                    let progress = min(1.0, max(Double(totalBytes) / targetBytes, elapsedTotal / maxDownloadDuration))
                    onSample(instantMbps, progress)
                    lastSampleTime = now
                    windowBytes = 0
                }

                if elapsedTotal >= maxDownloadDuration {
                    break
                }
            }
        }

        let totalElapsed = max(0.05, CFAbsoluteTimeGetCurrent() - start)
        let averageMbps = (Double(totalBytes) * 8.0) / (totalElapsed * 1_000_000.0)
        peakMbps = max(peakMbps, averageMbps)
        onSample(averageMbps, 1.0)

        return SpeedThroughputResult(averageMbps: averageMbps, peakMbps: peakMbps)
    }

    public func measureUpload(
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) async throws -> SpeedThroughputResult {
        let payload = Data(repeating: 0x5A, count: uploadPayloadBytes)
        let delegate = UploadProgressDelegate(onSample: onSample)
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25

        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")

        let start = CFAbsoluteTimeGetCurrent()
        let (_, response) = try await session.upload(for: req, from: payload)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let elapsed = max(0.05, CFAbsoluteTimeGetCurrent() - start)
        let averageMbps = (Double(payload.count) * 8.0) / (elapsed * 1_000_000.0)
        let peakMbps = max(delegate.peakMbps, averageMbps)
        onSample(averageMbps, 1.0)
        return SpeedThroughputResult(averageMbps: averageMbps, peakMbps: peakMbps)
    }

    public static func computeJitter(_ samples: [Double]) -> Double {
        guard samples.count > 1 else { return 0 }
        var diffSum = 0.0
        for i in 1..<samples.count {
            diffSum += abs(samples[i] - samples[i - 1])
        }
        return diffSum / Double(samples.count - 1)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let onSample: @Sendable (Double, Double) -> Void
    private var lastTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var lastBytesSent: Int64 = 0
    private var _peakMbps: Double = 0

    var peakMbps: Double {
        lock.withLock { _peakMbps }
    }

    init(onSample: @escaping @Sendable (Double, Double) -> Void) {
        self.onSample = onSample
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        let sample: (Double, Double)? = lock.withLock {
            let dt = now - lastTime
            guard dt >= 0.18 else { return nil }
            let deltaBytes = max(0, totalBytesSent - lastBytesSent)
            let mbps = (Double(deltaBytes) * 8.0) / (dt * 1_000_000.0)
            _peakMbps = max(_peakMbps, mbps)
            lastTime = now
            lastBytesSent = totalBytesSent
            let frac = totalBytesExpectedToSend > 0
                ? min(1.0, Double(totalBytesSent) / Double(totalBytesExpectedToSend))
                : 0.5
            return (mbps, frac)
        }
        if let (mbps, frac) = sample {
            onSample(mbps, frac)
        }
    }
}

private final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Double] = []
    private let maxCount: Int

    init(maxCount: Int = 36) {
        self.maxCount = maxCount
    }

    func append(_ value: Double) -> [Double] {
        lock.withLock {
            samples.append(value)
            if samples.count > maxCount {
                samples.removeFirst()
            }
            return samples
        }
    }

    func snapshot() -> [Double] {
        lock.withLock { samples }
    }
}

/// Orchestrates a complete Ping -> Download -> Upload network speed test with streaming progress.
public final class NetworkSpeedEngine: Sendable {
    private let transport: any SpeedTestTransport

    public init(transport: any SpeedTestTransport = DefaultSpeedTestTransport()) {
        self.transport = transport
    }

    public func runSpeedTest() -> AsyncStream<SpeedTestProgress> {
        let transport = self.transport

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                var pingMs: Double?
                var jitterMs: Double?
                var serverName = "Cloudflare Edge"

                // Phase 1: Ping & Jitter
                continuation.yield(
                    SpeedTestProgress(
                        phase: .pinging,
                        progressFraction: 0.05,
                        serverName: serverName
                    )
                )

                do {
                    let pingResult = try await transport.measurePing()
                    let resolvedPing = pingResult.averagePingMs
                    let resolvedJitter = pingResult.jitterMs
                    let resolvedServer = pingResult.serverName
                    pingMs = resolvedPing
                    jitterMs = resolvedJitter
                    serverName = resolvedServer

                    continuation.yield(
                        SpeedTestProgress(
                            phase: .downloading,
                            progressFraction: 0.15,
                            pingMs: resolvedPing,
                            jitterMs: resolvedJitter,
                            serverName: resolvedServer
                        )
                    )

                    // Phase 2: Download
                    let downloadBuffer = SampleBuffer()
                    let dlResult = try await transport.measureDownload { mbps, frac in
                        let snapshotSamples = downloadBuffer.append(mbps)
                        continuation.yield(
                            SpeedTestProgress(
                                phase: .downloading,
                                progressFraction: 0.15 + frac * 0.45,
                                currentMbps: mbps,
                                pingMs: resolvedPing,
                                jitterMs: resolvedJitter,
                                downloadMbps: mbps,
                                peakDownloadMbps: snapshotSamples.max(),
                                downloadSamples: snapshotSamples,
                                serverName: resolvedServer
                            )
                        )
                    }

                    let finalDownloadSamples = downloadBuffer.snapshot()

                    continuation.yield(
                        SpeedTestProgress(
                            phase: .uploading,
                            progressFraction: 0.60,
                            currentMbps: 0,
                            pingMs: resolvedPing,
                            jitterMs: resolvedJitter,
                            downloadMbps: dlResult.averageMbps,
                            peakDownloadMbps: dlResult.peakMbps,
                            downloadSamples: finalDownloadSamples,
                            serverName: resolvedServer
                        )
                    )

                    // Phase 3: Upload
                    let uploadBuffer = SampleBuffer()
                    let ulResult = try await transport.measureUpload { mbps, frac in
                        let snapshotUpload = uploadBuffer.append(mbps)
                        continuation.yield(
                            SpeedTestProgress(
                                phase: .uploading,
                                progressFraction: 0.60 + frac * 0.38,
                                currentMbps: mbps,
                                pingMs: resolvedPing,
                                jitterMs: resolvedJitter,
                                downloadMbps: dlResult.averageMbps,
                                peakDownloadMbps: dlResult.peakMbps,
                                uploadMbps: mbps,
                                peakUploadMbps: snapshotUpload.max(),
                                downloadSamples: finalDownloadSamples,
                                uploadSamples: snapshotUpload,
                                serverName: resolvedServer
                            )
                        )
                    }

                    let finalUploadSamples = uploadBuffer.snapshot()

                    continuation.yield(
                        SpeedTestProgress(
                            phase: .completed,
                            progressFraction: 1.0,
                            currentMbps: dlResult.averageMbps,
                            pingMs: resolvedPing,
                            jitterMs: resolvedJitter,
                            downloadMbps: dlResult.averageMbps,
                            peakDownloadMbps: dlResult.peakMbps,
                            uploadMbps: ulResult.averageMbps,
                            peakUploadMbps: ulResult.peakMbps,
                            downloadSamples: finalDownloadSamples,
                            uploadSamples: finalUploadSamples,
                            serverName: resolvedServer,
                            completedAt: Date()
                        )
                    )
                } catch is CancellationError {
                    // Clean cancellation
                } catch {
                    continuation.yield(
                        SpeedTestProgress(
                            phase: .failed(error.localizedDescription),
                            progressFraction: 0,
                            pingMs: pingMs,
                            jitterMs: jitterMs,
                            serverName: serverName
                        )
                    )
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
