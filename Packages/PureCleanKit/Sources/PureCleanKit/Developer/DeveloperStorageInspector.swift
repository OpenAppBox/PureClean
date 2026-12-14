import Foundation

/// A developer-related storage location or tool-managed resource.
public struct DeveloperItem: Identifiable, Sendable, Hashable {
    public enum Group: String, Sendable, CaseIterable {
        case xcode, simulators, android, packageManagers, ides, containers, mlModels
        /// Folders inside projects (node_modules, build output, virtual environments), found by the storage scan.
        case projects
        public var displayName: String {
            switch self {
            case .xcode: String(localized: "Xcode", bundle: .module)
            case .simulators: String(localized: "Simulators", bundle: .module)
            case .android: String(localized: "Android", bundle: .module)
            case .packageManagers: String(localized: "Package Managers & Build Caches", bundle: .module)
            case .ides: String(localized: "IDEs", bundle: .module)
            case .containers: String(localized: "Docker", bundle: .module)
            case .mlModels: String(localized: "Model & Tool Caches", bundle: .module)
            case .projects: String(localized: "Project Dependencies & Builds", bundle: .module)
            }
        }
    }

    /// What the user may do with the item in PureClean.
    public enum Handling: Sendable, Hashable {
        /// Children can be selected individually and moved to the Trash.
        case selectChildren
        /// The folder itself can be selected and moved to the Trash.
        case selectItem
        /// Information only; managed by a tool or too risky to touch here.
        case inspectOnly(reason: String)
    }

    public var id: String
    public var group: Group
    public var title: String
    public var detail: String
    public var path: String?
    public var size: SizeSummary?
    public var risk: RiskLevel
    public var warning: String?
    public var handling: Handling
    /// For `.selectChildren`: the immediate children with sizes. Some inspect-only locations list
    /// their contents too (Ollama models, Android emulators); those children can't be selected.
    public var children: [Child]
    /// Supported tool command the user can run explicitly (shown as text, executed only on request).
    public var toolCommandHint: String?

    public init(id: String, group: Group, title: String, detail: String, path: String?, size: SizeSummary?, risk: RiskLevel,
                warning: String? = nil, handling: Handling, children: [Child] = [], toolCommandHint: String? = nil) {
        self.id = id
        self.group = group
        self.title = title
        self.detail = detail
        self.path = path
        self.size = size
        self.risk = risk
        self.warning = warning
        self.handling = handling
        self.children = children
        self.toolCommandHint = toolCommandHint
    }

    public struct Child: Identifiable, Sendable, Hashable {
        public var id: String { path }
        public var path: String
        public var name: String
        public var size: SizeSummary
        public var modified: Date?

        public init(path: String, name: String, size: SizeSummary, modified: Date?) {
            self.path = path
            self.name = name
            self.size = size
            self.modified = modified
        }
    }
}

public struct SimulatorSummary: Sendable, Hashable {
    public var totalDevices: Int
    public var unavailableDevices: Int
    public var runtimes: [String]
    /// `false` when the installed runtimes could not be read, so `unavailableDevices` is unknown
    /// (reported as 0).
    public var availabilityKnown: Bool

    public init(totalDevices: Int, unavailableDevices: Int, runtimes: [String], availabilityKnown: Bool = true) {
        self.totalDevices = totalDevices
        self.unavailableDevices = unavailableDevices
        self.runtimes = runtimes
        self.availabilityKnown = availabilityKnown
    }
}

/// Inspects well-known developer storage. Read-only; tool invocations here only *list* resources.
public struct DeveloperStorageInspector: Sendable {
    public var home: String

    public init(home: String = PathTools.userHome) {
        self.home = home
    }

    struct Spec {
        var id: String
        var group: DeveloperItem.Group
        var title: String
        var detail: String
        var relative: String
        var risk: RiskLevel
        var warning: String?
        var handling: DeveloperItem.Handling
        var hint: String?
        /// How an inspect-only location lists its contents (selectable locations always list their folders).
        var listing: Listing = .none
    }

    enum Listing {
        case none
        /// Each visible item inside, with its size.
        case contents
        /// Emulators in `~/.android/avd`.
        case androidDevices
        /// Models in Ollama's store, read from its manifests.
        case ollamaModels
    }

