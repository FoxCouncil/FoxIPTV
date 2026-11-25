// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Classes
{
    using System;
    using System.Collections.Generic;
    using System.Globalization;
    using System.IO;
    using System.Linq;
    using System.Threading;

    public sealed class MediaFolderRead
    {
        public string Folder { get; init; }

        public bool Found { get; init; }

        public int Pictures { get; init; }

        public int Videos { get; init; }

        public string Failure { get; init; }

        public DateTime At { get; init; }
    }

    public static class MediaFolder
    {
        private static readonly HashSet<string> PictureTypes = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { ".png", ".jpg", ".jpeg", ".bmp", ".gif", ".webp" };

        private static readonly HashSet<string> VideoTypes = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { ".mp4", ".m4v", ".mkv", ".mov", ".webm", ".avi", ".wmv", ".ts" };

        private static int _unshown;

        public static MediaFolderRead LastRead { get; private set; }

        public static int Unshown => _unshown;

        public static bool IsPicture(string path) => PictureTypes.Contains(Path.GetExtension(path));

        public static bool IsVideo(string path) => VideoTypes.Contains(Path.GetExtension(path));

        public static void NoteUnshown()
        {
            Interlocked.Increment(ref _unshown);
        }

        public static List<string[]> Status(string folder)
        {
            return Status(folder, LastRead, Unshown);
        }

        public static List<string[]> Status(string folder, MediaFolderRead read, int unshown)
        {
            var chosen = !string.IsNullOrEmpty(folder);
            var current = chosen && read != null && string.Equals(read.Folder, folder, StringComparison.OrdinalIgnoreCase);
            var counted = current && read.Found && read.Failure == null;

            return new List<string[]>
            {
                new[] { "Folder", !chosen ? "None" : !current ? "Reading" : !read.Found ? "Missing" : read.Failure != null ? "Error" : "Found" },
                new[] { "Pictures", counted ? read.Pictures.ToString(CultureInfo.InvariantCulture) : "-" },
                new[] { "Videos", counted ? read.Videos.ToString(CultureInfo.InvariantCulture) : "-" },
                new[] { "Read", current ? read.At.ToLocalTime().ToString("HH:mm:ss", CultureInfo.InvariantCulture) : "-" },
                new[] { "Failed", unshown.ToString(CultureInfo.InvariantCulture) }
            };
        }

        public static List<string> Files(string folder)
        {
            if (string.IsNullOrEmpty(folder))
            {
                return new List<string>();
            }

            if (!Directory.Exists(folder))
            {
                LastRead = new MediaFolderRead { Folder = folder, At = DateTime.UtcNow };

                return new List<string>();
            }

            try
            {
                var files = Directory.EnumerateFiles(folder, "*", new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true }).Where(x => IsPicture(x) || IsVideo(x)).ToList();
                var pictures = files.Count(IsPicture);
                var videos = files.Count(IsVideo);

                LastRead = new MediaFolderRead { Folder = folder, Found = true, Pictures = pictures, Videos = videos, At = DateTime.UtcNow };

                TvCore.LogInfo($"[Ads] Media folder {folder}: {pictures} pictures, {videos} videos");

                return files;
            }
            catch (Exception ex)
            {
                LastRead = new MediaFolderRead { Folder = folder, Found = true, Failure = ex.Message, At = DateTime.UtcNow };

                TvCore.LogError($"[Ads] Reading the media folder failed: {ex.Message}");

                return new List<string>();
            }
        }
    }
}
