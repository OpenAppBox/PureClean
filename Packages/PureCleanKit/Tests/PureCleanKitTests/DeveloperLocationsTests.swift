import Foundation
import Testing
@testable import PureCleanKit

/// The developer locations added in 1.1: Android, more package managers, IDE caches, local AI models,
/// and project folders found by the storage scan.
@Suite("Developer locations")
struct DeveloperLocationsTests {
    private func manifest(config: String, layers: [(String, Int)]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 2,
            "config": ["digest": config, "size": 100],
            "layers": layers.map { ["digest": $0.0, "size": $0.1, "mediaType": "application/vnd.ollama.image.model"] },
        ])
    }

    // MARK: Ollama

    @Test func ollamaModelsAreListedWithTheirBlobs() throws {
        let f = try Fixture()
        let models = "models"
        try f.file("\(models)/blobs/sha256-base", size: 300_000)
        try f.file("\(models)/blobs/sha256-cfgA", size: 1_000)
        try f.file("\(models)/blobs/sha256-cfgB", size: 1_000)
        try f.file("\(models)/blobs/sha256-adapter", size: 50_000)
        try f.file("\(models)/manifests/registry.ollama.ai/library/llama3/8b",
                   data: try manifest(config: "sha256:cfgA", layers: [("sha256:base", 300_000)]))
        // Shares the base layer, which appears twice in its own manifest: counted once for it.
        try f.file("\(models)/manifests/registry.ollama.ai/alex/tuned/latest",
                   data: try manifest(config: "sha256:cfgB", layers: [("sha256:base", 300_000), ("sha256:adapter", 50_000), ("sha256:base", 300_000)]))
        // A blob that is not on disk (an interrupted pull) counts with the manifest's size.
        try f.file("\(models)/manifests/hf.co/bartowski/Phi-GGUF/Q4_K_M",
                   data: try manifest(config: "sha256:cfgA", layers: [("sha256:missing", 7_000)]))
        try f.file("\(models)/manifests/registry.ollama.ai/library/broken/latest", data: Data("not json".utf8))

        let list = OllamaModels.list(modelsFolder: f.path(models))
        #expect(list.map(\.name) == ["alex/tuned:latest", "llama3:8b", "hf.co/bartowski/Phi-GGUF:Q4_K_M"])
        let tuned = try #require(list.first)
        let llama = try #require(list.dropFirst().first)
        #expect(tuned.size.fileCount == 3)
        #expect(tuned.size.allocatedSize > llama.size.allocatedSize)
        #expect(tuned.size.allocatedSize < 2 * llama.size.allocatedSize)   // base not counted twice
        #expect(list.last?.size.fileCount == 1)                                 // config only on disk
        #expect(list.last.map { $0.size.allocatedSize >= 7_000 } == true)
        #expect(list.allSatisfy { $0.modified != nil })
    }

    @Test func ollamaNamesFollowOllama() {
        #expect(OllamaModels.displayName(manifestPath: "registry.ollama.ai/library/qwen3/14b") == "qwen3:14b")
        #expect(OllamaModels.displayName(manifestPath: "registry.ollama.ai/alex/tuned/latest") == "alex/tuned:latest")
        #expect(OllamaModels.displayName(manifestPath: "hf.co/org/model/Q8_0") == "hf.co/org/model:Q8_0")
    }

    @Test func noOllamaStoreMeansNoModels() throws {
        let f = try Fixture()
        #expect(OllamaModels.list(modelsFolder: f.path("missing")).isEmpty)
    }

    // MARK: Inspector

    @Test func newLocationsAreListedWithTheirHandling() async throws {
        let f = try Fixture()
        try f.file(".android/avd/Pixel_7_API_34.avd/userdata.img", size: 20_000)
        try f.file(".android/avd/Pixel_7_API_34.avd/config.ini", data: Data("hw.lcd.density=420\navd.ini.displayname = Pixel 7 (API 34)\n".utf8))
        try f.file(".android/avd/Pixel_7_API_34.ini", size: 100)
        try f.file(".android/avd/Small_Tablet.avd/userdata.img", size: 5_000)
        try f.file("Library/Android/sdk/system-images/android-34/x", size: 30_000)
        try f.file("Library/Android/sdk/platforms/android-34/x", size: 10_000)
        try f.file("go/pkg/mod/github.com/x/y@v1/go.mod", size: 100)
        try f.file("Library/Caches/go-build/aa/bb", size: 1_000)
        try f.file(".m2/repository/org/x/1.0/x.jar", size: 1_000)
        try f.file(".pub-cache/hosted/x", size: 1_000)
        try f.file(".bun/install/cache/x", size: 1_000)
        try f.file("Library/Caches/deno/x", size: 1_000)
        try f.file("Library/Caches/JetBrains/IntelliJIdea2024.1/caches/x", size: 9_000)
        try f.file("Library/Caches/JetBrains/PyCharm2025.2/caches/x", size: 3_000)
        try f.file(".lmstudio/models/lmstudio-community/model.gguf", size: 40_000)
        try f.file(".ollama/models/blobs/sha256-a", size: 10_000)
        try f.file(".ollama/models/manifests/registry.ollama.ai/library/m/latest", data: try manifest(config: "sha256:a", layers: []))

        let items = await DeveloperStorageInspector(home: f.path).inspect()
        func item(_ id: String) throws -> DeveloperItem { try #require(items.first { $0.id == id }, "\(id) missing") }

        let avd = try item("android.avd")
        #expect(avd.group == .android)
        if case .inspectOnly = avd.handling {} else { Issue.record("Emulators must be inspect-only") }
        #expect(avd.children.map(\.name) == ["Pixel 7 (API 34)", "Small Tablet"])   // .ini files are not listed

        let sdk = try item("android.sdk")
        if case .inspectOnly = sdk.handling {} else { Issue.record("The SDK must be inspect-only") }
        #expect(sdk.children.map(\.name) == ["system-images", "platforms"])

        let ollama = try item("ml.ollama")
        #expect(ollama.risk == .protected)
        if case .inspectOnly = ollama.handling {} else { Issue.record("Ollama must be inspect-only") }
        #expect(ollama.children.map(\.name) == ["m:latest"])

        #expect(try item("ml.lmstudio").children.map(\.name) == ["lmstudio-community"])
        let jetbrains = try item("ide.jetbrains")
        #expect(jetbrains.group == .ides)
        #expect(jetbrains.children.map(\.name) == ["IntelliJIdea2024.1", "PyCharm2025.2"])

        for id in ["pm.go.mod", "pm.go.build", "pm.maven", "pm.pub", "pm.bun", "pm.deno"] {
            let location = try item(id)
            #expect(location.handling == .selectItem, "\(id) is selected as a whole folder")
            #expect(location.children.isEmpty)
        }
        #expect(try item("pm.maven").warning != nil)
        #expect(try item("pm.go.build").risk == .low)
        #expect(try item("pm.go.mod").risk == .review)
    }

    @Test func androidDeviceNameFallsBackToTheFolderName() throws {
        let f = try Fixture()
        try f.dir("Medium_Phone_API_35.avd")
        #expect(DeveloperStorageInspector.androidDeviceName(avdFolder: f.path("Medium_Phone_API_35.avd")) == "Medium Phone API 35")
    }

    @Test func everyLocationHasItsOwnPathAndID() {
        let specs = DeveloperStorageInspector(home: "/u").specs
        #expect(Set(specs.map(\.id)).count == specs.count)
        #expect(Set(specs.map(\.relative)).count == specs.count)
        #expect(DeveloperStorageInspector(home: "/u").locationTitles["/u/.ollama/models"] != nil)
    }

    // MARK: Project folders

    private func record(_ path: String, container: Bool = true) -> FileRecord {
        FileRecord(id: 0, sessionID: 1, parentID: nil, depth: 3, kind: container ? .directory : .file,
                   name: (path as NSString).lastPathComponent, path: path, logicalSize: 10, allocatedSize: 10,
                   modified: nil, created: nil, fileCount: 1, directoryCount: 0, smallFileCount: 0,
                   smallFileLogical: 0, smallFileAllocated: 0, device: 1, inode: 1, flags: [], category: .unclassified)
    }

    @Test func projectFoldersNeedTheirToolsFile() {
        let existing: Set<String> = [
            "/u/rust/app/Cargo.toml", "/u/py/api/.venv/pyvenv.cfg", "/u/py/old/venv/pyvenv.cfg",
            "/u/ios/App/Podfile", "/u/swift/Kit/Package.swift",
        ]
        let records = [
            "/u/web/site/node_modules", "/u/rust/app/target", "/u/java/app/target",          // Maven target: no Cargo.toml
            "/u/py/api/.venv", "/u/py/old/venv", "/u/py/other/venv",                         // no pyvenv.cfg
            "/u/ios/App/Pods", "/u/swift/Kit/.build", "/u/misc/.build",
        ].map { record($0) } + [record("/u/rust/app/target.txt", container: false)]
        let found = ProjectFolderFinder.classify(records, fileExists: existing.contains)
        #expect(found[.nodeModules]?.map(\.path) == ["/u/web/site/node_modules"])
        #expect(found[.rustTarget]?.map(\.path) == ["/u/rust/app/target"])
        #expect(found[.pythonVenv]?.map(\.path) == ["/u/py/api/.venv", "/u/py/old/venv"])
        #expect(found[.cocoaPods]?.map(\.path) == ["/u/ios/App/Pods"])
        #expect(found[.swiftPMBuild]?.map(\.path) == ["/u/swift/Kit/.build"])
    }

    @Test func nestedProjectFoldersAreCountedOnce() {
        let existing: Set<String> = [
            "/u/swift/Kit/Package.swift", "/u/swift/Kit/.build/checkouts/Dep/Package.swift",
            "/u/web/site/node_modules/pkg/Cargo.toml", "/u/Library/Developer/Xcode/DerivedData/App/SourcePackages/checkouts/Dep/Package.swift",
        ]
        let records = [
            "/u/swift/Kit/.build", "/u/swift/Kit/.build/checkouts/Dep/.build",   // a dependency's own build folder
            "/u/web/site/node_modules", "/u/web/site/node_modules/pkg/node_modules",
            "/u/web/site/node_modules/pkg/target",                                 // inside node_modules
            "/u/Library/Developer/Xcode/DerivedData/App/SourcePackages/checkouts/Dep/.build",
        ].map { record($0) }
        let found = ProjectFolderFinder.classify(records, excludedRoots: ["/u/Library/Developer/Xcode/DerivedData"],
                                                 fileExists: existing.contains)
        #expect(found[.swiftPMBuild]?.map(\.path) == ["/u/swift/Kit/.build"])
        #expect(found[.nodeModules]?.map(\.path) == ["/u/web/site/node_modules"])
        #expect(found[.rustTarget] == nil)
    }

    @Test func storeFindsProjectFoldersByExactName() async throws {
        let f = try Fixture()
        try f.file("rust/app/Cargo.toml", size: 10)
        try f.file("rust/app/target/debug/app", size: 5_000)
        try f.file("rust/app/targets/x", size: 10)                       // a different name
        try f.file("py/api/.venv/pyvenv.cfg", size: 10)
        try f.file("ios/App/pods/x", size: 10)                           // letter case differs: Finder treats it as Pods
        try f.file("web/node_modules/a/target/x", size: 10)              // inside node_modules: left out
        let url = f.databaseURL()
        let session = try await StorageScanner(databaseURL: url, home: f.path)
            .scan(ScanConfiguration(roots: [ScanRoot(path: f.path, kind: .folder)], smallFileThreshold: 1024)) { _ in }
        let store = try LocalStore(url: url)
        let found = try await store.directories(sessionID: session.id, named: ProjectFolderKind.allNames)
        #expect(Set(found.map(\.path)) == [f.path("rust/app/target"), f.path("py/api/.venv"), f.path("ios/App/pods"),
                                           f.path("web/node_modules")])
        // The finder then keeps exact names only.
        let kinds = ProjectFolderFinder.classify(found)
        #expect(kinds[.rustTarget]?.map(\.path) == [f.path("rust/app/target")])
        #expect(kinds[.pythonVenv]?.map(\.path) == [f.path("py/api/.venv")])
        #expect(kinds[.cocoaPods] == nil)
    }
}