    var specs: [Spec] {
        [
            Spec(id: "xcode.deriveddata", group: .xcode, title: String(localized: "DerivedData", bundle: .module), detail: String(localized: "Build products and indexes per project. Regenerated by the next build (which is then a full rebuild).", bundle: .module),
                 relative: "Library/Developer/Xcode/DerivedData", risk: .review, handling: .selectChildren),
            Spec(id: "xcode.archives", group: .xcode, title: String(localized: "Archives", bundle: .module), detail: String(localized: "Archived builds from Product → Archive.", bundle: .module),
                 relative: "Library/Developer/Xcode/Archives", risk: .review,
                 warning: String(localized: "An archive may be the only copy of a shipped build and its debug symbols (needed to read crash reports).", bundle: .module),
                 handling: .selectChildren),
            Spec(id: "xcode.devicesupport.ios", group: .xcode, title: String(localized: "iOS Device Support", bundle: .module), detail: String(localized: "Symbols copied from connected devices; copied again on next connection.", bundle: .module),
                 relative: "Library/Developer/Xcode/iOS DeviceSupport", risk: .review, handling: .selectChildren),
            Spec(id: "xcode.devicesupport.watchos", group: .xcode, title: String(localized: "watchOS Device Support", bundle: .module), detail: String(localized: "Symbols copied from connected watches.", bundle: .module),
                 relative: "Library/Developer/Xcode/watchOS DeviceSupport", risk: .review, handling: .selectChildren),
            Spec(id: "xcode.previews", group: .xcode, title: String(localized: "SwiftUI Previews", bundle: .module), detail: String(localized: "Preview build data.", bundle: .module),
                 relative: "Library/Developer/Xcode/UserData/Previews", risk: .review, handling: .selectItem),
            Spec(id: "sim.devices", group: .simulators, title: String(localized: "Simulator Devices", bundle: .module), detail: String(localized: "Each simulator's apps, data and settings.", bundle: .module),
                 relative: "Library/Developer/CoreSimulator/Devices", risk: .review,
                 warning: String(localized: "Simulators can hold test data and app state. Remove devices with Xcode or `xcrun simctl`, not by deleting folders.", bundle: .module),
                 handling: .inspectOnly(reason: String(localized: "Managed by Xcode. Use Xcode’s Devices window.", bundle: .module)),
                 hint: "xcrun simctl delete unavailable"),
            Spec(id: "sim.caches", group: .simulators, title: String(localized: "Simulator Caches", bundle: .module), detail: String(localized: "Caches created by CoreSimulator.", bundle: .module),
                 relative: "Library/Developer/CoreSimulator/Caches", risk: .review, handling: .selectChildren),
            Spec(id: "pm.npm", group: .packageManagers, title: String(localized: "npm cache", bundle: .module), detail: String(localized: "Downloaded packages.", bundle: .module), relative: ".npm/_cacache", risk: .review,
                 handling: .selectItem, hint: "npm cache clean --force"),
            Spec(id: "pm.yarn", group: .packageManagers, title: String(localized: "Yarn cache", bundle: .module), detail: String(localized: "Downloaded packages.", bundle: .module), relative: "Library/Caches/Yarn", risk: .low,
                 handling: .selectItem, hint: "yarn cache clean"),
            Spec(id: "pm.pnpm", group: .packageManagers, title: String(localized: "pnpm store", bundle: .module), detail: String(localized: "Content-addressed package store shared by projects.", bundle: .module),
                 relative: "Library/pnpm/store", risk: .review, warning: String(localized: "Projects hard-link into this store; use `pnpm store prune` instead of deleting it.", bundle: .module),
                 handling: .inspectOnly(reason: String(localized: "Use `pnpm store prune`.", bundle: .module)), hint: "pnpm store prune"),
            Spec(id: "pm.homebrew", group: .packageManagers, title: String(localized: "Homebrew cache", bundle: .module), detail: String(localized: "Downloaded bottles and casks.", bundle: .module), relative: "Library/Caches/Homebrew",
                 risk: .low, handling: .selectChildren, hint: "brew cleanup"),
            Spec(id: "pm.swiftpm", group: .packageManagers, title: String(localized: "Swift Package Manager cache", bundle: .module), detail: String(localized: "Cloned package repositories.", bundle: .module),
                 relative: "Library/Caches/org.swift.swiftpm", risk: .low, handling: .selectItem),
            Spec(id: "pm.cocoapods", group: .packageManagers, title: String(localized: "CocoaPods cache", bundle: .module), detail: String(localized: "Pod sources.", bundle: .module), relative: "Library/Caches/CocoaPods",
                 risk: .low, handling: .selectItem, hint: "pod cache clean --all"),
            Spec(id: "pm.gradle", group: .packageManagers, title: String(localized: "Gradle caches", bundle: .module), detail: String(localized: "Dependencies and build caches.", bundle: .module), relative: ".gradle/caches",
                 risk: .review, handling: .selectItem),
            Spec(id: "pm.cargo", group: .packageManagers, title: String(localized: "Cargo registry", bundle: .module), detail: String(localized: "Downloaded crates.", bundle: .module), relative: ".cargo/registry",
                 risk: .review, handling: .selectItem),
            Spec(id: "pm.pip", group: .packageManagers, title: String(localized: "pip cache", bundle: .module), detail: String(localized: "Downloaded Python packages.", bundle: .module), relative: "Library/Caches/pip",
                 risk: .low, handling: .selectItem, hint: "pip cache purge"),
            Spec(id: "docker.data", group: .containers, title: String(localized: "Docker Desktop data", bundle: .module), detail: String(localized: "The virtual machine disk holding all images, containers and volumes.", bundle: .module),
                 relative: "Library/Containers/com.docker.docker/Data", risk: .protected,
                 warning: String(localized: "Deleting this destroys every image, container and volume. Use Docker’s own tools.", bundle: .module),
                 handling: .inspectOnly(reason: String(localized: "Inspect only. Manage images and volumes in Docker Desktop or with `docker` commands.", bundle: .module))),
            Spec(id: "android.avd", group: .android, title: String(localized: "Android Emulators", bundle: .module), detail: String(localized: "Each virtual device’s disk images, installed apps and data.", bundle: .module),
                 relative: ".android/avd", risk: .review,
                 handling: .inspectOnly(reason: String(localized: "Managed by Android Studio. Delete emulators in its Device Manager: each one is a folder plus a settings file, and removing only the folder breaks it.", bundle: .module)),
                 listing: .androidDevices),
            Spec(id: "android.sdk", group: .android, title: String(localized: "Android SDK", bundle: .module), detail: String(localized: "Platforms, system images, build tools and the NDK installed by Android Studio’s SDK Manager.", bundle: .module),
                 relative: "Library/Android/sdk", risk: .review,
                 handling: .inspectOnly(reason: String(localized: "Managed by Android Studio. Remove packages in its SDK Manager, or with `sdkmanager --uninstall`.", bundle: .module)),
                 hint: "sdkmanager --uninstall <package>", listing: .contents),
            Spec(id: "pm.go.mod", group: .packageManagers, title: String(localized: "Go module cache", bundle: .module), detail: String(localized: "Downloaded module sources shared by all Go projects. Go makes these files read-only, so only the whole folder can be removed.", bundle: .module),
                 relative: "go/pkg/mod", risk: .review, handling: .selectItem, hint: "go clean -modcache"),
            Spec(id: "pm.go.build", group: .packageManagers, title: String(localized: "Go build cache", bundle: .module), detail: String(localized: "Compiled packages. Go rebuilds them when needed.", bundle: .module),
                 relative: "Library/Caches/go-build", risk: .low, handling: .selectItem, hint: "go clean -cache"),
            Spec(id: "pm.maven", group: .packageManagers, title: String(localized: "Maven repository", bundle: .module), detail: String(localized: "Downloaded Java libraries and plugins.", bundle: .module),
                 relative: ".m2/repository", risk: .review,
                 warning: String(localized: "Also holds libraries you installed yourself with `mvn install`; those can’t be downloaded again.", bundle: .module),
                 handling: .selectItem),
            Spec(id: "pm.pub", group: .packageManagers, title: String(localized: "Dart & Flutter package cache", bundle: .module), detail: String(localized: "Downloaded Dart and Flutter packages.", bundle: .module),
                 relative: ".pub-cache", risk: .review, handling: .selectItem, hint: "flutter pub cache clean"),
            Spec(id: "pm.bun", group: .packageManagers, title: String(localized: "Bun cache", bundle: .module), detail: String(localized: "Downloaded packages.", bundle: .module),
                 relative: ".bun/install/cache", risk: .low, handling: .selectItem, hint: "bun pm cache rm"),
            Spec(id: "pm.deno", group: .packageManagers, title: String(localized: "Deno cache", bundle: .module), detail: String(localized: "Downloaded modules and compiled code.", bundle: .module),
                 relative: "Library/Caches/deno", risk: .low, handling: .selectItem, hint: "deno clean"),
            Spec(id: "ide.jetbrains", group: .ides, title: String(localized: "JetBrains IDE caches", bundle: .module), detail: String(localized: "Indexes and caches, one folder per IDE version. Folders of versions you no longer use can go; an IDE you still use rebuilds its indexes.", bundle: .module),
                 relative: "Library/Caches/JetBrains", risk: .low, handling: .selectChildren),
            Spec(id: "ml.ollama", group: .mlModels, title: String(localized: "Ollama models", bundle: .module), detail: String(localized: "Models downloaded with Ollama. Models built on the same base share data, so removing one can free less than its size.", bundle: .module),
                 relative: ".ollama/models", risk: .protected,
                 handling: .inspectOnly(reason: String(localized: "Inspect only. Remove models with Ollama, which keeps the data other models still use.", bundle: .module)),
                 hint: "ollama rm <model>", listing: .ollamaModels),
            Spec(id: "ml.lmstudio", group: .mlModels, title: String(localized: "LM Studio models", bundle: .module), detail: String(localized: "Models downloaded in LM Studio, one folder per publisher.", bundle: .module),
                 relative: ".lmstudio/models", risk: .review, warning: String(localized: "Models can be very large to download again.", bundle: .module), handling: .selectChildren),
            Spec(id: "ml.huggingface", group: .mlModels, title: String(localized: "Hugging Face cache", bundle: .module), detail: String(localized: "Downloaded models and datasets.", bundle: .module), relative: ".cache/huggingface",
                 risk: .review, warning: String(localized: "Models can be very large to download again.", bundle: .module), handling: .selectChildren),
            Spec(id: "ml.xdg", group: .mlModels, title: String(localized: "~/.cache", bundle: .module), detail: String(localized: "Tool caches following the XDG convention (all tools combined).", bundle: .module), relative: ".cache",
                 risk: .review, warning: String(localized: "Shared by many tools; review each folder.", bundle: .module), handling: .selectChildren),
        ]
    }

