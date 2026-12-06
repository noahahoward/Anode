import Foundation
import PowerKit

// `anode`: the command inside Anode.app. A client of the app's local API and nothing more: it opens the private socket, sends
// one request, prints the answer. It never starts Anode, never asks for a password and never touches Anode's files.
//
// ANODE_API_SOCKET names another socket, for trying it against a copy of Anode that is not this account's own.

let socketPath = ProcessInfo.processInfo.environment["ANODE_API_SOCKET"]
    ?? LocalAPI.socketPath(support: NSHomeDirectory() + "/Library/Application Support/Anode")

func send(_ call: LocalAPICall) -> Result<LocalAPIClient.Reply, LocalAPIClient.Failure> {
    LocalAPIClient.send(method: call.method, path: call.path, body: call.body, socketPath: socketPath)
}

func say(_ text: String, to handle: FileHandle) { handle.write(Data((text + "\n").utf8)) }

switch LocalAPICLI.parse(Array(CommandLine.arguments.dropFirst())) {
case .failure(let e):
    say(e.usage, to: .standardError)
    exit(2)
case .success(.help(let text)):
    say(text, to: .standardOutput)
case .success(.call(let call)):
    let outcome = LocalAPICLI.outcome(for: send(call))
    if let out = outcome.out { say(out, to: .standardOutput) }
    if let err = outcome.err { say(err, to: .standardError) }
    exit(outcome.exitCode)
case .success(.mcp):
    // One JSON-RPC message a line, until the client closes the pipe.
    while let line = readLine() {
        if let reply = LocalAPIMCP.respond(to: line, call: send) {
            say(reply, to: .standardOutput)
        }
    }
}
