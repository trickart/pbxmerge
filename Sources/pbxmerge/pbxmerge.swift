import ArgumentParser
import Foundation
import PBXProjKit

@main
struct PBXMerge: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pbxmerge",
        abstract: "3-way merge for .pbxproj files",
        subcommands: [MergeCommand.self, ConfigCommand.self],
        defaultSubcommand: MergeCommand.self
    )
}

// MARK: - merge subcommand (default)

struct MergeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "merge",
        abstract: "Perform a 3-way merge of .pbxproj files",
        usage: "pbxmerge <base> <local> <remote> [<merged>]"
    )

    @Argument(help: "Common ancestor file")
    var base: String

    @Argument(help: "Current branch version (overwritten if merged is omitted)")
    var local: String

    @Argument(help: "Incoming branch version")
    var remote: String

    @Argument(help: "Output path (defaults to local)")
    var merged: String? = nil

    mutating func run() throws {
        let outputPath = merged ?? local

        // 1. Parse
        for (label, path) in [("base", base), ("local", local), ("remote", remote)] {
            guard FileManager.default.isReadableFile(atPath: path) else {
                fputs("pbxmerge: \(label): no such file: \(path)\n", stderr)
                throw ExitCode(2)
            }
        }

        func parseFile(_ path: String, role: String) throws -> PBXProj {
            do {
                return try PBXProj(url: URL(fileURLWithPath: path))
            } catch {
                fputs("pbxmerge: \(role): \(path): \(error)\n", stderr)
                throw ExitCode(2)
            }
        }

        let baseProj   = try parseFile(base,   role: "base")
        let localProj  = try parseFile(local,  role: "local")
        let remoteProj = try parseFile(remote, role: "remote")

        // 2. Auto-merge
        let result = mergePBX(base: baseProj, local: localProj, remote: remoteProj)

        // 3. Interactive resolution of conflicts
        var resolutions: [(id: String, value: PBXNode?)] = []
        var aborted = false

        for conflict in result.conflicts {
            guard !aborted else { break }

            printConflict(conflict)

            let canBoth = conflict.canMergeBoth
            let prompt = canBoth
                ? "  (l) Use local  (r) Use remote  (b) Use both  (q) Abort: "
                : "  (l) Use local  (r) Use remote  (q) Abort: "

            loop: while true {
                print(prompt, terminator: "")
                fflush(stdout)
                guard let line = readLine(strippingNewline: true)?.trimmingCharacters(in: .whitespaces).lowercased() else {
                    aborted = true
                    break loop
                }
                switch line {
                case "l":
                    resolutions.append((id: conflict.id, value: conflict.localValue))
                    break loop
                case "r":
                    resolutions.append((id: conflict.id, value: conflict.remoteValue))
                    break loop
                case "b" where canBoth:
                    let both = mergeBothNodes(base: conflict.baseValue,
                                             local: conflict.localValue!,
                                             remote: conflict.remoteValue!)
                    resolutions.append((id: conflict.id, value: both))
                    break loop
                case "q":
                    aborted = true
                    break loop
                default:
                    let hint = canBoth ? "l, r, b, or q" : "l, r, or q"
                    print("  Please enter \(hint).")
                }
            }
        }

        if aborted {
            throw ExitCode(1)
        }

        // 4. Build final proj and write
        let finalProj = buildFinalProj(autoMerged: result.autoMerged, resolutions: resolutions)
        do {
            try finalProj.write(to: URL(fileURLWithPath: outputPath))
        } catch {
            fputs("pbxmerge: write: \(outputPath): \(error)\n", stderr)
            throw ExitCode(2)
        }

        if !result.conflicts.isEmpty {
            throw ExitCode(0)
        }
    }

    // MARK: - Conflict display

    private func printConflict(_ conflict: MergeConflict) {
        let isa = isaOfConflict(conflict)
        print("\nConflict in \(conflict.id)\(isa.map { " (\($0))" } ?? ""):")
        print("  reason: \(conflict.reason)")

        func summarize(_ node: PBXNode?, label: String) {
            guard let node else {
                print("  [\(label)] <deleted>")
                return
            }
            switch node {
            case .dict(let d):
                let isa = isaOfNode(node) ?? "?"
                var shown = 0
                for entry in d.entries {
                    guard case .pair(let k, let v) = entry else { continue }
                    let key = k.value
                    let interesting: Set<String>
                    if isa.contains("FileReference") || isa.contains("Group") {
                        interesting = ["path", "name", "sourceTree"]
                    } else if isa.contains("BuildConfiguration") {
                        interesting = ["name"]
                    } else {
                        interesting = ["isa"]
                    }
                    if interesting.contains(key) {
                        if case .string(let s) = v {
                            print("  [\(label)] \(key) = \(s.quoted ? "\"\(s.value)\"" : s.value)")
                        }
                        shown += 1
                        if shown >= 5 { break }
                    }
                }
                if shown == 0 {
                    let lineCount = d.entries.filter { if case .pair = $0 { true } else { false } }.count
                    print("  [\(label)] isa = \(isa), \(lineCount) key(s)")
                }
            case .string(let s):
                print("  [\(label)] \(s.value)")
            case .array:
                print("  [\(label)] <array>")
            }
        }

        summarize(conflict.localValue, label: "local")
        summarize(conflict.remoteValue, label: "remote")
    }

    private func isaOfConflict(_ conflict: MergeConflict) -> String? {
        if let local = conflict.localValue { return isaOfNode(local) }
        return conflict.remoteValue.flatMap { isaOfNode($0) }
    }

    private func isaOfNode(_ node: PBXNode) -> String? {
        guard case .dict(let d) = node else { return nil }
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "isa" {
                if case .string(let s) = v { return s.value }
            }
        }
        return nil
    }
}

// MARK: - config subcommand

struct ConfigCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "config",
        abstract: "Print .gitconfig / .gitattributes setup snippets"
    )

    mutating func run() {
        print("""
        # .gitconfig
        [merge "pbxproj"]
        \tname = Xcode project file merge
        \tdriver = pbxmerge %O %A %B %A
        \ttrustExitCode = true

        [mergetool "pbxproj"]
        \tcmd = pbxmerge "$BASE" "$LOCAL" "$REMOTE" "$MERGED"
        \ttrustExitCode = true

        # .gitattributes
        *.pbxproj merge=pbxproj
        """
        )
    }
}