    /// The names PureClean gives developer locations, by path ("Docker Desktop data").
    public var locationTitles: [String: String] {
        Dictionary(specs.map { (home + "/" + $0.relative, $0.title) }, uniquingKeysWith: { first, _ in first })
    }

    public func inspect() async -> [DeveloperItem] {
        let present = specs.filter { spec in
            if case .success(let st) = FileStat.lstat(home + "/" + spec.relative) { return st.identity.type == .directory }
            return false
        }
        let paths = present.map { home + "/" + $0.relative }
        let sizes = await DirectorySizer.measureAll(paths, maxConcurrency: 3)
        var items: [DeveloperItem] = []
        for spec in present {
            let path = home + "/" + spec.relative
            var children: [DeveloperItem.Child] = []
            var listing = spec.listing
            if case .selectChildren = spec.handling { listing = .contents }
            switch listing {
            case .none:
                break
            case .contents:
                children = await Self.measuredChildren(of: path)
            case .androidDevices:
                children = await Self.androidDevices(in: path)
            case .ollamaModels:
                children = await Task.detached(priority: .utility) { OllamaModels.list(modelsFolder: path) }.value
            }
            items.append(DeveloperItem(id: spec.id, group: spec.group, title: spec.title, detail: spec.detail, path: path,
                                       size: sizes[path], risk: spec.risk, warning: spec.warning, handling: spec.handling,
                                       children: children, toolCommandHint: spec.hint))
        }
        return items
    }

