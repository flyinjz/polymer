import Polymer

/// A copy of what i2s knows, in a folder of the user's choice: the library with its playlists, plays and
/// likes, the settings and themes, and the listening history. Never the music, nor its covers (they are in
/// the files). To go back, quit i2s and put the files into the data folder.
@MainActor
enum DataBackup {
    /// Copies into a new folder inside `folder` and returns its path.
    static func write(from data: String, into folder: String, day: String, files: any FileSystem) throws(FileError) -> String {
        var target = Path.join(folder, "i2s backup " + day), n = 2
        while files.exists(target) { target = Path.join(folder, "i2s backup \(day) (\(n))"); n += 1 }
        try files.createDirectory(target)
        for name in try files.list(data) where name.hasSuffix(".json") {
            try files.write(try files.read(Path.join(data, name)), to: Path.join(target, name))
        }
        let history = Path.join(data, ListenHistory.folderName)
        if files.exists(history) {
            try files.createDirectory(Path.join(target, ListenHistory.folderName))
            for name in try files.list(history) where name.hasSuffix(".json") || name.hasSuffix(".jsonl") {
                try files.write(try files.read(Path.join(history, name)), to: Path.join(target, ListenHistory.folderName, name))
            }
        }
        return target
    }
}
