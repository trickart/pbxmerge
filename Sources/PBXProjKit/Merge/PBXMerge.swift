// MARK: - Public types

public struct MergeConflict: Sendable {
    public let id: String
    public let reason: String
    public let baseValue: PBXNode?
    public let localValue: PBXNode?
    public let remoteValue: PBXNode?

    public init(id: String, reason: String, baseValue: PBXNode?, localValue: PBXNode?, remoteValue: PBXNode?) {
        self.id = id
        self.reason = reason
        self.baseValue = baseValue
        self.localValue = localValue
        self.remoteValue = remoteValue
    }

    /// True when both values are dicts — "use both" deep-merge is applicable.
    public var canMergeBoth: Bool {
        guard let l = localValue, let r = remoteValue else { return false }
        if case .dict = l, case .dict = r { return true }
        return false
    }
}

public struct MergeResult: Sendable {
    /// Auto-resolved merge; conflict sites are filled with the local value.
    public let autoMerged: PBXProj
    /// Conflicts that require user resolution.
    public let conflicts: [MergeConflict]
}

// MARK: - Entry point

public func mergePBX(base: PBXProj, local: PBXProj, remote: PBXProj) -> MergeResult {
    let (rootDict, conflicts) = buildRootDict(
        base: base.document.root,
        local: local.document.root,
        remote: remote.document.root
    )
    let doc = PBXDocument(header: local.document.header, root: rootDict)
    return MergeResult(autoMerged: PBXProj(document: doc), conflicts: conflicts)
}

// MARK: - Object-map helpers

/// Build a plain [String: PBXNode] from a dict's entries, skipping comments/blankLines.
private func extractObjectMap(_ dict: PBXDict) -> [String: PBXNode] {
    var map: [String: PBXNode] = [:]
    for entry in dict.entries {
        if case .pair(let key, let value) = entry {
            map[key.value] = value
        }
    }
    return map
}

/// Build a [uuid: comment?] map by walking entries directly so we can see PBXString.comment.
private func buildKeyAnnotationMap(_ dict: PBXDict) -> [String: String?] {
    var map: [String: String?] = [:]
    for entry in dict.entries {
        if case .pair(let key, _) = entry {
            map[key.value] = key.comment
        }
    }
    return map
}

// MARK: - isa helper

private func isaOf(_ node: PBXNode) -> String? {
    guard case .dict(let d) = node else { return nil }
    for entry in d.entries {
        if case .pair(let key, let value) = entry, key.value == "isa" {
            if case .string(let s) = value { return s.value }
        }
    }
    return nil
}

// MARK: - Single-entry merge (truth table)

private func mergeValue(
    id: String,
    base: PBXNode?,
    local: PBXNode?,
    remote: PBXNode?
) -> (merged: PBXNode?, conflict: MergeConflict?) {
    switch (base, local, remote) {
    // Both nil (shouldn't happen, but trivial)
    case (nil, nil, nil):
        return (nil, nil)

    // base == nil: both added
    case (nil, let l?, nil):
        return (l, nil)                               // local added
    case (nil, nil, let r?):
        return (r, nil)                               // remote added
    case (nil, let l?, let r?):
        if l == r {
            return (l, nil)                           // both added same
        }
        let conflict = MergeConflict(id: id, reason: "both added with different content",
                                     baseValue: nil, localValue: l, remoteValue: r)
        return (l, conflict)                          // fill with local

    // base present, both deleted
    case (_?, nil, nil):
        return (nil, nil)

    // base present, local deleted, remote unchanged
    case (let b?, nil, let r?):
        if b == r {
            return (nil, nil)                         // local deleted, remote unchanged
        }
        let conflict = MergeConflict(id: id, reason: "deleted locally, modified remotely",
                                     baseValue: b, localValue: nil, remoteValue: r)
        return (nil, conflict)

    // base present, remote deleted, local unchanged
    case (let b?, let l?, nil):
        if b == l {
            return (nil, nil)                         // remote deleted, local unchanged
        }
        let conflict = MergeConflict(id: id, reason: "modified locally, deleted remotely",
                                     baseValue: b, localValue: l, remoteValue: nil)
        return (l, conflict)

    // base, local, remote all present
    case (let b?, let l?, let r?):
        if l == r { return (l, nil) }                 // both same (or both unchanged)
        if b == l { return (r, nil) }                 // only remote changed
        if b == r { return (l, nil) }                 // only local changed
        // both changed differently — try key-level deep merge first
        if case .dict(let bd) = b, case .dict(let ld) = l, case .dict(let rd) = r,
           let merged = tryDeepMergeDict(base: bd, local: ld, remote: rd) {
            return (.dict(merged), nil)
        }
        let conflict = MergeConflict(id: id, reason: "both modified",
                                     baseValue: b, localValue: l, remoteValue: r)
        return (l, conflict)
    }
}

