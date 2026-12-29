//
//  ComicFolderResolver.swift
//  Me2Press
//
//  Background folder resolution for comic drag-and-drop intake.
//

import Foundation

enum ComicFolderResolver {
    private nonisolated static let imageExts = Set(["jpg", "jpeg", "png"])

    @concurrent
    static func resolveDroppedFolders(_ urls: [URL]) async -> [URL] {
        var results = [URL]()
        var seen = Set<String>()

        for url in urls {
            for folder in resolveComicFolders(url) {
                let canonicalFolder = canonicalFolderURL(folder)
                if seen.insert(canonicalFolder.path).inserted {
                    results.append(canonicalFolder)
                }
            }
        }

        return results
    }

    // Intake only needs the first match. Conversion uses the same filter for every page.
    nonisolated static func imageFiles(in folder: URL) -> FileManager.DirectoryEnumerator? {
        FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )
    }

    nonisolated static func isImage(_ url: URL) -> Bool {
        guard imageExts.contains(url.pathExtension.lowercased()) else { return false }
        var isDirectory: ObjCBool = false
        // Keep unreadable entries (including broken links) so packing fails instead of silently dropping a page.
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return !isDirectory.boolValue
    }

    private nonisolated static func hasDirectImages(in folder: URL) -> Bool {
        guard let files = imageFiles(in: folder) else { return false }
        for case let url as URL in files {
            if Task.isCancelled { return false }
            if isImage(url) { return true }
        }
        return false
    }

    /// Returns [] for empty folders or images buried 3+ levels deep.
    private nonisolated static func resolveComicFolders(_ url: URL) -> [URL] {
        let folderURL = canonicalFolderURL(url)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        if hasDirectImages(in: folderURL) {
            return [folderURL]
        }

        guard let children = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let subdirs = children.filter { child in
            var childIsDir: ObjCBool = false
            fm.fileExists(atPath: child.path, isDirectory: &childIsDir)
            return childIsDir.boolValue
        }

        let subdirsWithImages = subdirs.filter { hasDirectImages(in: $0) }
        if !subdirsWithImages.isEmpty {
            return subdirsWithImages.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
        }

        return []
    }

    private nonisolated static func canonicalFolderURL(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}
