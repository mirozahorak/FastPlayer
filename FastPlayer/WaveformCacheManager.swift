import Foundation
import CryptoKit

class WaveformCacheManager {
    static let shared = WaveformCacheManager()
    
    private let fileManager = FileManager.default
    private let cacheDirectoryName = "WaveformCache"
    
    /// Regenerable data belongs in Caches (excluded from backups, purgeable by macOS),
    /// not in Documents where earlier versions put it.
    private var cacheDirectory: URL? {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(cacheDirectoryName)
    }

    private var legacyCacheDirectory: URL? {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(cacheDirectoryName)
    }

    /// Where the cache lives, for Settings.
    var cacheLocation: URL? { cacheDirectory }

    private init() {
        // Remove the old Documents/WaveformCache only if it holds nothing but cache files.
        if let legacy = legacyCacheDirectory,
           let contents = try? fileManager.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil),
           contents.allSatisfy({ $0.pathExtension == "waveform" }) {
            try? fileManager.removeItem(at: legacy)
        }
        createCacheDirectoryIfNeeded()
        prune()
    }
    
    private func createCacheDirectoryIfNeeded() {
        guard let cacheDir = cacheDirectory else { return }
        
        if !fileManager.fileExists(atPath: cacheDir.path) {
            try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }
    }
    
    func cacheKey(for url: URL) -> String? {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            let fileSize = attributes[.size] as? NSNumber ?? 0
            let modificationDate = attributes[.modificationDate] as? Date ?? Date()
            
            let fileName = url.lastPathComponent
            let sizeString = fileSize.stringValue
            
            let combinedString = "peaks-v2_\(url.standardizedFileURL.path)_\(fileName)_\(sizeString)_\(modificationDate.timeIntervalSince1970)"
            
            // Create a hash of the combined string for a shorter, consistent key
            let hash = SHA256.hash(data: Data(combinedString.utf8))
            return hash.compactMap { String(format: "%02x", $0) }.joined()
            
        } catch {
            print("Error creating cache key: \(error)")
            return nil
        }
    }
    
    func saveWaveformData(_ data: [Float], for url: URL) {
        guard let cacheKey = cacheKey(for: url),
              let cacheDir = cacheDirectory else { return }
        
        let cacheFileURL = cacheDir.appendingPathComponent("\(cacheKey).waveform")
        
        do {
            let dataToSave = try JSONEncoder().encode(data)
            try dataToSave.write(to: cacheFileURL, options: .atomic)
            prune()
        } catch {
            print("Error saving waveform data: \(error)")
        }
    }
    
    func loadWaveformData(for url: URL) -> [Float]? {
        guard let cacheKey = cacheKey(for: url),
              let cacheDir = cacheDirectory else { return nil }
        
        let cacheFileURL = cacheDir.appendingPathComponent("\(cacheKey).waveform")
        
        guard fileManager.fileExists(atPath: cacheFileURL.path) else { return nil }
        
        do {
            let data = try Data(contentsOf: cacheFileURL)
            let values = try JSONDecoder().decode([Float].self, from: data)
            guard values.count <= 1000, values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
            // The modification date doubles as "last used", so pruning drops the least recently used files.
            try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: cacheFileURL.path)
            return values
        } catch {
            print("Error loading waveform data: \(error)")
            // Remove corrupted cache file
            try? fileManager.removeItem(at: cacheFileURL)
            return nil
        }
    }
    
    func clearAllCache() {
        guard let cacheDir = cacheDirectory else { return }
        
        do {
            let contents = try fileManager.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)
            for fileURL in contents {
                try fileManager.removeItem(at: fileURL)
            }
        } catch {
            print("Error clearing cache: \(error)")
        }
    }
    
    /// Deletes the least recently used waveforms until the cache fits the limit from
    /// Settings (50 MB by default) and holds at most `WaveformCacheLimit.maxFiles` files.
    /// Returns the number of files removed.
    @discardableResult
    func prune(maxBytes: Int64? = WaveformCacheLimit.currentBytes,
               maxFiles: Int = WaveformCacheLimit.maxFiles) -> Int {
        guard let cacheDir = cacheDirectory,
              let contents = try? fileManager.contentsOfDirectory(
                at: cacheDir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        else { return 0 }

        var files = contents.compactMap { url -> (url: URL, size: Int64, used: Date)? in
            guard url.pathExtension == "waveform",
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(Int64(0)) { $0 + $1.size }
        let byteLimit = maxBytes ?? .max
        guard total > byteLimit || files.count > maxFiles else { return 0 }

        files.sort { $0.used < $1.used }  // oldest first
        var removed = 0
        while let oldest = files.first, total > byteLimit || files.count > maxFiles {
            files.removeFirst()
            if (try? fileManager.removeItem(at: oldest.url)) != nil {
                total -= oldest.size
                removed += 1
            }
        }
        return removed
    }

    func cacheSize() -> String {
        guard let cacheDir = cacheDirectory else { return String(localized: "Empty") }

        do {
            let contents = try fileManager.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey])
            guard !contents.isEmpty else { return String(localized: "Empty") }
            var totalSize: Int64 = 0

            for fileURL in contents {
                totalSize += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }

            // "0.0 MB" hid a non-empty cache, so show the file count and a scaled size.
            let size = ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
            // Plural forms come from Localizable.xcstrings.
            return String(localized: "\(contents.count) files · \(size)", comment: "Waveform cache: file count and total size")
        } catch {
            return String(localized: "Empty")
        }
    }
}