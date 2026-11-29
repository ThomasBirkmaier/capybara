import CapybaraMCPCore
import Foundation

// Issue #524: Capybara's MCP server for Claude Desktop on the Mac. Claude Desktop starts it and
// talks JSON-RPC over stdin/stdout, one message per line; diagnostics go to stderr only.
//
//   capybara-mcp [--folder <exchange folder>] [--docs <guide folder>]
//
// Without --folder it uses $CAPYBARA_EXCHANGE_FOLDER, else iCloud Drive › Capybara-Claude.
// Without --docs it reads the planning guide from docs/ next to its server/ folder, where
// build-mcpb.sh packs it (issue #620).

func folderURL(arguments: [String], environment: [String: String]) -> URL {
    if let index = arguments.firstIndex(of: "--folder"), arguments.indices.contains(index + 1),
       !arguments[index + 1].isEmpty {
        return URL(filePath: (arguments[index + 1] as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }
    if let path = environment["CAPYBARA_EXCHANGE_FOLDER"], !path.isEmpty {
        return URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }
    return ExchangeFolder.defaultURL
}

if CommandLine.arguments.contains("--version") {
    print("\(MCPServer.name) \(MCPServer.version)")
    exit(0)
}

let folder = ExchangeFolder(
    url: folderURL(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment)
)
func docsURL(arguments: [String]) -> URL? {
    if let index = arguments.firstIndex(of: "--docs"), arguments.indices.contains(index + 1),
       !arguments[index + 1].isEmpty {
        return URL(filePath: (arguments[index + 1] as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }
    return GuideLibrary.bundledFolder(executable: Bundle.main.executableURL)
}

let guides = GuideLibrary(folder: docsURL(arguments: CommandLine.arguments))
let server = MCPServer(tools: CapybaraTools(folder: folder, guides: guides))
FileHandle.standardError.write(Data("capybara-mcp \(MCPServer.version): exchange folder \(folder.url.path)\n".utf8))

while let line = readLine(strippingNewline: true) {
    guard let reply = server.handle(line: line) else { continue }
    FileHandle.standardOutput.write(Data((reply + "\n").utf8))
}
