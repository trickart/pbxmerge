import Testing
import Foundation
import PBXProjKit
@testable import MergeKit

@Suite("PBXMerge")
struct MergeTests {

    // MARK: - Helper

    /// Build a minimal PBXProj from a string of object entries (inside the objects dict).
    func makeProj(_ objectEntries: String, rootObject: String = "PROJ0001") throws -> PBXProj {
        let src = """
        // !$*UTF8*$!
        {
        \tarchiveVersion = 1;
        \tclasses = {
        \t};
        \tobjectVersion = 56;
        \tobjects = {
        \(objectEntries)
        \t};
        \trootObject = \(rootObject);
        }
        """
        return try PBXProj(string: src)
    }

    /// Extract the objects map from a PBXProj for inspection.
    func objectMap(_ proj: PBXProj) -> [String: PBXNode] {
        let root = proj.document.root
        for entry in root.entries {
            if case .pair(let key, let value) = entry, key.value == "objects" {
                if case .dict(let d) = value {
                    var map: [String: PBXNode] = [:]
                    for e in d.entries {
                        if case .pair(let k, let v) = e { map[k.value] = v }
                    }
                    return map
                }
            }
        }
        return [:]
    }

    // MARK: - Tests

    @Test func noConflictMerge() throws {
        let proj = try makeProj("""
        \t\tAABBCC01 = {isa = PBXFileReference; path = main.swift; };
        """)
        let result = mergePBX(base: proj, local: proj, remote: proj)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC01"] != nil)
    }

    @Test func localAddsObject() throws {
        let base = try makeProj("")
        let local = try makeProj("""
        \t\tAABBCC01 = {isa = PBXFileReference; path = local.swift; };
        """)
        let remote = try makeProj("")
        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC01"] != nil)
    }

    @Test func remoteAddsObject() throws {
        let base = try makeProj("")
        let local = try makeProj("")
        let remote = try makeProj("""
        \t\tAABBCC02 = {isa = PBXFileReference; path = remote.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC02"] != nil)
    }

    @Test func bothAddSameObject() throws {
        let base = try makeProj("")
        let both = try makeProj("""
        \t\tAABBCC03 = {isa = PBXFileReference; path = shared.swift; };
        """)
        let result = mergePBX(base: base, local: both, remote: both)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC03"] != nil)
    }

    @Test func bothAddDifferentContent_conflict() throws {
        let base = try makeProj("")
        let local = try makeProj("""
        \t\tAABBCC04 = {isa = PBXFileReference; path = localFile.swift; };
        """)
        let remote = try makeProj("""
        \t\tAABBCC04 = {isa = PBXFileReference; path = remoteFile.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].id == "AABBCC04")
    }

    @Test func localModifiesObject() throws {
        let base = try makeProj("""
        \t\tAABBCC05 = {isa = PBXFileReference; path = original.swift; };
        """)
        let local = try makeProj("""
        \t\tAABBCC05 = {isa = PBXFileReference; path = modified.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: base)
        #expect(result.conflicts.isEmpty)
        // local version should be in merged
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC05"] == objectMap(local)["AABBCC05"])
    }

    @Test func remoteModifiesObject() throws {
        let base = try makeProj("""
        \t\tAABBCC06 = {isa = PBXFileReference; path = original.swift; };
        """)
        let remote = try makeProj("""
        \t\tAABBCC06 = {isa = PBXFileReference; path = remoteModified.swift; };
        """)
        let result = mergePBX(base: base, local: base, remote: remote)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC06"] == objectMap(remote)["AABBCC06"])
    }

    @Test func bothModifySame() throws {
        let base = try makeProj("""
        \t\tAABBCC07 = {isa = PBXFileReference; path = original.swift; };
        """)
        let modified = try makeProj("""
        \t\tAABBCC07 = {isa = PBXFileReference; path = sameModification.swift; };
        """)
        let result = mergePBX(base: base, local: modified, remote: modified)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC07"] == objectMap(modified)["AABBCC07"])
    }

    @Test func bothModifyConflict() throws {
        let base = try makeProj("""
        \t\tAABBCC08 = {isa = PBXFileReference; path = original.swift; };
        """)
        let local = try makeProj("""
        \t\tAABBCC08 = {isa = PBXFileReference; path = localMod.swift; };
        """)
        let remote = try makeProj("""
        \t\tAABBCC08 = {isa = PBXFileReference; path = remoteMod.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].id == "AABBCC08")
        #expect(result.conflicts[0].localValue != nil)
        #expect(result.conflicts[0].remoteValue != nil)
    }

