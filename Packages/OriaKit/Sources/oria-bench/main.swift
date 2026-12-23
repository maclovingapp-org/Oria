import Foundation
import OriaCore
import OriaEngines

// Developer-only benchmark utility. Not shipped with Oria.
//
//   oria-bench download <model-id>
//   oria-bench stt <model-id|all> <audio-file-or-directory>
//       Directories: every audio file with a sibling .txt reference is scored (WER).
//   oria-bench cleanup <provider> [mode] "<text>"
//   oria-bench cleanup-suite <provider>

let arguments = Array(CommandLine.arguments.dropFirst())
let paths = OriaPaths.standard

func usage() -> Never {
    print("""
        usage:
          oria-bench download <model-id>
          oria-bench stt <model-id|all> <audio-file-or-directory>
          oria-bench vad <audio-file>
          oria-bench cleanup <provider> [mode] "<text>"
          oria-bench cleanup-suite <provider>
          oria-bench snippets <provider>
          oria-bench rewrite <provider> "<instruction>" "<selected text>"
        models: \(SpeechModelID.allCases.map(\.rawValue).joined(separator: ", "))
        providers: \(BenchCleanupProviders.names.joined(separator: ", "))
        """)
    exit(2)
}

guard let command = arguments.first else { usage() }

do {
    switch command {
    case "download":
        guard arguments.count >= 2, let id = SpeechModelID(rawValue: arguments[1]) else { usage() }
        try await BenchDownload.run(id, paths: paths)
    case "stt":
        guard arguments.count >= 3 else { usage() }
        try await BenchSTT.run(modelArgument: arguments[1], input: URL(fileURLWithPath: arguments[2]), paths: paths)
    case "vad":
        guard arguments.count >= 2 else { usage() }
        try await BenchVAD.run(URL(fileURLWithPath: arguments[1]), paths: paths)
    case "cleanup":
        guard arguments.count >= 3 else { usage() }
        let mode = arguments.count >= 4 ? DictationMode(rawValue: arguments[2]) ?? .natural : .natural
        try await BenchCleanup.runSingle(provider: arguments[1], mode: mode, text: arguments.last!)
    case "rewrite":
        guard arguments.count >= 4 else { usage() }
        try await BenchCleanup.runRewrite(provider: arguments[1], instruction: arguments[2], selection: arguments[3])
    case "snippets":
        guard arguments.count >= 2 else { usage() }
        try await BenchCleanup.runSnippets(provider: arguments[1])
    case "cleanup-suite":
        guard arguments.count >= 2 else { usage() }
        try await BenchCleanup.runSuite(provider: arguments[1])
    default:
        usage()
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
