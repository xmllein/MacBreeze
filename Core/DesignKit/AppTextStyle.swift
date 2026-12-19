import SwiftUI

/// The text sizes MacBreeze uses. Every label picks one of these levels instead of a point
/// size, so pages share one small, consistent type scale.
///
/// Decorative symbols and hero figures larger than `title` keep an explicit size.
public enum AppTextStyle: Sendable, CaseIterable {
    /// Badges, footnotes and other tiny labels.
    case caption2
    /// Secondary lines, row details and helper text.
    case caption
    /// Default text: list rows, buttons and descriptions.
    case body
    /// Emphasized rows and section titles.
    case callout
    /// Page titles and key figures in a row.
    case headline
    /// Large titles and summary figures.
    case title

    public var pointSize: CGFloat {
        switch self {
        case .caption2: return 10
        case .caption: return 11
        case .body: return 12.5
        case .callout: return 13.5
        case .headline: return 15
        case .title: return 20
        }
    }
}

public extension Font {
    /// A system font at one of MacBreeze's text levels.
    static func app(
        _ style: AppTextStyle,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Font {
        .system(size: style.pointSize, weight: weight, design: design)
    }
}
