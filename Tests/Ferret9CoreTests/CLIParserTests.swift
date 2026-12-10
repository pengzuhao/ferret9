import Ferret9Core
import Foundation
import Testing

@Suite("CLIParser Tests")
struct CLIParserTests {
    @Test("Flags after -- belong to target command and are never stolen by Ferret9")
    func doesNotStealTargetFlagsAfterDoubleDash() throws {
        let parsed = try CLIParser.parse([
            "run", "--reviewed", "--timeout", "45", "prod-k8s", "--",
            "kubectl", "get", "pods", "--reviewed", "--socket", "/tmp/other.sock",
        ])
        #expect(parsed.socketPath == Ferret9Paths.socket)
        #expect(parsed.command == .run(
            name: "prod-k8s",
            reviewed: true,
            timeoutSeconds: 45,
            command: ["kubectl", "get", "pods", "--reviewed", "--socket", "/tmp/other.sock"]
        ))
    }

    @Test("Global --socket before subcommand is parsed properly")
    func globalSocketOption() throws {
        let parsed = try CLIParser.parse(["--socket", "/tmp/custom.sock", "list"])
        #expect(parsed.socketPath == "/tmp/custom.sock")
        #expect(parsed.command == .list)

        let eqParsed = try CLIParser.parse(["--socket=/tmp/eq.sock", "doctor"])
        #expect(eqParsed.socketPath == "/tmp/eq.sock")
        #expect(eqParsed.command == .doctor)
    }

    @Test("Replace supports optional --candidate")
    func replaceCandidate() throws {
        let parsed = try CLIParser.parse(["replace", "--candidate", "config-prod", "my-ali", "/tmp/new.json"])
        #expect(parsed.command == .replaceFile(name: "my-ali", path: "/tmp/new.json", candidate: "config-prod"))
    }

    @Test("Help and version flags")
    func helpAndVersion() throws {
        #expect(try CLIParser.parse([]).command == .help)
        #expect(try CLIParser.parse(["--help"]).command == .help)
        #expect(try CLIParser.parse(["--version"]).command == .version)
    }
}
