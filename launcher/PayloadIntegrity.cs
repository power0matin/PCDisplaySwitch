using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;

namespace PCDisplaySwitch
{
    internal sealed class ManifestEntry
    {
        public readonly string Path;
        public readonly long Size;
        public readonly string Sha256;

        public ManifestEntry(string path, long size, string sha256)
        {
            Path = path;
            Size = size;
            Sha256 = sha256;
        }
    }

    // Integrity logic for the embedded runtime payload. Kept free of UI dependencies so it can be
    // exercised by tests/launcher/PayloadIntegrityTests.cs.
    internal static class PayloadIntegrity
    {
        internal const string ManifestHeader = "PCDS-PAYLOAD-MANIFEST/1";
        internal const string MarkerName = ".complete";
        private const int MaxPathLength = 200;
        private const int MaxSegmentLength = 100;
        private const int MaxEntries = 512;

        private static readonly string[] ReservedDeviceNames = new string[]
        {
            "CON", "PRN", "AUX", "NUL",
            "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
            "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
        };

        internal static string Sha256Hex(Stream stream)
        {
            using (SHA256 sha = SHA256.Create())
            {
                return ToHex(sha.ComputeHash(stream));
            }
        }

        internal static string Sha256HexOfFile(string path)
        {
            using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                return Sha256Hex(stream);
            }
        }

        private static string ToHex(byte[] bytes)
        {
            StringBuilder hex = new StringBuilder(bytes.Length * 2);
            for (int i = 0; i < bytes.Length; i++) hex.Append(bytes[i].ToString("x2"));
            return hex.ToString();
        }

        private static bool IsLowerHex64(string value)
        {
            if (value == null || value.Length != 64) return false;
            foreach (char c in value)
            {
                if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
            }
            return true;
        }

        // Returns the normalized relative path (forward slashes) or throws InvalidDataException.
        internal static string ValidateEntryName(string name)
        {
            if (string.IsNullOrEmpty(name)) throw new InvalidDataException("Payload entry has an empty name.");
            if (name.Length > MaxPathLength) throw new InvalidDataException("Payload entry path is too long.");
            if (name[0] == '/') throw new InvalidDataException("Absolute path in payload: " + name);
            if (name.IndexOf('\\') >= 0) throw new InvalidDataException("Backslash in payload path: " + name);
            if (name.IndexOf(':') >= 0) throw new InvalidDataException("Drive or stream specifier in payload path: " + name);
            foreach (char c in name)
            {
                if (c < 0x20 || c == 0x7F) throw new InvalidDataException("Control character in payload path.");
            }

            string[] segments = name.Split('/');
            foreach (string segment in segments)
            {
                if (segment.Length == 0) throw new InvalidDataException("Empty path segment in payload path: " + name);
                if (segment.Length > MaxSegmentLength) throw new InvalidDataException("Path segment too long in payload path.");
                if (segment == "." || segment == "..") throw new InvalidDataException("Traversal segment in payload path: " + name);
                if (segment[segment.Length - 1] == ' ' || segment[segment.Length - 1] == '.') throw new InvalidDataException("Segment ends with space or dot: " + name);
                if (segment.IndexOfAny(new char[] { '<', '>', '"', '|', '?', '*' }) >= 0) throw new InvalidDataException("Invalid character in payload path: " + name);
                int dot = segment.IndexOf('.');
                string stem = (dot >= 0 ? segment.Substring(0, dot) : segment).TrimEnd(' ').ToUpperInvariant();
                if (Array.IndexOf(ReservedDeviceNames, stem) >= 0) throw new InvalidDataException("Reserved device name in payload path: " + name);
            }
            return name;
        }

        // Manifest format (UTF-8, one entry per line): "<sha256 lower hex>\t<size>\t<relative/path>".
        internal static Dictionary<string, ManifestEntry> ParseManifest(string text)
        {
            if (text == null) throw new InvalidDataException("Payload manifest is missing.");
            string[] lines = text.Replace("\r\n", "\n").Split('\n');
            if (lines.Length == 0 || lines[0].Trim() != ManifestHeader) throw new InvalidDataException("Payload manifest header is invalid.");

            Dictionary<string, ManifestEntry> entries = new Dictionary<string, ManifestEntry>(StringComparer.OrdinalIgnoreCase);
            for (int i = 1; i < lines.Length; i++)
            {
                string line = lines[i];
                if (line.Length == 0) continue;
                string[] parts = line.Split('\t');
                if (parts.Length != 3) throw new InvalidDataException("Payload manifest line " + (i + 1) + " is malformed.");
                if (!IsLowerHex64(parts[0])) throw new InvalidDataException("Payload manifest line " + (i + 1) + " has an invalid SHA-256.");
                long size;
                if (!long.TryParse(parts[1], System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out size) || size < 0)
                    throw new InvalidDataException("Payload manifest line " + (i + 1) + " has an invalid size.");
                string path = ValidateEntryName(parts[2]);
                if (entries.ContainsKey(path)) throw new InvalidDataException("Duplicate path in payload manifest: " + path);
                entries.Add(path, new ManifestEntry(path, size, parts[0]));
                if (entries.Count > MaxEntries) throw new InvalidDataException("Payload manifest lists too many files.");
            }
            if (entries.Count == 0) throw new InvalidDataException("Payload manifest lists no files.");
            return entries;
        }