// MARK: - Merge all objects

private func mergeObjectMaps(
    base: [String: PBXNode],
    local: [String: PBXNode],
    remote: [String: PBXNode]
) -> (merged: [String: PBXNode], conflicts: [MergeConflict]) {
    let allIDs = Set(base.keys).union(local.keys).union(remote.keys)
    var merged: [String: PBXNode] = [:]
    var conflicts: [MergeConflict] = []

    for id in allIDs {
        let (node, conflict) = mergeValue(id: id,
                                          base: base[id],
                                          local: local[id],
                                          remote: remote[id])
        if let node { merged[id] = node }
        if let conflict { conflicts.append(conflict) }
    }
    return (merged, conflicts)
}

// MARK: - Build sorted objects dict with section comments

private func buildObjectsDict(
    _ mergedMap: [String: PBXNode],
    localDict: PBXDict,
    remoteDict: PBXDict
) -> PBXDict {
    // Collect key annotations from local, fall back to remote
    let localAnnotations = buildKeyAnnotationMap(localDict)
    let remoteAnnotations = buildKeyAnnotationMap(remoteDict)

    func annotation(for uuid: String) -> String? {
        if let c = localAnnotations[uuid] { return c }
        return remoteAnnotations[uuid] ?? nil
    }

    // Sort by (isa, uuid)
    let sorted = mergedMap.sorted { a, b in
        let isaA = isaOf(a.value) ?? ""
        let isaB = isaOf(b.value) ?? ""
        if isaA != isaB { return isaA < isaB }
        return a.key < b.key
    }

    var entries: [PBXDictEntry] = []
    var currentIsa: String? = nil

    for (uuid, node) in sorted {
        let isa = isaOf(node) ?? ""
        if isa != currentIsa {
            if let prev = currentIsa {
                entries.append(.comment(" End \(prev) section "))
                entries.append(.blankLine)
            } else {
                entries.append(.blankLine)   // first blank line after "objects = {"
            }
            entries.append(.comment(" Begin \(isa) section "))
            currentIsa = isa
        }
        let key = PBXString(value: uuid, quoted: false, comment: annotation(for: uuid) ?? nil)
        entries.append(.pair(key: key, value: node))
    }

    // Close last section (no trailing blankLine; encoder adds \n\t})
    if let last = currentIsa {
        entries.append(.comment(" End \(last) section "))
    }

    return PBXDict(entries: entries, format: .multiline)
}

// MARK: - Build root dict

