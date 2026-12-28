import Foundation

extension ApplicationConfig {
    var configMirrorBaseURL: URL {
        #if F_RELEASE
            URL(string: "https://nova-infra.novasama-tech.org/v1/config/")!
        #else
            URL(string: "https://nova-infra-dev.novasama-tech.org/v1/config/")!
        #endif
    }

    var configMirrorSources: [URL] {
        [
            URL(string: "https://raw.githubusercontent.com/novasamatech/nova-utils/master/")!,
            URL(string: "https://raw.githubusercontent.com/novasamatech/nova-utils/refs/heads/master/")!
        ]
    }
}
