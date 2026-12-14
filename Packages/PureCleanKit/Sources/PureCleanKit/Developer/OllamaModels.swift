import Foundation

/// Lists the models in an Ollama store (`~/.ollama/models`) without running Ollama.
///
/// The store keeps one manifest per model at `manifests/<registry>/<namespace>/<model>/<tag>`: JSON
/// naming a config blob and layer blobs by digest (`"sha256:<hex>"`). The blobs live once in
/// `blobs/sha256-<hex>` and are shared between models built on the same base. Read-only.
public enum OllamaModels {
    struct Manifest: Decodable {
        struct Blob: Decodable {
            var digest: String
            var size: Int64?
        }
        var config: Blob?
        var layers: [Blob]?
    }

    /// One child per model, largest first. A model's size counts each of its blobs once, as measured on
    /// disk (or as the manifest gives it when the blob is missing). Blobs shared with other models are
    /// counted in each of them, so the sizes can add up to more than the folder.
    public static func list(modelsFolder: String) -> [DeveloperItem.Child] {
        let manifests = modelsFolder + "/manifests"
        guard let enumerator = FileManager.default.enumerator(atPath: manifests) else { return [] }
        var models: [DeveloperItem.Child] = []
        while let relative = enumerator.nextObject() as? String {
            let path = manifests + "/" + relative
            guard case .success(let st) = FileStat.lstat(path), st.identity.type == .regular,
                  let data = FileManager.default.contents(atPath: path),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { continue }
            var digests: [String: Int64?] = [:]
            for blob in [manifest.config].compactMap({ $0 }) + (manifest.layers ?? []) { digests[blob.digest] = blob.size }
            guard !digests.isEmpty else { continue }
            var size = SizeSummary()
            for (digest, listed) in digests {
                let blob = modelsFolder + "/blobs/" + digest.replacingOccurrences(of: ":", with: "-")
                if case .success(let blobStat) = FileStat.lstat(blob) {
                    size.allocatedSize += blobStat.allocatedSize
                    size.logicalSize += blobStat.logicalSize
                    size.fileCount += 1
                } else if let listed {
                    size.allocatedSize += listed
                    size.logicalSize += listed
                }
            }
            size.newestModification = st.modified
            models.append(DeveloperItem.Child(path: path, name: displayName(manifestPath: relative), size: size, modified: st.modified))
        }
        return models.sorted { $0.size.allocatedSize > $1.size.allocatedSize }
    }

    /// The name Ollama shows: `llama3:8b` for the default library, `user/model:tag` for other
    /// namespaces, `host/user/model:tag` for other registries.
    static func displayName(manifestPath relative: String) -> String {
        let parts = relative.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return relative }
        let tag = parts[parts.count - 1]
        let model = parts[parts.count - 2]
        let prefix = Array(parts.dropLast(2))
        let shown: [String]
        if prefix == ["registry.ollama.ai", "library"] {
            shown = []
        } else if prefix.first == "registry.ollama.ai" {
            shown = Array(prefix.dropFirst())
        } else {
            shown = prefix
        }
        return (shown + [model]).joined(separator: "/") + ":" + tag
    }
}