private func buildRootDict(
    base: PBXDict,
    local: PBXDict,
    remote: PBXDict
) -> (dict: PBXDict, conflicts: [MergeConflict]) {
    let baseMap = extractObjectMap(base)
    let localMap = extractObjectMap(local)
    let remoteMap = extractObjectMap(remote)

    var allConflicts: [MergeConflict] = []
    var mergedRootMap: [String: PBXNode] = [:]

    // Merge each root-level key using BASE key order, then add new keys
    var processedKeys = Set<String>()

    // Walk base key order first
    for entry in base.entries {
        guard case .pair(let key, _) = entry else { continue }
        let k = key.value
        processedKeys.insert(k)

        if k == "objects" {
            // handled separately below
            continue
        }

        if k == "rootObject" {
            // Always take local
            mergedRootMap[k] = localMap[k] ?? baseMap[k]
            continue
        }

        let (node, conflict) = mergeValue(id: k, base: baseMap[k], local: localMap[k], remote: remoteMap[k])
        if let node { mergedRootMap[k] = node }
        if let conflict { allConflicts.append(conflict) }
    }

    // New keys in local or remote (not in base)
    let newKeys = Set(localMap.keys).union(remoteMap.keys).subtracting(processedKeys).subtracting(["objects"])
    for k in newKeys.sorted() {
        if k == "objects" { continue }
        let (node, conflict) = mergeValue(id: k, base: nil, local: localMap[k], remote: remoteMap[k])
        if let node { mergedRootMap[k] = node }
        if let conflict { allConflicts.append(conflict) }
    }

    // Merge objects dict
    let baseObjects = objectsDict(from: base)
    let localObjects = objectsDict(from: local)
    let remoteObjects = objectsDict(from: remote)

    let baseObjMap = extractObjectMap(baseObjects)
    let localObjMap = extractObjectMap(localObjects)
    let remoteObjMap = extractObjectMap(remoteObjects)

    let (mergedObjMap, objConflicts) = mergeObjectMaps(base: baseObjMap, local: localObjMap, remote: remoteObjMap)
    allConflicts.append(contentsOf: objConflicts)

    let mergedObjectsDict = buildObjectsDict(mergedObjMap, localDict: localObjects, remoteDict: remoteObjects)

    // Reconstruct root entries in BASE key order
    var rootEntries: [PBXDictEntry] = []
    processedKeys = []

    for entry in base.entries {
        switch entry {
        case .comment(let t):
            rootEntries.append(.comment(t))
        case .blankLine:
            rootEntries.append(.blankLine)
        case .pair(let key, _):
            let k = key.value
            processedKeys.insert(k)
            if k == "objects" {
                rootEntries.append(.pair(key: key, value: .dict(mergedObjectsDict)))
            } else if let node = mergedRootMap[k] {
                rootEntries.append(.pair(key: key, value: node))
            }
        }
    }

    // Append new root keys not in base
    for k in newKeys.sorted() {
        if let node = mergedRootMap[k] {
            rootEntries.append(.pair(key: PBXString(value: k), value: node))
        }
    }

    // If objects key wasn't in base (unusual), append it
    if !processedKeys.contains("objects") {
        rootEntries.append(.pair(key: PBXString(value: "objects"), value: .dict(mergedObjectsDict)))
    }

    return (PBXDict(entries: rootEntries, format: .multiline), allConflicts)
}

// MARK: - Helpers

private func objectsDict(from root: PBXDict) -> PBXDict {
    for entry in root.entries {
        if case .pair(let key, let value) = entry, key.value == "objects" {
            if case .dict(let d) = value { return d }
        }
    }
    return PBXDict()
}

// MARK: - Apply resolutions after interactive conflict resolution