    /// Each visible item inside `path` (symlinks left out), measured, largest first.
    static func measuredChildren(of path: String, include: (String) -> Bool = { _ in true }) async -> [DeveloperItem.Child] {
        let names = AssociationFinder.children(of: path).filter { !$0.hasPrefix(".") && include($0) }
        let childPaths = names.map { path + "/" + $0 }.filter {
            if case .success(let st) = FileStat.lstat($0) { return st.identity.type != .symlink }
            return false
        }
        let childSizes = await DirectorySizer.measureAll(childPaths, maxConcurrency: 3)
        return childPaths.compactMap { childPath in
            guard let size = childSizes[childPath] else { return nil }
            return DeveloperItem.Child(path: childPath, name: (childPath as NSString).lastPathComponent, size: size, modified: size.newestModification)
        }.sorted { $0.size.allocatedSize > $1.size.allocatedSize }
    }

    /// Android emulators: each `<id>.avd` folder, named as Android Studio shows it (`avd.ini.displayname`
    /// in its `config.ini`), else by its id with underscores as spaces.
    static func androidDevices(in path: String) async -> [DeveloperItem.Child] {
        await measuredChildren(of: path) { $0.hasSuffix(".avd") }.map { child in
            var child = child
            child.name = androidDeviceName(avdFolder: child.path)
            return child
        }
    }

