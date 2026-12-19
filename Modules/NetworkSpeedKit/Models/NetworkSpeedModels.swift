import Foundation

public enum SpeedTestPhase: Equatable, Sendable {
    case idle
    case pinging
    case downloading
    case uploading
    case completed
    case failed(String)

    public var title: String {
        switch self {
        case .idle: return String(localized: "准备就绪")
        case .pinging: return String(localized: "测试延迟与抖动...")
        case .downloading: return String(localized: "测试下载速度...")
        case .uploading: return String(localized: "测试上传速度...")
        case .completed: return String(localized: "测速完成")
        case .failed: return String(localized: "测速失败")
        }
    }

    public var isRunning: Bool {
        switch self {
        case .pinging, .downloading, .uploading: return true
        default: return false
        }
    }
}

public enum NetworkQualityGrade: String, Sendable, Equatable, Codable {
    case excellent = "极速"
    case good = "流畅"
    case fair = "一般"
    case poor = "偏慢"

    /// The grade shown in the interface, in the user's language. The raw value stays Chinese
    /// because saved test history stores it.
    public var title: String {
        switch self {
        case .excellent: return String(localized: "极速")
        case .good: return String(localized: "流畅")
        case .fair: return String(localized: "一般")
        case .poor: return String(localized: "偏慢")
        }
    }

    public var summary: String {
        switch self {
        case .excellent: return String(localized: "适合 4K 串流、大型文件下载与低延迟视频会议")
        case .good: return String(localized: "日常高清视频、在线会议与云端同步流畅无阻")
        case .fair: return String(localized: "满足常规网页浏览与标清视频播放")
        case .poor: return String(localized: "网络带宽较低或延迟较高，建议检查 Wi-Fi 或路由器")
        }
    }

    public static func evaluate(downloadMbps: Double, pingMs: Double) -> NetworkQualityGrade {
        if downloadMbps >= 100 && pingMs <= 60 {
            return .excellent
        } else if downloadMbps >= 30 && pingMs <= 120 {
            return .good
        } else if downloadMbps >= 10 {
            return .fair
        } else {
            return .poor
        }
    }
}

public struct SpeedTestProgress: Sendable, Equatable {
    public let phase: SpeedTestPhase
    public let progressFraction: Double
    public let currentMbps: Double
    public let pingMs: Double?
    public let jitterMs: Double?
    public let downloadMbps: Double?
    public let peakDownloadMbps: Double?
    public let uploadMbps: Double?
    public let peakUploadMbps: Double?
    public let downloadSamples: [Double]
    public let uploadSamples: [Double]
    public let serverName: String
    public let completedAt: Date?

    public init(
        phase: SpeedTestPhase = .idle,
        progressFraction: Double = 0,
        currentMbps: Double = 0,
        pingMs: Double? = nil,
        jitterMs: Double? = nil,
        downloadMbps: Double? = nil,
        peakDownloadMbps: Double? = nil,
        uploadMbps: Double? = nil,
        peakUploadMbps: Double? = nil,
        downloadSamples: [Double] = [],
        uploadSamples: [Double] = [],
        serverName: String = "Cloudflare Global Edge",
        completedAt: Date? = nil
    ) {
        self.phase = phase
        self.progressFraction = progressFraction
        self.currentMbps = currentMbps
        self.pingMs = pingMs
        self.jitterMs = jitterMs
        self.downloadMbps = downloadMbps
        self.peakDownloadMbps = peakDownloadMbps
        self.uploadMbps = uploadMbps
        self.peakUploadMbps = peakUploadMbps
        self.downloadSamples = downloadSamples
        self.uploadSamples = uploadSamples
        self.serverName = serverName
        self.completedAt = completedAt
    }

    public var qualityGrade: NetworkQualityGrade? {
        guard let dl = downloadMbps else { return nil }
        return NetworkQualityGrade.evaluate(downloadMbps: dl, pingMs: pingMs ?? 50)
    }

    public static func formatMbps(_ mbps: Double) -> String {
        if mbps >= 100 {
            return String(format: "%.0f Mbps", mbps)
        } else if mbps >= 10 {
            return String(format: "%.1f Mbps", mbps)
        } else {
            return String(format: "%.2f Mbps", mbps)
        }
    }

    public static func formatMBPerSec(fromMbps mbps: Double) -> String {
        let mbpsToMBs = mbps / 8.0
        if mbpsToMBs >= 10 {
            return String(format: "%.1f MB/s", mbpsToMBs)
        } else {
            return String(format: "%.2f MB/s", mbpsToMBs)
        }
    }
}

public struct SpeedTestRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let testedAt: Date
    public let downloadMbps: Double
    public let uploadMbps: Double
    public let pingMs: Double
    public let jitterMs: Double
    public let serverName: String
    public let grade: NetworkQualityGrade

    public init(
        id: UUID = UUID(),
        testedAt: Date = Date(),
        downloadMbps: Double,
        uploadMbps: Double,
        pingMs: Double,
        jitterMs: Double,
        serverName: String,
        grade: NetworkQualityGrade
    ) {
        self.id = id
        self.testedAt = testedAt
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.pingMs = pingMs
        self.jitterMs = jitterMs
        self.serverName = serverName
        self.grade = grade
    }

    public static func from(progress: SpeedTestProgress) -> SpeedTestRecord? {
        guard progress.phase == .completed,
              let dl = progress.downloadMbps,
              let ul = progress.uploadMbps
        else {
            return nil
        }
        let ping = progress.pingMs ?? 0
        let jitter = progress.jitterMs ?? 0
        let grade = progress.qualityGrade ?? NetworkQualityGrade.evaluate(downloadMbps: dl, pingMs: ping)
        return SpeedTestRecord(
            testedAt: progress.completedAt ?? Date(),
            downloadMbps: dl,
            uploadMbps: ul,
            pingMs: ping,
            jitterMs: jitter,
            serverName: progress.serverName,
            grade: grade
        )
    }
}

public enum SpeedTestHistoryStore {
    private static let defaultSuiteName = "com.macbreeze.shared"
    private static let storageKey = "network_speed_history_v1"

    public static func load(suiteName: String? = nil) -> [SpeedTestRecord] {
        let defaults = UserDefaults(suiteName: suiteName ?? defaultSuiteName) ?? .standard
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([SpeedTestRecord].self, from: data)
        else {
            return []
        }
        return decoded
    }

    public static func append(_ record: SpeedTestRecord, maxCount: Int = 12, suiteName: String? = nil) -> [SpeedTestRecord] {
        var current = load(suiteName: suiteName)
        current.insert(record, at: 0)
        let trimmed = Array(current.prefix(maxCount))
        save(trimmed, suiteName: suiteName)
        return trimmed
    }

    public static func save(_ records: [SpeedTestRecord], suiteName: String? = nil) {
        let defaults = UserDefaults(suiteName: suiteName ?? defaultSuiteName) ?? .standard
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public static func clear(suiteName: String? = nil) {
        save([], suiteName: suiteName)
    }
}