/// Apply user resolutions (uuid -> chosen PBXNode?) onto an autoMerged PBXProj.
public func buildFinalProj(autoMerged: PBXProj, resolutions: [(id: String, value: PBXNode?)]) -> PBXProj {
    guard !resolutions.isEmpty else { return autoMerged }

    let root = autoMerged.document.root
    // Find objects dict index
    guard let objIdx = root.entries.firstIndex(where: {
        if case .pair(let k, _) = $0 { return k.value == "objects" }
        return false
    }) else { return autoMerged }

    guard case .pair(let objKey, .dict(let objDict)) = root.entries[objIdx] else { return autoMerged }

    let resMap = Dictionary(resolutions.map { ($0.id, $0.value) }, uniquingKeysWith: { a, _ in a })

    // Build the final (key, node) list by applying resolutions to existing entries.
    var finalPairs: [(key: PBXString, node: PBXNode)] = []
    for entry in objDict.entries {
        guard case .pair(let key, let value) = entry else { continue }
        let uuid = key.value
        if let chosen = resMap[uuid] {
            if let node = chosen {
                finalPairs.append((key: key, node: node))  // replaced
            }
            // else: deleted — skip
        } else {
            finalPairs.append((key: key, node: value))     // unchanged
        }
    }

    // Add entries for UUIDs not present in autoMerged's objects dict
    // (occurs when local deleted a UUID that remote modified, and the user picks remote).
    // These are inserted via rebuildObjectsDict so they land inside the correct section.
    let existingUUIDs = Set(finalPairs.map { $0.key.value })
    for (id, value) in resolutions {
        if !existingUUIDs.contains(id), let node = value {
            finalPairs.append((key: PBXString(value: id), node: node))
        }
    }

    // Rebuild the objects dict with properly sorted entries and section comments.
    let newObjDict = rebuildObjectsDict(finalPairs)

    // Reconstruct root
    var newRoot = root
    newRoot.entries[objIdx] = .pair(key: objKey, value: .dict(newObjDict))

    // Apply root-level key resolutions (archiveVersion etc.)
    for (id, value) in resolutions {
        if let idx = newRoot.entries.firstIndex(where: {
            if case .pair(let k, _) = $0 { return k.value == id }
            return false
        }) {
            if let node = value {
                if case .pair(let k, _) = newRoot.entries[idx] {
                    newRoot.entries[idx] = .pair(key: k, value: node)
                }
            } else {
                newRoot.entries.remove(at: idx)
            }
        }
    }

    let doc = PBXDocument(header: autoMerged.document.header, root: newRoot)
    return PBXProj(document: doc)
}

/// Rebuild an objects dict from a flat (key, node) list, inserting section comments
/// in the same format used by buildObjectsDict (sorted by isa then uuid).
private func rebuildObjectsDict(_ pairs: [(key: PBXString, node: PBXNode)]) -> PBXDict {
    let sorted = pairs.sorted { a, b in
        let isaA = isaOf(a.node) ?? ""
        let isaB = isaOf(b.node) ?? ""
        if isaA != isaB { return isaA < isaB }
        return a.key.value < b.key.value
    }

    var entries: [PBXDictEntry] = []
    var currentIsa: String? = nil

    for item in sorted {
        let isa = isaOf(item.node) ?? ""
        if isa != currentIsa {
            if let prev = currentIsa {
                entries.append(.comment(" End \(prev) section "))
                entries.append(.blankLine)
            } else {
                entries.append(.blankLine)
            }
            entries.append(.comment(" Begin \(isa) section "))
            currentIsa = isa
        }
        entries.append(.pair(key: item.key, value: item.node))
    }

    if let last = currentIsa {
        entries.append(.comment(" End \(last) section "))
    }

    return PBXDict(entries: entries, format: .multiline)
}

// MARK: - Key-level deep merge helpers

/// Try a key-level 3-way merge of two dicts against their common base.
/// Returns a merged PBXDict when all changes are non-conflicting (only one side
/// changed each key, or both changed the same array in compatible ways).
/// Returns nil when a true conflict exists (both sides changed the same non-array
/// key to different values, or one side deleted a key the other modified).
private func tryDeepMergeDict(base: PBXDict, local: PBXDict, remote: PBXDict) -> PBXDict? {
    let baseKV   = extractObjectMap(base)
    let localKV  = extractObjectMap(local)
    let remoteKV = extractObjectMap(remote)
    let allKeys  = Set(baseKV.keys).union(localKV.keys).union(remoteKV.keys)

    var updatedValues: [String: PBXNode] = [:]
    var deletedKeys  : Set<String>       = []
    var appendedEntries: [PBXDictEntry]  = []

    for key in allKeys {
        let b = baseKV[key]; let l = localKV[key]; let r = remoteKV[key]
        if l == r   { continue }   // both same (or both absent) — no action needed
        if b == r   { continue }   // only local changed — local's entry is already correct
        if b == l {
            // only remote changed
            if let r {
                if localKV[key] != nil {
                    updatedValues[key] = r          // update existing local entry
                } else if let e = remoteEntry(for: key, in: remote) {
                    appendedEntries.append(e)       // key new in remote, copy whole entry
                }
            } else {
                deletedKeys.insert(key)             // remote deleted it
            }
            continue
        }
        // both changed differently
        guard let b, let l, let r else { return nil }   // delete vs modify → conflict
        if case .array(let ba) = b, case .array(let la) = l, case .array(let ra) = r {
            updatedValues[key] = .array(threeWayMergeArray(base: ba, local: la, remote: ra))
        } else {
            return nil  // non-array both-changed → conflict
        }
    }

    // Rebuild from local's entries, applying deletes and updates
    var entries = local.entries.compactMap { entry -> PBXDictEntry? in
        guard case .pair(let key, _) = entry else { return entry }
        if deletedKeys.contains(key.value) { return nil }
        if let v = updatedValues[key.value] { return .pair(key: key, value: v) }
        return entry
    }
    entries.append(contentsOf: appendedEntries)
    return PBXDict(entries: entries, format: local.format)
}

