import Foundation

/// Maps files in configured source directories to their corresponding mirror URLs.
struct ConfigMirrorURLResolver {
    static let shared = ConfigMirrorURLResolver(applicationConfig: ApplicationConfig.shared)

    private let mirrorBaseURL: URL
    private let sources: [Source]

    /// Mirror and source directory URLs must end with a slash.
    init(mirrorBaseURL: URL, sources: [URL]) {
        self.mirrorBaseURL = mirrorBaseURL
        self.sources = sources.compactMap { Source(url: $0) }
    }

    init(applicationConfig: ApplicationConfigProtocol) {
        self.init(
            mirrorBaseURL: applicationConfig.configMirrorBaseURL,
            sources: applicationConfig.configMirrorSources
        )
    }
}

extension ConfigMirrorURLResolver {
    func mirrorURL(for url: URL) -> URL? {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
            components.user == nil,
            components.password == nil,
            components.port == nil,
            let source = sources.first(where: { $0.contains(components) }) else {
            return nil
        }

        let filePath = components.percentEncodedPath.dropFirst(source.directoryPath.count)

        guard
            !filePath.isEmpty,
            !hasDotSegment(in: filePath),
            var mirrorComponents = URLComponents(url: mirrorBaseURL, resolvingAgainstBaseURL: true) else {
            return nil
        }

        mirrorComponents.percentEncodedPath += filePath

        return mirrorComponents.url
    }
}

// MARK: Private

private extension ConfigMirrorURLResolver {
    struct Source {
        let scheme: String
        let host: String
        let directoryPath: String

        init?(url: URL) {
            guard
                let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
                let scheme = components.scheme,
                let host = components.host,
                components.percentEncodedPath.hasSuffix(String(Constants.pathSeparator)) else {
                return nil
            }

            self.scheme = scheme
            self.host = host
            directoryPath = components.percentEncodedPath
        }

        func contains(_ components: URLComponents) -> Bool {
            components.scheme == scheme &&
                components.host == host &&
                components.percentEncodedPath.hasPrefix(directoryPath)
        }
    }

    enum Constants {
        static let pathSeparator: Character = "/"
        static let dotSegments: Set<Substring> = [".", ".."]
    }

    func hasDotSegment(in filePath: Substring) -> Bool {
        guard let decodedPath = filePath.removingPercentEncoding else {
            return true
        }

        return decodedPath
            .split(separator: Constants.pathSeparator, omittingEmptySubsequences: false)
            .contains { Constants.dotSegments.contains($0) }
    }
}
