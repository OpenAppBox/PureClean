import Foundation
import PureCleanKit
import Testing
@testable import PureClean

/// The Developer page's totals and project folders.
@MainActor
@Suite("Developer locations (app)")
struct DeveloperLocationsAppTests {
    private func size(_ bytes: Int64) -> SizeSummary {
        var s = SizeSummary()
        s.allocatedSize = bytes
        return s
    }

    private func record(_ path: String, _ bytes: Int64) -> FileRecord {
        FileRecord(id: 0, sessionID: 1, parentID: nil, depth: 3, kind: .directory, name: (path as NSString).lastPathComponent,
                   path: path, logicalSize: bytes, allocatedSize: bytes, modified: nil, created: nil, fileCount: 1,
                   directoryCount: 0, smallFileCount: 0, smallFileLogical: 0, smallFileAllocated: 0, device: 1, inode: 1,
                   flags: [], category: .unclassified)
    }

    // The ring's total adds a location inside another location (the Hugging Face cache inside ~/.cache) once.
    @Test func nestedLocationsAreNotCountedTwiceInTotals() {
        let model = DeveloperModel()
        model._testSet(items: [
            DeveloperItem(id: "ml.xdg", group: .mlModels, title: "~/.cache", detail: "", path: "/u/.cache", size: size(10_000), risk: .review, handling: .selectChildren),
            DeveloperItem(id: "ml.huggingface", group: .mlModels, title: "Hugging Face", detail: "", path: "/u/.cache/huggingface", size: size(4_000), risk: .review, handling: .selectChildren),
            DeveloperItem(id: "ml.ollama", group: .mlModels, title: "Ollama", detail: "", path: "/u/.ollama/models", size: size(6_000), risk: .protected, handling: .inspectOnly(reason: "")),
            DeveloperItem(id: "android.sdk", group: .android, title: "SDK", detail: "", path: "/u/Library/Android/sdk", size: size(3_000), risk: .review, handling: .inspectOnly(reason: "")),
        ])
        #expect(model.nestedIDs == ["ml.huggingface"])
        let totals = Dictionary(uniqueKeysWithValues: model.groupTotals.map { ($0.group, $0.bytes) })
        #expect(totals[.mlModels] == 16_000)
        #expect(totals[.android] == 3_000)
        #expect(model.groupTotals.first?.group == .mlModels)
    }

    // Models and emulators are listed, but only their tools remove them.
    @Test func inspectOnlyContentsCanNotBeSelected() {
        let model = DeveloperModel()
        let child = DeveloperItem.Child(path: "/u/.ollama/models/manifests/registry.ollama.ai/library/m/latest", name: "m:latest", size: size(6_000), modified: nil)
        let ollama = DeveloperItem(id: "ml.ollama", group: .mlModels, title: "Ollama", detail: "", path: "/u/.ollama/models", size: size(6_000),
                                   risk: .protected, handling: .inspectOnly(reason: ""), children: [child])
        model._testSet(items: [ollama])
        #expect(model.selectablePaths(of: ollama).isEmpty)
        model.toggleAll(ollama)
        #expect(model.selection.isEmpty)
        #expect(model.selectableSizes.isEmpty)
        #expect(model.regenerablePaths.isEmpty)
    }

    @Test func projectFoldersBecomeOneLocationPerKind() throws {
        let items = DeveloperModel.projectItems([
            .rustTarget: [record("/u/code/engine/target", 5_000), record("/u/code/cli/target", 9_000)],
            .pythonVenv: [record("/u/code/api/.venv", 2_000)],
            .nodeModules: [],
        ])
        #expect(items.map(\.id) == ["projects.rustTarget", "projects.pythonVenv"])
        let rust = try #require(items.first)
        #expect(rust.group == .projects)
        #expect(rust.size?.allocatedSize == 14_000)
        #expect(rust.children.map(\.name) == ["cli", "engine"])          // named after the project, largest first
        #expect(rust.toolCommandHint == "cargo clean")
        if case .selectChildren = rust.handling {} else { Issue.record("Project folders are chosen one by one") }
        let venv = try #require(items.last)
        #expect(venv.warning != nil)
        #expect(venv.risk == .review)
        // Never part of "Select Regenerable".
        let model = DeveloperModel()
        model._testSet(items: items)
        #expect(model.regenerablePaths.isEmpty)
    }
}
