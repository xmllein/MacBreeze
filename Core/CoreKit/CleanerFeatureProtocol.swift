import Foundation

/// Maturity stage of a pluggable feature module in the toolbox.
public enum FeatureStage: String, Sendable {
    case ready = "已就绪"
    case phase2 = "Phase 2"
    case phase3 = "Phase 3"
}

/// Standard descriptor for every feature module (inspired by Tencent/lemon-cleaner's modular pods).
/// Allows new open-source modules to register into the MainApp toolbox declaratively.
public struct FeatureDescriptor: Identifiable, Sendable, Equatable {
    public let id: String
    public let iconName: String
    public let title: String
    public let subtitle: String
    public let stage: FeatureStage

    public init(id: String, iconName: String, title: String, subtitle: String, stage: FeatureStage) {
        self.id = id
        self.iconName = iconName
        self.title = title
        self.subtitle = subtitle
        self.stage = stage
    }
}
