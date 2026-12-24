import Foundation
import UIKit

enum ArtworkStore {
    static func cachedURL(for songId: String) -> URL? {
        let url = fileURL(for: songId)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    
    @discardableResult
    static func saveArtwork(songId: String, from sourceURL: URL?) -> URL? {
        guard let sourceURL else { return cachedURL(for: songId) }
        
        if sourceURL.isFileURL, let data = try? Data(contentsOf: sourceURL) {
            return saveArtwork(songId: songId, data: data)
        }
        
        if let data = try? Data(contentsOf: sourceURL) {
            return saveArtwork(songId: songId, data: data)
        }
        
        return cachedURL(for: songId)
    }
    
    @discardableResult
    static func saveArtwork(songId: String, data: Data) -> URL? {
        let url = fileURL(for: songId)
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            print("Failed to cache artwork: \(error)")
            return nil
        }
    }
    
    static func jpegData(for songId: String, sourceURL: URL?) -> Data? {
        if let sourceURL, let data = try? Data(contentsOf: sourceURL), !data.isEmpty {
            return compressedJPEG(from: data) ?? data
        }
        if let cached = cachedURL(for: songId), let data = try? Data(contentsOf: cached) {
            return data
        }
        let temporaryURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(songId).jpg")
        if let data = try? Data(contentsOf: temporaryURL), !data.isEmpty {
            saveArtwork(songId: songId, data: data)
            return data
        }
        return nil
    }
    
    static func restoreArtwork(songId: String, base64: String?) -> URL? {
        if let cached = cachedURL(for: songId) {
            return cached
        }
        if let base64, let data = Data(base64Encoded: base64) {
            return saveArtwork(songId: songId, data: data)
        }
        return jpegData(for: songId, sourceURL: nil).flatMap { saveArtwork(songId: songId, data: $0) }
    }
    
    private static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PlayArtwork", isDirectory: true)
    }
    
    private static func fileURL(for songId: String) -> URL {
        let safeName = songId.replacingOccurrences(of: "/", with: "_")
        return directoryURL.appendingPathComponent("\(safeName).jpg")
    }
    
    private static func compressedJPEG(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return image.jpegData(compressionQuality: 0.7)
    }
}
