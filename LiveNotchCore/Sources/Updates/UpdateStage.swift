/// How far a new version has come.
public enum UpdateStage: Equatable, Sendable {
    case available(AppVersion)
    /// In percent.
    case downloading(AppVersion, Int)
    case installing(AppVersion)
    case failed(AppVersion)
    /// The version that runs now has just taken the place of an older one.
    case updated(AppVersion)

    public var version: AppVersion {
        switch self {
        case .available(let version), .downloading(let version, _), .installing(let version), .failed(let version), .updated(let version): version
        }
    }

    /// Nothing else can be started meanwhile.
    public var isBusy: Bool {
        switch self {
        case .downloading, .installing: true
        case .available, .failed, .updated: false
        }
    }

    /// How long the island tells about it. The work itself is shown until it is over.
    public var seconds: Double {
        switch self {
        case .available, .failed: 15
        case .downloading, .installing: 600
        case .updated: 6
        }
    }
}
