using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text;

// Build and run (Mono or .NET Framework):
//   mcs -sdk:4.5 -main:PCDisplaySwitch.PayloadIntegrityTests -r:System.IO.Compression.dll -r:System.Windows.Forms.dll \
//       -out:payload-tests.exe launcher/PCDisplaySwitch.Launcher.cs launcher/PayloadIntegrity.cs tests/launcher/PayloadIntegrityTests.cs
//   mono payload-tests.exe
// Output: one "TEST <PASS|FAIL> <name>" line per test; exit code 1 if any test fails.
namespace PCDisplaySwitch
{
    internal static class PayloadIntegrityTests
    {
        private static int passed, failed;
        private static string workRoot;

        private static int Main()
        {
            workRoot = Path.Combine(Path.GetTempPath(), "pcds-payload-tests-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(workRoot);
            try
            {
                RunAll();
            }
            finally
            {
                try { Directory.Delete(workRoot, true); } catch { }
            }
            Console.WriteLine("SUMMARY pass=" + passed + " fail=" + failed);
            return failed == 0 ? 0 : 1;
        }

        private static void Check(string name, bool condition)
        {
            if (condition) passed++; else failed++;
            Console.WriteLine("TEST " + (condition ? "PASS" : "FAIL") + " " + name);
        }

        private static bool Throws(Action action)
        {
            try { action(); return false; }
            catch (InvalidDataException) { return true; }
        }

        private static string Hash(byte[] data)
        {
            using (MemoryStream ms = new MemoryStream(data)) return PayloadIntegrity.Sha256Hex(ms);
        }

        private static byte[] Bytes(string text) { return Encoding.UTF8.GetBytes(text); }

        private sealed class Item
        {
            public string Name; public byte[] Data;
            public Item(string n, byte[] d) { Name = n; Data = d; }
        }

        private static byte[] BuildZip(IList<Item> items)
        {
            using (MemoryStream ms = new MemoryStream())
            {
                using (ZipArchive zip = new ZipArchive(ms, ZipArchiveMode.Create, true))
                {
                    foreach (Item item in items)
                    {
                        ZipArchiveEntry e = zip.CreateEntry(item.Name);
                        using (Stream s = e.Open()) s.Write(item.Data, 0, item.Data.Length);
                    }
                }
                return ms.ToArray();
            }
        }

        private static string ManifestText(IList<Item> items)
        {
            StringBuilder sb = new StringBuilder(PayloadIntegrity.ManifestHeader + "\n");
            foreach (Item item in items) sb.Append(Hash(item.Data) + "\t" + item.Data.Length + "\t" + item.Name + "\n");
            return sb.ToString();
        }

        private static List<Item> GoodItems()
        {
            List<Item> items = new List<Item>();
            items.Add(new Item("Start-PCDisplaySwitch.ps1", Bytes("# start")));
            items.Add(new Item("PCDisplaySwitch.ps1", Bytes("# main script")));
            items.Add(new Item("assets/logo.png", new byte[] { 1, 2, 3, 4, 5 }));
            return items;
        }

        private static string Fresh(string name)
        {
            string dir = Path.Combine(workRoot, name + "-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(dir);
            return dir;
        }

        private static bool ExtractFails(IList<Item> zipItems, string manifestText)
        {
            string dir = Fresh("extract");
            byte[] zip = BuildZip(zipItems);
            Dictionary<string, ManifestEntry> manifest = PayloadIntegrity.ParseManifest(manifestText);
            return Throws(delegate { using (MemoryStream ms = new MemoryStream(zip)) PayloadIntegrity.ExtractAndVerify(ms, manifest, dir); });
        }

        private static void RunAll()
        {
            List<Item> good = GoodItems();
            string goodManifest = ManifestText(good);
            byte[] goodZip = BuildZip(good);
            Dictionary<string, ManifestEntry> manifest = PayloadIntegrity.ParseManifest(goodManifest);
            const string Main = "Start-PCDisplaySwitch.ps1";
            Func<Stream> open = delegate { return new MemoryStream(goodZip); };

            // Manifest parsing
            Check("manifest: valid manifest parses", manifest.Count == 3);
            Check("manifest: bad header rejected", Throws(delegate { PayloadIntegrity.ParseManifest("WRONG\n" + goodManifest); }));
            Check("manifest: empty manifest rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\n"); }));
            Check("manifest: short hash rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\nabc\t1\ta.txt\n"); }));
            Check("manifest: uppercase hash rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\n" + new string('A', 64) + "\t1\ta.txt\n"); }));
            Check("manifest: negative size rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\n" + new string('a', 64) + "\t-1\ta.txt\n"); }));
            Check("manifest: traversal path rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\n" + new string('a', 64) + "\t1\t../a.txt\n"); }));
            Check("manifest: duplicate path rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\n" + new string('a', 64) + "\t1\ta.txt\n" + new string('b', 64) + "\t1\ta.txt\n"); }));
            Check("manifest: case-insensitive duplicate rejected", Throws(delegate { PayloadIntegrity.ParseManifest(PayloadIntegrity.ManifestHeader + "\n" + new string('a', 64) + "\t1\ta.txt\n" + new string('b', 64) + "\t1\tA.TXT\n"); }));

            // Entry-name safety
            string[] unsafeNames = { "../evil.txt", "a/../../evil.txt", "/abs/evil.txt", "C:/evil.txt", "a\\b.txt", "a//b.txt", "./a.txt", "a/./b.txt", "stream.txt:ads", "CON", "nul.txt", "assets/COM1.png", "trail.", "trail /x.txt", "bad|name.txt", "ctl\u0001.txt", "" };
            foreach (string name in unsafeNames)
            {
                string captured = name;
                Check("entry name rejected: " + (captured.Length == 0 ? "<empty>" : captured.Replace("\u0001", "<ctl>")), Throws(delegate { PayloadIntegrity.ValidateEntryName(captured); }));
            }
            Check("entry name accepted: assets/fonts/Dastkhat-Bold.ttf", PayloadIntegrity.ValidateEntryName("assets/fonts/Dastkhat-Bold.ttf") == "assets/fonts/Dastkhat-Bold.ttf");

            // Extraction
            string okDir = Fresh("ok");
            using (MemoryStream ms = new MemoryStream(goodZip)) PayloadIntegrity.ExtractAndVerify(ms, manifest, okDir);
            Check("extract: valid payload verifies", File.Exists(Path.Combine(okDir, "PCDisplaySwitch.ps1")) && !File.Exists(Path.Combine(okDir, PayloadIntegrity.MarkerName)));

            List<Item> traversal = GoodItems(); traversal.Add(new Item("../evil.txt", Bytes("x")));
            Check("extract: traversal entry rejected", ExtractFails(traversal, goodManifest));
            List<Item> absolute = GoodItems(); absolute.Add(new Item("/evil.txt", Bytes("x")));
            Check("extract: absolute entry rejected", ExtractFails(absolute, goodManifest));
            List<Item> drive = GoodItems(); drive.Add(new Item("C:/evil.txt", Bytes("x")));
            Check("extract: drive-letter entry rejected", ExtractFails(drive, goodManifest));
            List<Item> backslash = GoodItems(); backslash.Add(new Item("assets\\evil.txt", Bytes("x")));
            Check("extract: backslash entry rejected", ExtractFails(backslash, goodManifest));
            List<Item> duplicate = GoodItems(); duplicate.Add(new Item("PCDisplaySwitch.ps1", Bytes("# main script")));
            Check("extract: duplicate entry rejected", ExtractFails(duplicate, goodManifest));
            List<Item> caseDuplicate = GoodItems(); caseDuplicate.Add(new Item("pcdisplayswitch.PS1", Bytes("# main script")));
            Check("extract: case-insensitive duplicate rejected", ExtractFails(caseDuplicate, goodManifest));
            List<Item> unlisted = GoodItems(); unlisted.Add(new Item("extra.ps1", Bytes("x")));
            Check("extract: entry missing from manifest rejected", ExtractFails(unlisted, goodManifest));
            List<Item> missing = GoodItems(); missing.RemoveAt(2);
            Check("extract: manifest file absent from archive rejected", ExtractFails(missing, goodManifest));
            List<Item> tampered = GoodItems(); tampered[1] = new Item("PCDisplaySwitch.ps1", Bytes("# MAIN script"));
            Check("extract: same-size tampered content rejected by hash", ExtractFails(tampered, goodManifest));
            List<Item> resized = GoodItems(); resized[1] = new Item("PCDisplaySwitch.ps1", Bytes("# main script plus"));
            Check("extract: size mismatch rejected", ExtractFails(resized, goodManifest));

            // Directory verification
            Check("verify: pristine directory accepted", !Throws(delegate { PayloadIntegrity.VerifyDirectory(okDir, manifest, false); }));
            string modified = Fresh("mod"); using (MemoryStream ms = new MemoryStream(goodZip)) PayloadIntegrity.ExtractAndVerify(ms, manifest, modified);
            File.WriteAllBytes(Path.Combine(modified, "assets", "logo.png"), new byte[] { 1, 2, 3, 4, 6 });
            Check("verify: modified same-size file rejected", Throws(delegate { PayloadIntegrity.VerifyDirectory(modified, manifest, false); }));
            string truncated = Fresh("trunc"); using (MemoryStream ms = new MemoryStream(goodZip)) PayloadIntegrity.ExtractAndVerify(ms, manifest, truncated);
            File.WriteAllBytes(Path.Combine(truncated, "PCDisplaySwitch.ps1"), new byte[0]);
            Check("verify: truncated file rejected", Throws(delegate { PayloadIntegrity.VerifyDirectory(truncated, manifest, false); }));
            string deleted = Fresh("del"); using (MemoryStream ms = new MemoryStream(goodZip)) PayloadIntegrity.ExtractAndVerify(ms, manifest, deleted);
            File.Delete(Path.Combine(deleted, "assets", "logo.png"));
            Check("verify: deleted file rejected", Throws(delegate { PayloadIntegrity.VerifyDirectory(deleted, manifest, false); }));
            string extra = Fresh("extra"); using (MemoryStream ms = new MemoryStream(goodZip)) PayloadIntegrity.ExtractAndVerify(ms, manifest, extra);
            File.WriteAllText(Path.Combine(extra, "planted.dll"), "x");
            Check("verify: unexpected extra file rejected", Throws(delegate { PayloadIntegrity.VerifyDirectory(extra, manifest, false); }));

            // Runtime cache
            string tag = "9.9.9-" + Hash(goodZip);
            Check("cache: tag uses the full 64-character SHA-256", tag.Substring(tag.IndexOf('-') + 1).Length == 64);
            string root = Fresh("runtime");
            string target = PayloadIntegrity.EnsureRuntime(root, tag, open, manifest, Main, null);
            string marker = Path.Combine(target, PayloadIntegrity.MarkerName);
            Check("cache: first run extracts, verifies and writes marker", File.Exists(marker) && File.ReadAllText(marker).Trim() == tag && File.Exists(Path.Combine(target, Main)));
            Check("cache: no staging directory left behind", Directory.GetDirectories(root).Length == 1);
            DateTime markerTime = File.GetLastWriteTimeUtc(marker);
            System.Threading.Thread.Sleep(1100);
            string again = PayloadIntegrity.EnsureRuntime(root, tag, open, manifest, Main, null);
            Check("cache: valid runtime is reused without re-extraction", again == target && File.GetLastWriteTimeUtc(marker) == markerTime);

            File.WriteAllText(Path.Combine(target, "PCDisplaySwitch.ps1"), "# corrupted cache");
            string repaired = PayloadIntegrity.EnsureRuntime(root, tag, open, manifest, Main, null);
            Check("cache: corrupted cached runtime is rejected and rebuilt", repaired == target && File.ReadAllText(Path.Combine(target, "PCDisplaySwitch.ps1")) == "# main script");
            Check("cache: rejected directory is cleaned up", Directory.GetDirectories(root).Length == 1);

            File.Delete(Path.Combine(target, PayloadIntegrity.MarkerName));
            PayloadIntegrity.EnsureRuntime(root, tag, open, manifest, Main, null);
            Check("cache: missing completion marker forces a verified rebuild", File.Exists(Path.Combine(target, PayloadIntegrity.MarkerName)));

            File.WriteAllText(Path.Combine(target, "injected.ps1"), "x");
            PayloadIntegrity.EnsureRuntime(root, tag, open, manifest, Main, null);
            Check("cache: injected extra file forces a verified rebuild", !File.Exists(Path.Combine(target, "injected.ps1")));

            // Failed extraction must leave a valid previous runtime in place and clean its staging directory.
            byte[] badZip = BuildZip(traversal);
            string newTag = "9.9.10-" + Hash(badZip);
            bool failed = false;
            try { PayloadIntegrity.EnsureRuntime(root, newTag, delegate { return new MemoryStream(badZip); }, manifest, Main, null); }
            catch (InvalidDataException) { failed = true; }
            Check("cache: unsafe payload aborts extraction", failed);
            Check("cache: failed extraction leaves no staging directory", Directory.GetDirectories(root).Length == 1);
            Check("cache: valid previous runtime survives failed extraction", Directory.Exists(target) && !Throws(delegate { PayloadIntegrity.VerifyDirectory(target, manifest, true); }));

            // Pruning only happens after a successful new extraction.
            string tag2 = "9.9.11-" + Hash(goodZip);
            string target2 = PayloadIntegrity.EnsureRuntime(root, tag2, open, manifest, Main, null);
            Check("cache: successful new runtime prunes the old one", Directory.Exists(target2) && !Directory.Exists(target));

            // Missing main script in manifest
            List<Item> noMain = new List<Item>(); noMain.Add(new Item("other.txt", Bytes("x")));
            Dictionary<string, ManifestEntry> noMainManifest = PayloadIntegrity.ParseManifest(ManifestText(noMain));
            Check("cache: manifest without main script rejected", Throws(delegate { PayloadIntegrity.EnsureRuntime(Fresh("nomain"), "t-" + new string('0', 64), delegate { return new MemoryStream(BuildZip(noMain)); }, noMainManifest, Main, null); }));
        }
    }
}