/// String elements are matched by value only (comment ignored), so UUID identity
/// is independent of annotation changes across branches.
private func elementsMatch(_ a: PBXArrayElement, _ b: PBXArrayElement) -> Bool {
    if case .string(let sa) = a.value, case .string(let sb) = b.value {
        return sa.value == sb.value && sa.quoted == sb.quoted
    }
    return a == b
}

private func threeWayMergeArray(base: PBXArray, local la: PBXArray, remote ra: PBXArray) -> PBXArray {
    let remoteDeleted = base.elements.filter { be in
        !ra.elements.contains { elementsMatch(be, $0) }
    }
    let localDeleted = base.elements.filter { be in
        !la.elements.contains { elementsMatch(be, $0) }
    }

    // Build anchor-indexed insertion map for one side.
    // sentinel = -1 means "before the first base element".
    func insertionMap(from array: PBXArray) -> [Int: [PBXArrayElement]] {
        var map: [Int: [PBXArrayElement]] = [:]
        var lastBaseIdx = -1
        for elem in array.elements {
            if let idx = base.elements.firstIndex(where: { elementsMatch($0, elem) }) {
                lastBaseIdx = idx
            } else {
                map[lastBaseIdx, default: []].append(elem)
            }
        }
        return map
    }

    let localIns = insertionMap(from: la)
    // Collect all local additions as a flat list for deduplication.
    let localAdded = localIns.values.flatMap { $0 }

    // Remote insertion map, skipping elements already added by local.
    var remoteIns: [Int: [PBXArrayElement]] = [:]
    var lastBaseIdx = -1
    for elem in ra.elements {
        if let idx = base.elements.firstIndex(where: { elementsMatch($0, elem) }) {
            lastBaseIdx = idx
        } else if !localAdded.contains(where: { elementsMatch($0, elem) }) {
            remoteIns[lastBaseIdx, default: []].append(elem)
        }
    }

    var result: [PBXArrayElement] = []

    // Insertions anchored before the first base element (sentinel = -1).
    result.append(contentsOf: localIns[-1] ?? [])
    result.append(contentsOf: remoteIns[-1] ?? [])

    for (i, be) in base.elements.enumerated() {
        let byLocal  = localDeleted.contains  { elementsMatch($0, be) }
        let byRemote = remoteDeleted.contains { elementsMatch($0, be) }
        if !byLocal && !byRemote {
            let localElem  = la.elements.first { elementsMatch($0, be) }
            let remoteElem = ra.elements.first { elementsMatch($0, be) }
            let elem: PBXArrayElement
            if let l = localElem, let r = remoteElem {
                // 3-way comment merge: if only remote changed the comment, prefer remote.
                if case .string(let bs) = be.value,
                   case .string(let ls) = l.value,
                   case .string(let rs) = r.value,
                   bs.comment == ls.comment, bs.comment != rs.comment {
                    elem = r  // only remote changed the comment
                } else {
                    elem = l  // local changed, both changed, or neither changed → local wins
                }
            } else {
                elem = localElem ?? remoteElem ?? be
            }
            result.append(elem)
        }
        // Insertions anchored after base[i]: local first, then remote.
        result.append(contentsOf: localIns[i] ?? [])
        result.append(contentsOf: remoteIns[i] ?? [])
    }

    return PBXArray(elements: result, format: la.format, hasTrailingComma: la.hasTrailingComma)
}