    static func androidDeviceName(avdFolder: String) -> String {
        if let config = try? String(contentsOfFile: avdFolder + "/config.ini", encoding: .utf8) {
            for line in config.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "avd.ini.displayname" {
                    let name = parts[1].trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { return name }
                }
            }
        }
        let id = ((avdFolder as NSString).lastPathComponent as NSString).deletingPathExtension
        return id.replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Simulators

    /// Simulator devices read from CoreSimulator's own files, because the App Sandbox can't run
    /// `simctl`. Each device folder holds a `device.plist` (name, runtime, deletion
    /// flag); installed runtimes are listed in CoreSimulator's `images.plist` (downloaded runtime
    /// images) and as `.simruntime` bundles (older installs, and those inside Xcode). A device whose
    /// runtime is not installed is unavailable — `simctl`'s own definition. Read-only.
    public static func simulatorSummaryFromFiles(
        devicesFolder: String = PathTools.userHome + "/Library/Developer/CoreSimulator/Devices",
        imagesPlist: String = "/Library/Developer/CoreSimulator/Images/images.plist",
        runtimeFolders: [String] = defaultRuntimeFolders()
    ) -> SimulatorSummary? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: devicesFolder) else { return nil }
        var deviceRuntimes: [String] = []
        for entry in entries {
            let plist = devicesFolder + "/" + entry + "/device.plist"
            guard let data = fm.contents(atPath: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  (info["isDeleted"] as? Bool) != true, let runtime = info["runtime"] as? String else { continue }
            deviceRuntimes.append(runtime)
        }
        var installed: Set<String> = []
        var readAny = false
        if let data = fm.contents(atPath: imagesPlist),
           let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            readAny = true
            for image in root["images"] as? [[String: Any]] ?? [] {
                if let id = (image["runtimeInfo"] as? [String: Any])?["bundleIdentifier"] as? String { installed.insert(id) }
            }
        }
        for folder in runtimeFolders {
            guard let bundles = try? fm.contentsOfDirectory(atPath: folder) else { continue }
            readAny = true
            for bundle in bundles where bundle.hasSuffix(".simruntime") {
                let info = folder + "/" + bundle + "/Contents/Info.plist"
                if let data = fm.contents(atPath: info),
                   let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   let id = plist["CFBundleIdentifier"] as? String { installed.insert(id) }
            }
        }
        let unavailable = readAny ? deviceRuntimes.filter { !installed.contains($0) }.count : 0
        let runtimes = Set(deviceRuntimes).map { $0.replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "") }.sorted()
        return SimulatorSummary(totalDevices: deviceRuntimes.count, unavailableDevices: unavailable, runtimes: runtimes,
                                availabilityKnown: readAny)
    }

    /// Folders that hold `.simruntime` bundles: the system-wide one and those inside installed Xcodes.
    public static func defaultRuntimeFolders() -> [String] {
        var folders = ["/Library/Developer/CoreSimulator/Profiles/Runtimes"]
        let apps = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        for app in apps where app.hasPrefix("Xcode") && app.hasSuffix(".app") {
            let platforms = "/Applications/\(app)/Contents/Developer/Platforms"
            for platform in (try? FileManager.default.contentsOfDirectory(atPath: platforms)) ?? [] {
                folders.append("\(platforms)/\(platform)/Library/Developer/CoreSimulator/Profiles/Runtimes")
            }
        }
        return folders
    }
}
