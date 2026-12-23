import Foundation
import OriaCore

/// A model's home on Hugging Face: the repository, and the folder in it when the repository
/// holds several models (WhisperKit).
public struct PublishedModelSource: Sendable, Hashable {
    public let repository: String
    public let folder: String?

    public init(repository: String, folder: String? = nil) {
        self.repository = repository
        self.folder = folder
    }
}

/// The newest published version of a model.
public struct PublishedModelVersion: Sendable, Equatable {
    /// Commit on the repository's main branch.
    public let revision: String
    public let fingerprint: String
    public let lastModified: Date?
}

/// Asks Hugging Face for the latest version of a model. Sends only the repository name; no
/// identifiers, audio or text.
public struct ModelVersionChecker: Sendable {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.urlCache = nil
            return URLSession(configuration: configuration)
        }()
    }

    public enum CheckError: Error, LocalizedError {
        case badResponse(Int)
        public var errorDescription: String? {
            switch self {
            case .badResponse(let status): "Hugging Face returned \(status)."
            }
        }
    }

    public func latest(_ source: PublishedModelSource) async throws -> PublishedModelVersion {
        let info: RevisionInfo = try await get("https://huggingface.co/api/models/\(source.repository)/revision/main")
        var files: [PublishedFile] = []
        let folder = source.folder.map { "/" + ($0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0) } ?? ""
        var next: URL? = URL(string: "https://huggingface.co/api/models/\(source.repository)/tree/\(info.sha)\(folder)?recursive=true")
        while let url = next {
            let (page, link) = try await getPage(url)
            files += page
            next = link
        }
        return PublishedModelVersion(
            revision: info.sha,
            fingerprint: ModelFingerprint.of(files),
            lastModified: info.lastModified.flatMap(Self.parseDate))
    }

    private struct RevisionInfo: Decodable {
        let sha: String
        let lastModified: String?
    }

    private func get<T: Decodable>(_ string: String) async throws -> T {
        let (data, response) = try await session.data(from: URL(string: string)!)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw CheckError.badResponse(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func getPage(_ url: URL) async throws -> ([PublishedFile], URL?) {
        let (data, response) = try await session.data(from: url)
        let http = response as? HTTPURLResponse
        guard http?.statusCode == 200 else { throw CheckError.badResponse(http?.statusCode ?? 0) }
        let files = try JSONDecoder().decode([PublishedFile].self, from: data)
        return (files, http.flatMap { Self.nextLink($0.value(forHTTPHeaderField: "Link")) })
    }

    /// `<https://…>; rel="next"`
    static func nextLink(_ header: String?) -> URL? {
        guard let header else { return nil }
        for part in header.split(separator: ",") where part.contains("rel=\"next\"") {
            guard let start = part.firstIndex(of: "<"), let end = part.firstIndex(of: ">") else { continue }
            return URL(string: String(part[part.index(after: start)..<end]))
        }
        return nil
    }

    static func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}