private func remoteEntry(for key: String, in dict: PBXDict) -> PBXDictEntry? {
    dict.entries.first {
        guard case .pair(let k, _) = $0 else { return false }
        return k.value == key
    }
}

// MARK: - "Use both" deep-merge

/// Like tryDeepMergeDict but never returns nil: non-array both-changed conflicts
/// resolve to local (no change), ensuring array keys are always 3-way merged.
private func forceDeepMergeDict(base: PBXDict, local: PBXDict, remote: PBXDict) -> PBXDict {
    let baseKV   = extractObjectMap(base)
    let localKV  = extractObjectMap(local)
    let remoteKV = extractObjectMap(remote)
    let allKeys  = Set(baseKV.keys).union(localKV.keys).union(remoteKV.keys)

    var updatedValues: [String: PBXNode] = [:]
    var deletedKeys  : Set<String>       = []
    var appendedEntries: [PBXDictEntry]  = []

    for key in allKeys {
        let b = baseKV[key]; let l = localKV[key]; let r = remoteKV[key]
        if l == r { continue }   // both same — no action needed
        if b == r { continue }   // only local changed — already correct
        if b == l {
            // only remote changed
            if let r {
                if localKV[key] != nil {
                    updatedValues[key] = r
                } else if let e = remoteEntry(for: key, in: remote) {
                    appendedEntries.append(e)
                }
            } else {
                deletedKeys.insert(key)
            }
            continue
        }
        // both changed differently
        guard let b, let l, let r else { continue }  // delete vs modify: local wins
        if case .array(let ba) = b, case .array(let la) = l, case .array(let ra) = r {
            updatedValues[key] = .array(threeWayMergeArray(base: ba, local: la, remote: ra))
        }
        // non-array both-changed: local wins (no change needed)
    }

    var entries = local.entries.compactMap { entry -> PBXDictEntry? in
        guard case .pair(let key, _) = entry else { return entry }
        if deletedKeys.contains(key.value) { return nil }
        if let v = updatedValues[key.value] { return .pair(key: key, value: v) }
        return entry
    }
    entries.append(contentsOf: appendedEntries)
    return PBXDict(entries: entries, format: local.format)
}

/// Deep-merge two nodes when the user chooses "use both".
/// When base is provided, uses forceDeepMergeDict so array keys are always
/// 3-way merged even when other keys conflict. Falls back to simple union when
/// base is absent.
public func mergeBothNodes(base: PBXNode?, local: PBXNode, remote: PBXNode) -> PBXNode {
    guard case .dict(let ld) = local, case .dict(let rd) = remote else { return local }
    if case .dict(let bd) = base {
        return .dict(forceDeepMergeDict(base: bd, local: ld, remote: rd))
    }
    // base absent → union fallback
    return .dict(mergeBothDicts(ld, rd))
}

private func mergeBothDicts(_ local: PBXDict, _ remote: PBXDict) -> PBXDict {
    var resultEntries = local.entries
    var localKeyIndex: [String: Int] = [:]
    for (i, entry) in resultEntries.enumerated() {
        if case .pair(let k, _) = entry { localKeyIndex[k.value] = i }
    }
    for entry in remote.entries {
        guard case .pair(let rKey, let rValue) = entry else { continue }
        if let idx = localKeyIndex[rKey.value] {
            guard case .pair(let lKey, let lValue) = resultEntries[idx] else { continue }
            if lValue == rValue { continue }
            if case .array(let la) = lValue, case .array(let ra) = rValue {
                resultEntries[idx] = .pair(key: lKey, value: .array(mergeBothArrays(la, ra)))
            }
            // non-array diff: local wins (no change)
        } else {
            resultEntries.append(entry)
        }
    }
    return PBXDict(entries: resultEntries, format: local.format)
}

private func mergeBothArrays(_ local: PBXArray, _ remote: PBXArray) -> PBXArray {
    var elements = local.elements
    for elem in remote.elements where !elements.contains(elem) {
        elements.append(elem)
    }
    return PBXArray(elements: elements, format: local.format, hasTrailingComma: local.hasTrailingComma)
}
