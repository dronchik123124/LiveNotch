import AppKit
import LiveNotchCore
import Observation

/// Asks GitHub whether there is a newer version, tells about it in the island and installs it after a click.
@MainActor
@Observable
final class UpdateCenter {
    private(set) var memory: UpdateMemory
    private(set) var isAsking = false
    private(set) var hasFailed = false
    /// Nothing while there is no news.
    private(set) var stage: UpdateStage? {
        didSet { if let stage { notices.update = stage } }
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notices: NoticeModel
    @ObservationIgnored private let send: (IslandEvent) -> Void
    @ObservationIgnored private let installer = UpdateInstaller()
    #if DEBUG
    /// Another place for the image, to try an update without publishing it.
    @ObservationIgnored private var image: URL? = UserDefaults.standard.string(forKey: "updateImage").map { URL(filePath: $0) }
    #endif
    @ObservationIgnored private var current = AppVersion(AppInfo.version)
    @ObservationIgnored private var schedule: Task<Void, Never>?
    @ObservationIgnored private var update: ObservedUpdate<Bool>?

    private static let key = "updates"
    /// The version that was put in the place of the old one right before the restart.
    private static let installedKey = "updateInstalled"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        // By default these would name the version of macOS and the languages of the person
        configuration.httpAdditionalHeaders = [
            "User-Agent": "LiveNotch", "Accept-Language": "en", "Accept": "application/vnd.github+json",
        ]
        return URLSession(configuration: configuration)
    }()

    init(settings: AppSettings, notices: NoticeModel, defaults: UserDefaults = .standard, send: @escaping (IslandEvent) -> Void) {
        self.settings = settings
        self.notices = notices
        self.send = send
        self.defaults = defaults
        memory = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(UpdateMemory.self, from: $0) } ?? UpdateMemory()
    }

    /// The version worth telling about.
    var newer: Release? { current.flatMap(memory.update) }

    var canInstall: Bool { installer.canInstall }

    func start() {
        notices.updatePressed = { [weak self] in self?.pressed() }
        if let installed = defaults.string(forKey: Self.installedKey) {
            defaults.removeObject(forKey: Self.installedKey)
            if let current, AppVersion(installed) == current {
                Task { [weak self] in
                    // The island has to be there first
                    try? await Task.sleep(for: .seconds(1.5))
                    self?.tell(.updated(current))
                }
            }
        }
        update = ObservedUpdate { [settings] in
            settings.preferences.isIntroduced && settings.preferences.updates.isAutomatic
        } apply: { [weak self] isAutomatic in
            self?.run(isAutomatic)
        }
    }

    func stop() { schedule?.cancel() }

    func check() async {
        guard !isAsking else { return }
        isAsking = true
        hasFailed = false
        let answer = await Self.ask()
        hasFailed = !memory.receive(answer, at: Date.now.timeIntervalSince1970)
        isAsking = false
        defaults.set(try? JSONEncoder().encode(memory), forKey: Self.key)
    }

    #if DEBUG
    /// Behaves as an older version, so that the news can be seen before there is any. Without a version there is no answer.
    func pretend(newest version: AppVersion?) {
        guard let version else { return hasFailed = true }
        current = AppVersion("0.0.1")
        memory.receive(.newest(Release(version: version, page: Repository.releases)), at: Date.now.timeIntervalSince1970)
        tellAboutNewer()
    }
    #endif

    private func run(_ isAutomatic: Bool) {
        schedule?.cancel()
        guard isAutomatic else { return }
        schedule = Task { [weak self] in
            // Somebody who has passed over the news hears about them again after the next start
            guard (try? await Task.sleep(for: .seconds(8))) != nil else { return }
            self?.tellAboutNewer()
            while let wait = self?.memory.wait(at: Date.now.timeIntervalSince1970) {
                // Nobody needs the answer to the minute, and macOS can wake up for it together with something else
                guard (try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 10))) != nil else { return }
                await self?.check()
                self?.tellAboutNewer()
            }
        }
    }

    private func tell(_ stage: UpdateStage) {
        self.stage = stage
        send(.overlay(.alert(.update), seconds: stage.seconds))
    }

    private func tellAboutNewer() {
        guard let newer, stage?.isBusy != true else { return }
        tell(.available(newer.version))
    }

    private func pressed() {
        switch stage {
        case .available: install()
        case .failed: openPage()
        case .updated(let version): NSWorkspace.shared.open(Repository.page(of: version))
        case .downloading, .installing, nil: break
        }
    }

    private func openPage() { NSWorkspace.shared.open(newer?.page ?? Repository.releases) }

    func install() {
        guard let version = newer?.version, stage?.isBusy != true else { return }
        guard canInstall else { return openPage() }
        tell(.downloading(version, 0))
        var image = Repository.image(of: version)
        #if DEBUG
        image = self.image ?? image
        #endif
        Task { [weak self, installer] in
            do {
                try await installer.install(version, from: image) { share in
                    Task { @MainActor in self?.downloaded(share, of: version) }
                }
                self?.restart(into: version)
            } catch {
                Log.app.error("The update did not work: \(error, privacy: .public)")
                self?.tell(.failed(version))
            }
        }
    }

    private func downloaded(_ share: Double, of version: AppVersion) {
        guard case .downloading(_, let old) = stage else { return }
        let percent = min(max(Int(share * 100), old), 100)
        if percent != old { stage = .downloading(version, percent) }
    }

    private func restart(into version: AppVersion) {
        tell(.installing(version))
        defaults.set(version.description, forKey: Self.installedKey)
        do { try installer.relaunchAfterExit() } catch {
            Log.app.error("Live Notch cannot start again by itself: \(error, privacy: .public)")
        }
        Task {
            // Long enough to read why the island goes away
            try? await Task.sleep(for: .seconds(1.2))
            NSApp.terminate(nil)
        }
    }

    private static func ask() async -> ReleaseAnswer {
        do {
            let (data, response) = try await session.data(from: Repository.latestRelease)
            return ReleaseAnswer(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
        } catch {
            Log.app.notice("No answer about new versions: \(error.localizedDescription, privacy: .public)")
            return .unclear
        }
    }
}
