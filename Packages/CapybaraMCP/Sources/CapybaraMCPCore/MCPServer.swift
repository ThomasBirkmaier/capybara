import Foundation

/// The Model Context Protocol over stdio (issue #524): one JSON-RPC 2.0 message per line in, one
/// reply per line out. Implements just what a tools-only server needs — `initialize`, `ping`,
/// `tools/list` and `tools/call` — and ignores notifications. Pure: `handle(line:)` maps a line to the
/// reply line (or nil), so the protocol is tested without a process.
public final class MCPServer {
    public static let name = "capybara"
    public static let version = "1.65.0"
    /// Issue #1146: what this version changed, one sentence from its entry in `mcp-server.md`.
    public static let changes = """
        a focus may begin on a later day (focus.from): focus shows from, begun and the focus in force \
        until then, validate_plan warns about a start day in the past.
        """
    /// The newest protocol revision this server speaks; an older one the client asks for is echoed.
    public static let latestProtocolVersion = "2025-06-18"
    static let supportedProtocolVersions: Set<String> = ["2024-11-05", "2025-03-26", "2025-06-18"]

    static let instructions = """
        Capybara is the athlete's iOS training app. In every conversation call planning_guide first and \
        follow it: it is the athlete's current planning and coaching guide and replaces older guides in the \
        project; with topic it gives the rules for one task, format_doc the file formats it refers to. This \
        server reads the export files the app writes into Export/ of the Claude exchange folder \
        (capybara.export v2), can save a plan (capybara.plan v1) into its Plans/ for the app to import, and \
        keeps the coach notebook (coach_notes, update_coach_notes). Start with export_status, profile and \
        coach_notes and tell the athlete the contextExportedAt. Never read the export files yourself: every \
        tool answers in small tables, and \
        week_details, ride_templates and list_exercises give every id a plan needs. Validate a plan once with \
        validate_plan, fix it with patch_plan on the returned draft id and save it by that id with save_plan \
        only after the athlete's explicit go.
        """

    public let tools: CapybaraTools

    public init(tools: CapybaraTools) {
        self.tools = tools
    }

    // MARK: - Messages

    /// The reply to one incoming line, or nil for a notification, an empty line or a response.
    public func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let message = try? JSONValue.decode(Data(trimmed.utf8)) else {
            return Self.error(id: .null, code: -32700, message: "Parse error").encodedString()
        }
        guard case .object = message else {
            return Self.error(id: .null, code: -32600, message: "Invalid request").encodedString()
        }
        return handle(message)?.encodedString()
    }

    func handle(_ message: JSONValue) -> JSONValue? {
        guard let method = message["method"]?.stringValue else {
            // A response to a request we never send, or garbage with an id.
            guard let id = message["id"], message["result"] == nil, message["error"] == nil else { return nil }
            return Self.error(id: id, code: -32600, message: "Invalid request")
        }
        guard let id = message["id"] else { return nil }   // notification: nothing to answer
        let params = message["params"] ?? .object([:])
        switch method {
        case "initialize":
            return Self.result(id: id, initializeResult(params))
        case "ping":
            return Self.result(id: id, .object([:]))
        case "tools/list":
            return Self.result(id: id, .object(["tools": .array(CapybaraTools.tools.map { Self.toolValue($0) })]))
        case "tools/call":
            return callTool(id: id, params: params)
        default:
            return Self.error(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func initializeResult(_ params: JSONValue) -> JSONValue {
        let requested = params["protocolVersion"]?.stringValue ?? Self.latestProtocolVersion
        let version = Self.supportedProtocolVersions.contains(requested) ? requested : Self.latestProtocolVersion
        return .object([
            "protocolVersion": .string(version),
            "capabilities": .object(["tools": .object(["listChanged": false])]),
            "serverInfo": .object(["name": .string(Self.name), "version": .string(Self.version)]),
            "instructions": .string(Self.instructions)
        ])
    }

    private func callTool(id: JSONValue, params: JSONValue) -> JSONValue {
        guard let name = params["name"]?.stringValue else {
            return Self.error(id: id, code: -32602, message: "tools/call needs a tool name")
        }
        guard CapybaraTools.tools.contains(where: { $0.name == name }) else {
            return Self.error(id: id, code: -32602, message: "Unknown tool: \(name)")
        }
        do {
            let value = try tools.call(name, arguments: params["arguments"] ?? .object([:]))
            // Issue #620: the guide and format docs are Markdown, sent as they are rather than as a JSON string.
            var text = value.encodedString()
            if case .string(let markdown) = value { text = markdown }
            return Self.result(id: id, Self.toolResult(text, isError: false))
        } catch {
            // A tool failure is a result Claude reads, not a protocol error.
            return Self.result(id: id, Self.toolResult(error.message, isError: true))
        }
    }

    // MARK: - Encoding

    static func toolValue(_ tool: CapybaraTools.Tool) -> JSONValue {
        .object([
            "name": .string(tool.name),
            "description": .string(tool.description),
            "inputSchema": tool.inputSchema
        ])
    }

    static func toolResult(_ text: String, isError: Bool) -> JSONValue {
        .object([
            "content": .array([.object(["type": "text", "text": .string(text)])]),
            "isError": .bool(isError)
        ])
    }

    static func result(id: JSONValue, _ result: JSONValue) -> JSONValue {
        .object(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func error(id: JSONValue, code: Int, message: String) -> JSONValue {
        .object([
            "jsonrpc": "2.0", "id": id,
            "error": .object(["code": .integer(code), "message": .string(message)])
        ])
    }
}