    @Test func bothDeleteObject() throws {
        let base = try makeProj("""
        \t\tAABBCC09 = {isa = PBXFileReference; path = toDelete.swift; };
        """)
        let result = mergePBX(base: base, local: try makeProj(""), remote: try makeProj(""))
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC09"] == nil)
    }

    @Test func localDeleteRemoteUnchanged() throws {
        let base = try makeProj("""
        \t\tAABBCC0A = {isa = PBXFileReference; path = toDelete.swift; };
        """)
        let local = try makeProj("")
        let result = mergePBX(base: base, local: local, remote: base)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC0A"] == nil)
    }

    @Test func remoteDeleteLocalUnchanged() throws {
        let base = try makeProj("""
        \t\tAABBCC0B = {isa = PBXFileReference; path = toDelete.swift; };
        """)
        let remote = try makeProj("")
        let result = mergePBX(base: base, local: base, remote: remote)
        #expect(result.conflicts.isEmpty)
        let map = objectMap(result.autoMerged)
        #expect(map["AABBCC0B"] == nil)
    }

    @Test func localModifyRemoteDeleteConflict() throws {
        let base = try makeProj("""
        \t\tAABBCC0C = {isa = PBXFileReference; path = original.swift; };
        """)
        let local = try makeProj("""
        \t\tAABBCC0C = {isa = PBXFileReference; path = localMod.swift; };
        """)
        let remote = try makeProj("")
        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].id == "AABBCC0C")
        #expect(result.conflicts[0].localValue != nil)
        #expect(result.conflicts[0].remoteValue == nil)
    }

    @Test func localDeleteRemoteModifyConflict() throws {
        let base = try makeProj("""
        \t\tAABBCC0D = {isa = PBXFileReference; path = original.swift; };
        """)
        let local = try makeProj("")
        let remote = try makeProj("""
        \t\tAABBCC0D = {isa = PBXFileReference; path = remoteMod.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].id == "AABBCC0D")
        #expect(result.conflicts[0].localValue == nil)
        #expect(result.conflicts[0].remoteValue != nil)
    }

    @Test func isaSortingAndSectionComments() throws {
        let proj = try makeProj("""
        \t\tZZZZZZ01 = {isa = PBXFileReference; path = main.swift; };
        \t\tAAAA0001 = {isa = PBXBuildFile; fileRef = ZZZZZZ01; };
        """)
        let result = mergePBX(base: proj, local: proj, remote: proj)
        #expect(result.conflicts.isEmpty)
        let encoded = result.autoMerged.encode()
        // PBXBuildFile section should appear before PBXFileReference section
        let buildRange = encoded.range(of: "Begin PBXBuildFile section")
        let fileRange = encoded.range(of: "Begin PBXFileReference section")
        #expect(buildRange != nil)
        #expect(fileRange != nil)
        if let br = buildRange, let fr = fileRange {
            #expect(br.lowerBound < fr.lowerBound)
        }
    }

    @Test func bothModify_autoMergesChildArrays() throws {
        // Both sides add a different child to the same group — should auto-merge (no conflict).
        let base = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, ); };
        \t\tAA02 = { isa = PBXFileReference; path = base.swift; };
        """)
        let local = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, ); };
        \t\tAA02 = { isa = PBXFileReference; path = base.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = local.swift; };
        """)
        let remote = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA04, ); };
        \t\tAA02 = { isa = PBXFileReference; path = base.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = remote.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)

        // AA01 should auto-merge (no conflict) via tryDeepMergeDict
        #expect(!result.conflicts.contains(where: { $0.id == "AA01" }))

        // Merged AA01.children should contain all three UUIDs
        let map = objectMap(result.autoMerged)
        guard case .dict(let d) = map["AA01"] else {
            Issue.record("expected dict for AA01")
            return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array")
            return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        #expect(uuids.contains("AA02"))
        #expect(uuids.contains("AA03"))
        #expect(uuids.contains("AA04"))
    }

    @Test func bothDeleteDifferentChildren_autoMerges() throws {
        // Local deletes AA02, remote deletes AA03 from the same group — auto-merge, no conflict.
        let base = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, AA04, ); };
        \t\tAA02 = { isa = PBXFileReference; path = fileA.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = fileC.swift; };
        """)
        let local = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA03, AA04, ); };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = fileC.swift; };
        """)
        let remote = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA04, ); };
        \t\tAA02 = { isa = PBXFileReference; path = fileA.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = fileC.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)

        // No conflict for AA01
        #expect(!result.conflicts.contains(where: { $0.id == "AA01" }))

        // Merged AA01.children should only contain AA04
        let map = objectMap(result.autoMerged)
        guard case .dict(let d) = map["AA01"] else {
            Issue.record("expected dict for AA01")
            return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array")
            return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        #expect(!uuids.contains("AA02"))
        #expect(!uuids.contains("AA03"))
        #expect(uuids.contains("AA04"))
    }

    @Test func bothDelete_bothOptionAppliesDeletions() throws {
        // mergeBothNodes(base:local:remote:) correctly applies deletions via tryDeepMergeDict.
        // Local deletes AA02, remote deletes AA03; base is the dict for AA01.
        let baseSrc = """
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, AA04, ); };
        """
        let localSrc = """
        \t\tAA01 = { isa = PBXGroup; children = (AA03, AA04, ); };
        """
        let remoteSrc = """
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA04, ); };
        """
        let baseProj  = try makeProj(baseSrc)
        let localProj = try makeProj(localSrc)
        let remoteProj = try makeProj(remoteSrc)

        let baseNode   = objectMap(baseProj)["AA01"]!
        let localNode  = objectMap(localProj)["AA01"]!
        let remoteNode = objectMap(remoteProj)["AA01"]!

        let merged = mergeBothNodes(base: baseNode, local: localNode, remote: remoteNode)

        guard case .dict(let d) = merged else {
            Issue.record("expected dict")
            return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array")
            return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        // Both deletions must be honoured — only AA04 survives
        #expect(!uuids.contains("AA02"))
        #expect(!uuids.contains("AA03"))
        #expect(uuids.contains("AA04"))
    }

    @Test func bothDelete_commentsOnUUIDs_autoMerges() throws {
        // Same scenario as bothDeleteDifferentChildren_autoMerges, but array elements
        // carry /* comment */ annotations. Remote also changes the comment on AA02,
        // simulating a file rename. elementsMatch must ignore comments so the deletion
        // of AA02 (local) and AA03 (remote) is correctly detected and AA02 is NOT
        // re-added because its comment changed.
        let base = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02 /* fileA.swift */, AA03 /* fileB.swift */, AA04 /* fileC.swift */, ); };
        \t\tAA02 = { isa = PBXFileReference; path = fileA.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = fileC.swift; };
        """)
        let local = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA03 /* fileB.swift */, AA04 /* fileC.swift */, ); };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = fileC.swift; };
        """)
        // Remote keeps AA02 but updates its comment (e.g. file renamed) and deletes AA03.
        let remote = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02 /* renamedA.swift */, AA04 /* fileC.swift */, ); };
        \t\tAA02 = { isa = PBXFileReference; path = renamedA.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = fileC.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)

        #expect(!result.conflicts.contains(where: { $0.id == "AA01" }))

        let map = objectMap(result.autoMerged)
        guard case .dict(let d) = map["AA01"] else {
            Issue.record("expected dict for AA01"); return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array"); return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        // Local deleted AA02, remote deleted AA03 — only AA04 survives.
        #expect(!uuids.contains("AA02"))
        #expect(!uuids.contains("AA03"))
        #expect(uuids.contains("AA04"))
    }

    @Test func remoteOnlyRenamesComment_commentPreserved() throws {
        // base / local: AA02 /* fileA.swift */
        // remote:       AA02 /* renamedA.swift */  (only remote changed the comment)
        // Expected: merged result uses remote's comment "renamedA.swift".
        let base = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02 /* fileA.swift */, AA03 /* fileB.swift */, ); };
        \t\tAA02 = { isa = PBXFileReference; path = fileA.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        """)
        let local = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02 /* fileA.swift */, AA03 /* fileB.swift */, ); };
        \t\tAA02 = { isa = PBXFileReference; path = fileA.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        """)
        let remote = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02 /* renamedA.swift */, AA03 /* fileB.swift */, ); };
        \t\tAA02 = { isa = PBXFileReference; path = renamedA.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = fileB.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)

        #expect(!result.conflicts.contains(where: { $0.id == "AA01" }))

        let map = objectMap(result.autoMerged)
        guard case .dict(let d) = map["AA01"] else {
            Issue.record("expected dict for AA01"); return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array"); return
        }
        // Find AA02's element and verify its comment was updated to remote's value.
        let aa02elem = arr.elements.first {
            if case .string(let s) = $0.value { return s.value == "AA02" }
            return false
        }
        guard let elem = aa02elem, case .string(let s) = elem.value else {
            Issue.record("AA02 not found in merged children"); return
        }
        #expect(s.comment == "renamedA.swift")
    }

    @Test func bothDelete_nonArrayConflict_bothOptionAppliesDeletions() throws {
        // PBXGroup has both `children` (array) and `name` (string).
        // Both sides change `name` differently, which would make tryDeepMergeDict
        // return nil (conflict). forceDeepMergeDict must still 3-way merge the
        // children array so deletions are honoured.
        let baseSrc = """
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, AA04, ); name = Sources; };
        """
        let localSrc = """
        \t\tAA01 = { isa = PBXGroup; children = (AA03, AA04, ); name = LocalSrc; };
        """
        let remoteSrc = """
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA04, ); name = RemoteSrc; };
        """
        let baseProj   = try makeProj(baseSrc)
        let localProj  = try makeProj(localSrc)
        let remoteProj = try makeProj(remoteSrc)

        let baseNode   = objectMap(baseProj)["AA01"]!
        let localNode  = objectMap(localProj)["AA01"]!
        let remoteNode = objectMap(remoteProj)["AA01"]!

        let merged = mergeBothNodes(base: baseNode, local: localNode, remote: remoteNode)

        guard case .dict(let d) = merged else {
            Issue.record("expected dict"); return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array"); return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        // Local deleted AA02, remote deleted AA03 — only AA04 survives.
        #expect(!uuids.contains("AA02"))
        #expect(!uuids.contains("AA03"))
        #expect(uuids.contains("AA04"))
    }

    @Test func bothAdd_orderPreserved_remoteInsertsInMiddle() throws {
        // base:   [AA02, AA03, AA04]
        // local:  [AA02, AA03, AA04, AA05]   ← AA05 appended at end
        // remote: [AA02, AA06, AA03, AA04]   ← AA06 inserted between AA02 and AA03
        // expected: [AA02, AA06, AA03, AA04, AA05]
        let base = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, AA04, ); };
        \t\tAA02 = { isa = PBXFileReference; path = a.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = b.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = c.swift; };
        """)
        let local = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, AA04, AA05, ); };
        \t\tAA02 = { isa = PBXFileReference; path = a.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = b.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = c.swift; };
        \t\tAA05 = { isa = PBXFileReference; path = d.swift; };
        """)
        let remote = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA06, AA03, AA04, ); };
        \t\tAA02 = { isa = PBXFileReference; path = a.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = b.swift; };
        \t\tAA04 = { isa = PBXFileReference; path = c.swift; };
        \t\tAA06 = { isa = PBXFileReference; path = e.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)

        #expect(!result.conflicts.contains(where: { $0.id == "AA01" }))

        let map = objectMap(result.autoMerged)
        guard case .dict(let d) = map["AA01"] else {
            Issue.record("expected dict for AA01"); return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array"); return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        #expect(uuids == ["AA02", "AA06", "AA03", "AA04", "AA05"])
    }

    @Test func bothAdd_orderPreserved_localInsertsInMiddle() throws {
        // base:   [AA02, AA03]
        // local:  [AA07, AA02, AA03]   ← AA07 inserted before AA02 (prepended)
        // remote: [AA02, AA03, AA08]   ← AA08 appended at end
        // expected: [AA07, AA02, AA03, AA08]
        let base = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, ); };
        \t\tAA02 = { isa = PBXFileReference; path = a.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = b.swift; };
        """)
        let local = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA07, AA02, AA03, ); };
        \t\tAA02 = { isa = PBXFileReference; path = a.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = b.swift; };
        \t\tAA07 = { isa = PBXFileReference; path = f.swift; };
        """)
        let remote = try makeProj("""
        \t\tAA01 = { isa = PBXGroup; children = (AA02, AA03, AA08, ); };
        \t\tAA02 = { isa = PBXFileReference; path = a.swift; };
        \t\tAA03 = { isa = PBXFileReference; path = b.swift; };
        \t\tAA08 = { isa = PBXFileReference; path = g.swift; };
        """)
        let result = mergePBX(base: base, local: local, remote: remote)

        #expect(!result.conflicts.contains(where: { $0.id == "AA01" }))

        let map = objectMap(result.autoMerged)
        guard case .dict(let d) = map["AA01"] else {
            Issue.record("expected dict for AA01"); return
        }
        var childrenNode: PBXNode? = nil
        for entry in d.entries {
            if case .pair(let k, let v) = entry, k.value == "children" { childrenNode = v }
        }
        guard case .array(let arr) = childrenNode else {
            Issue.record("expected children array"); return
        }
        let uuids = arr.elements.compactMap { elem -> String? in
            if case .string(let s) = elem.value { return s.value }
            return nil
        }
        #expect(uuids == ["AA07", "AA02", "AA03", "AA08"])
    }

    @Test func buildFinalProj_newUUID_appearsInsideCorrectSection() throws {
        // Regression: local deleted BASE0001, remote modified it.
        // User picks remote. BASE0001 must appear inside /* Begin PBXFileReference section */,
        // not appended after /* End … section */ as bare text.
        let base = try makeProj("""
        \t\tBASE0001 /* original.swift */ = {isa = PBXFileReference; path = original.swift; };
        """)
        let local  = try makeProj("")  // local deleted the UUID
        let remote = try makeProj("""
        \t\tBASE0001 /* modified.swift */ = {isa = PBXFileReference; path = modified.swift; };
        """)

        let result = mergePBX(base: base, local: local, remote: remote)
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].id == "BASE0001")
        #expect(result.conflicts[0].localValue == nil)
        #expect(result.conflicts[0].remoteValue != nil)

        // User picks remote's value
        let resolutions = [(id: "BASE0001", value: result.conflicts[0].remoteValue)]
        let finalProj = buildFinalProj(autoMerged: result.autoMerged, resolutions: resolutions)
        let encoded = finalProj.encode()

        // UUID must exist in the output
        guard let uuidRange = encoded.range(of: "BASE0001") else {
            Issue.record("BASE0001 not found in output")
            return
        }
        // UUID must appear between Begin and End section comments
        guard let beginRange = encoded.range(of: "/* Begin PBXFileReference section */"),
              let endRange   = encoded.range(of: "/* End PBXFileReference section */") else {
            Issue.record("PBXFileReference section comments not found")
            return
        }
        #expect(uuidRange.lowerBound > beginRange.lowerBound,
                "BASE0001 must appear after /* Begin PBXFileReference section */")
        #expect(uuidRange.lowerBound < endRange.lowerBound,
                "BASE0001 must appear before /* End PBXFileReference section */")
    }

    @Test func fixtureBasedMerge() throws {
        guard let url = Bundle.module.url(
            forResource: "Fixture", withExtension: "pbxproj", subdirectory: "Fixtures"
        ) else {
            Issue.record("Could not find Fixture.pbxproj")
            return
        }
        let proj = try PBXProj(url: url)
        let result = mergePBX(base: proj, local: proj, remote: proj)
        #expect(result.conflicts.isEmpty)
    }
}