        private static void CopyExact(Stream input, Stream output, long expectedSize, string name)
        {
            byte[] buffer = new byte[81920];
            long total = 0;
            int read;
            while ((read = input.Read(buffer, 0, buffer.Length)) > 0)
            {
                total += read;
                if (total > expectedSize) throw new InvalidDataException("Payload entry exceeds its declared size: " + name);
                output.Write(buffer, 0, read);
            }
            if (total != expectedSize) throw new InvalidDataException("Payload entry is shorter than its declared size: " + name);
        }

        // Extracts every entry into stagingDir, rejecting unsafe or unlisted entries, then verifies the result.
        internal static void ExtractAndVerify(Stream zipStream, Dictionary<string, ManifestEntry> manifest, string stagingDir)
        {
            string stagingFull = Path.GetFullPath(stagingDir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (ZipArchive zip = new ZipArchive(zipStream, ZipArchiveMode.Read))
            {
                if (zip.Entries.Count > MaxEntries * 2) throw new InvalidDataException("Payload archive contains too many entries.");
                foreach (ZipArchiveEntry entry in zip.Entries)
                {
                    string full = entry.FullName;
                    bool isDirectory = full.EndsWith("/", StringComparison.Ordinal);
                    string relative = ValidateEntryName(isDirectory ? full.TrimEnd('/') : full);
                    if (!seen.Add(relative)) throw new InvalidDataException("Duplicate entry in payload archive: " + relative);
                    if (isDirectory)
                    {
                        if (entry.Length != 0) throw new InvalidDataException("Directory entry carries data: " + relative);
                        continue;
                    }

                    ManifestEntry expected;
                    if (!manifest.TryGetValue(relative, out expected)) throw new InvalidDataException("Payload entry is not listed in the integrity manifest: " + relative);
                    if (entry.Length != expected.Size) throw new InvalidDataException("Payload entry size does not match the integrity manifest: " + relative);

                    string destination = Path.GetFullPath(Path.Combine(stagingDir, relative.Replace('/', Path.DirectorySeparatorChar)));
                    if (!destination.StartsWith(stagingFull, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("Unsafe path in embedded payload.");
                    Directory.CreateDirectory(Path.GetDirectoryName(destination));
                    using (Stream input = entry.Open())
                    using (FileStream output = new FileStream(destination, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    {
                        CopyExact(input, output, expected.Size, relative);
                    }
                }
            }

            foreach (ManifestEntry entry in manifest.Values)
            {
                if (!seen.Contains(entry.Path)) throw new InvalidDataException("Payload archive is missing a manifest file: " + entry.Path);
            }
            VerifyDirectory(stagingDir, manifest, false);
        }

        // Throws InvalidDataException unless dir contains exactly the manifest files with matching size and SHA-256.
        internal static void VerifyDirectory(string dir, Dictionary<string, ManifestEntry> manifest, bool allowMarker)
        {
            if (!Directory.Exists(dir)) throw new InvalidDataException("Runtime directory is missing.");
            string root = Path.GetFullPath(dir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            HashSet<string> found = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            Stack<string> pending = new Stack<string>();
            pending.Push(root.TrimEnd(Path.DirectorySeparatorChar));
            while (pending.Count > 0)
            {
                string current = pending.Pop();
                foreach (string sub in Directory.GetDirectories(current))
                {
                    if ((new DirectoryInfo(sub).Attributes & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException("Reparse point inside runtime directory: " + sub);
                    pending.Push(sub);
                }
                foreach (string file in Directory.GetFiles(current))
                {
                    if ((new FileInfo(file).Attributes & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException("Reparse point inside runtime directory: " + file);
                    string relative = Path.GetFullPath(file).Substring(root.Length).Replace(Path.DirectorySeparatorChar, '/');
                    if (allowMarker && string.Equals(relative, MarkerName, StringComparison.Ordinal)) continue;
                    if (!manifest.ContainsKey(relative)) throw new InvalidDataException("Unexpected file in runtime directory: " + relative);
                    found.Add(relative);
                }
            }

            foreach (ManifestEntry entry in manifest.Values)
            {
                if (!found.Contains(entry.Path)) throw new InvalidDataException("Runtime file is missing: " + entry.Path);
                string path = Path.Combine(dir, entry.Path.Replace('/', Path.DirectorySeparatorChar));
                if (new FileInfo(path).Length != entry.Size) throw new InvalidDataException("Runtime file size mismatch: " + entry.Path);
                if (!string.Equals(Sha256HexOfFile(path), entry.Sha256, StringComparison.Ordinal)) throw new InvalidDataException("Runtime file hash mismatch: " + entry.Path);
            }
        }

        internal static bool IsValidRuntime(string target, string tag, Dictionary<string, ManifestEntry> manifest, string mainScript, Action<string> log)
        {
            try
            {
                if (!Directory.Exists(target)) return false;
                string marker = Path.Combine(target, MarkerName);
                if (!File.Exists(marker)) return false;
                if (File.ReadAllText(marker, Encoding.ASCII).Trim() != tag) return false;
                if (!manifest.ContainsKey(mainScript)) return false;
                VerifyDirectory(target, manifest, true);
                return true;
            }
            catch (Exception ex)
            {
                if (log != null) log("Cached runtime rejected: " + ex.Message);
                return false;
            }
        }

        internal static void TryDeleteDirectory(string path)
        {
            try { if (Directory.Exists(path)) Directory.Delete(path, true); } catch { }
        }

        // Returns a fully verified runtime directory for tag, extracting it atomically when needed.
        internal static string EnsureRuntime(string runtimeRoot, string tag, Func<Stream> openPayload, Dictionary<string, ManifestEntry> manifest, string mainScript, Action<string> log)
        {
            if (!manifest.ContainsKey(mainScript)) throw new InvalidDataException("The payload integrity manifest does not list " + mainScript + ".");
            string target = Path.Combine(runtimeRoot, tag);
            if (IsValidRuntime(target, tag, manifest, mainScript, log)) return target;

            Directory.CreateDirectory(runtimeRoot);
            string staging = Path.Combine(runtimeRoot, tag + ".tmp-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging);
            try
            {
                using (Stream payload = openPayload())
                {
                    if (payload == null) throw new InvalidOperationException("The embedded application payload is missing. Re-download PCDisplaySwitch.exe.");
                    ExtractAndVerify(payload, manifest, staging);
                }
                // The completion marker is written only after every file was verified.
                File.WriteAllText(Path.Combine(staging, MarkerName), tag, Encoding.ASCII);

                string rejected = null;
                if (Directory.Exists(target))
                {
                    if (IsValidRuntime(target, tag, manifest, mainScript, log))
                    {
                        TryDeleteDirectory(staging);
                        return target;
                    }
                    rejected = target + ".rejected-" + Guid.NewGuid().ToString("N");
                    Directory.Move(target, rejected);
                }
                try
                {
                    Directory.Move(staging, target);
                }
                catch (IOException)
                {
                    if (IsValidRuntime(target, tag, manifest, mainScript, log))
                    {
                        TryDeleteDirectory(staging);
                        if (rejected != null) TryDeleteDirectory(rejected);
                        return target;
                    }
                    throw;
                }
                if (rejected != null) TryDeleteDirectory(rejected);
            }
            catch
            {
                TryDeleteDirectory(staging);
                if (IsValidRuntime(target, tag, manifest, mainScript, log)) return target;
                throw;
            }

            PruneOldRuntimes(runtimeRoot, tag);
            return target;
        }

        // Runs only after a verified runtime is in place, so a valid previous runtime survives any failed extraction.
        internal static void PruneOldRuntimes(string runtimeRoot, string keepTag)
        {
            try
            {
                foreach (string dir in Directory.GetDirectories(runtimeRoot))
                {
                    string name = Path.GetFileName(dir);
                    if (string.Equals(name, keepTag, StringComparison.OrdinalIgnoreCase)) continue;
                    if (name.StartsWith(keepTag + ".tmp-", StringComparison.OrdinalIgnoreCase) &&
                        DateTime.UtcNow - Directory.GetLastWriteTimeUtc(dir) < TimeSpan.FromMinutes(15)) continue;
                    TryDeleteDirectory(dir);
                }
            }
            catch { }
        }
    }
}
