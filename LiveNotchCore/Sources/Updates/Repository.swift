import Foundation

/// Where Live Notch lives on GitHub.
public enum Repository {
    public static let page = URL(string: "https://github.com/dronchik123124/LiveNotch")!
    public static let releases = page.appending(path: "releases")
    public static let latestRelease = URL(string: "https://api.github.com/repos/dronchik123124/LiveNotch/releases/latest")!

    /// The page that tells what is new in a version.
    public static func page(of version: AppVersion) -> URL { releases.appending(path: "tag/v\(version.description)") }

    /// The disk image of a version, the way scripts/release.sh names it.
    public static func image(of version: AppVersion) -> URL {
        releases.appending(path: "download/v\(version.description)/LiveNotch-\(version.description).dmg")
    }

    public enum Form: String, CaseIterable, Sendable {
        case bug = "bug_report.yml"
        case idea = "feature_request.yml"
    }

    public static func form(_ form: Form) -> URL {
        page.appending(path: "issues/new").appending(queryItems: [URLQueryItem(name: "template", value: form.rawValue)])
    }

    /// The README tells how everything works, in both languages.
    public static func guide(language: String) -> URL {
        page.appending(path: "blob/main").appending(path: language == "uk" ? "README-ua.md" : "README.md")
    }
}
