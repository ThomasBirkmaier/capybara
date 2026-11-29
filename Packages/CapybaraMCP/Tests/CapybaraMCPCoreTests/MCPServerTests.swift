import CapybaraMCPCore
import Foundation
import Testing

@Suite("MCP protocol (#524)")
struct MCPServerTests {

    private func server() throws -> MCPServer {
        MCPServer(tools: ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder()))
    }

    private func reply(_ server: MCPServer, _ line: String) throws -> JSONValue {
        let text = try #require(server.handle(line: line))
        return try JSONValue.decode(Data(text.utf8))
    }

    @Test("initialize echoes a known protocol version and names the server")
    func sr_2c294318_ak_pxzp_initialize() throws {
        let server = try server()
        let answer = try reply(server, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)
        #expect(answer["id"]?.intValue == 1)
        #expect(answer["result"]?["protocolVersion"]?.stringValue == "2025-03-26")
        #expect(answer["result"]?["serverInfo"]?["name"]?.stringValue == "capybara")
        #expect(answer["result"]?["capabilities"]?["tools"] != nil)
        let future = try reply(server, #"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)
        #expect(future["result"]?["protocolVersion"]?.stringValue == MCPServer.latestProtocolVersion)
    }

    @Test("Notifications and empty lines get no reply; ping gets an empty result")
    func sr_2c294318_ak_pxzp_notifications() throws {
        let server = try server()
        #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(server.handle(line: "   ") == nil)
        let ping = try reply(server, #"{"jsonrpc":"2.0","id":"a","method":"ping"}"#)
        #expect(ping["id"]?.stringValue == "a")
        #expect(ping["result"] == .object([:]))
    }

    @Test("tools/list offers every tool with an object schema")
    func sr_2c294318_ak_pzhh_listTools() throws {
        let answer = try reply(try server(), #"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)
        guard case .array(let tools)? = answer["result"]?["tools"] else {
            Issue.record("no tools")
            return
        }
        let names = tools.compactMap { $0["name"]?.stringValue }
        #expect(names == CapybaraTools.tools.map(\.name))
        #expect(names.contains("save_plan"))
        #expect(tools.allSatisfy { $0["inputSchema"]?["type"]?.stringValue == "object" })
    }

    @Test("tools/call returns the answer as JSON text")
    func sr_2c294318_ak_pzhh_callTool() throws {
        let line = #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_exercises","arguments":{"query":"pull"}}}"#
        let answer = try reply(try server(), line)
        #expect(answer["result"]?["isError"]?.boolValue == false)
        guard case .array(let content)? = answer["result"]?["content"], let text = content.first?["text"]?.stringValue else {
            Issue.record("no content")
            return
        }
        let payload = try JSONValue.decode(Data(text.utf8))
        #expect(payload["count"]?.intValue == 1)
    }

    @Test("A failing tool is a result with isError, an unknown one a protocol error")
    func sr_2c294318_ak_pcb0_toolErrors() throws {
        let server = try server()
        let failing = #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"exercise_history","arguments":{"exercise":"Deadlift"}}}"#
        let answer = try reply(server, failing)
        #expect(answer["result"]?["isError"]?.boolValue == true)
        let unknown = try reply(server, #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"drop_tables"}}"#)
        #expect(unknown["error"]?["code"]?.intValue == -32602)
    }

    @Test("Unknown methods and broken JSON are JSON-RPC errors")
    func sr_2c294318_ak_pcb0_protocolErrors() throws {
        let server = try server()
        let unknown = try reply(server, #"{"jsonrpc":"2.0","id":7,"method":"resources/list"}"#)
        #expect(unknown["error"]?["code"]?.intValue == -32601)
        let batch = try reply(server, "[1, 2]")
        #expect(batch["error"]?["code"]?.intValue == -32600)
        let broken = try reply(server, "{not json")
        #expect(broken["error"]?["code"]?.intValue == -32700)
        #expect(broken["id"] == .null)
    }
}
