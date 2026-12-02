// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Tests
{
    using System;
    using System.Collections.Generic;
    using System.IO;
    using System.Linq;
    using System.Reflection;
    using System.Runtime.CompilerServices;
    using FoxIPTV.Classes;

    internal static class TestSettingsFile
    {
        [ModuleInitializer]
        internal static void KeepTheRealSettingsUntouched()
        {
            var path = Path.Combine(Path.GetTempPath(), "FoxIPTV.Tests", "settings.json");

            Directory.CreateDirectory(Path.GetDirectoryName(path));

            typeof(Settings).GetField("_filePath", BindingFlags.NonPublic | BindingFlags.Instance).SetValue(TvCore.Settings, path);
        }
    }

    public class FavoritesTests
    {
        private static Channel Make(string id, string stream) => new Channel { Id = id, Stream = new Uri($"https://one.example/{stream}.m3u8") };

        [Fact]
        public void TestsUseTheirOwnSettingsFile()
        {
            var path = (string)typeof(Settings).GetField("_filePath", BindingFlags.NonPublic | BindingFlags.Instance).GetValue(TvCore.Settings);

            Assert.StartsWith(Path.GetTempPath(), path);
        }

        [Fact]
        public void SharedOrMissingIds_StarOneChannelOnly()
        {
            var channels = new List<Channel> { Make("same", "1"), Make("same", "2"), Make(string.Empty, "3"), Make(null, "4"), Make("own", "5") };
            var shared = Favorites.SharedIds(channels);
            var favorites = new HashSet<string>();

            Favorites.Toggle(favorites, channels[1], channels, shared);
            Favorites.Toggle(favorites, channels[2], channels, shared);

            Assert.Equal(new[] { false, true, true, false, false }, channels.Select(x => Favorites.Contains(favorites, x)));

            Favorites.Toggle(favorites, channels[1], channels, shared);
            Favorites.Toggle(favorites, channels[2], channels, shared);

            Assert.Empty(favorites);
        }

        [Fact]
        public void UniqueIds_AreStillSavedById()
        {
            var channels = new List<Channel> { Make("own", "1"), Make("other", "2") };
            var favorites = new HashSet<string>();

            Favorites.Toggle(favorites, channels[0], channels, Favorites.SharedIds(channels));

            Assert.Equal("own", Assert.Single(favorites));
            Assert.True(Favorites.Contains(favorites, Make("own", "moved")));
        }

        [Theory]
        [InlineData("same")]
        [InlineData("")]
        public void OldSharedStar_StaysOnTheOthersWhenOneIsRemoved(string id)
        {
            var channels = new List<Channel> { Make(id, "1"), Make(id, "2"), Make(id, "3") };
            var favorites = new HashSet<string> { id };

            Assert.All(channels, x => Assert.True(Favorites.Contains(favorites, x)));

            Favorites.Toggle(favorites, channels[1], channels, Favorites.SharedIds(channels));

            Assert.Equal(new[] { true, false, true }, channels.Select(x => Favorites.Contains(favorites, x)));
        }

        [Fact]
        public void Next_SkipsWhatIsNotAllowedAndWraps()
        {
            var allowed = new HashSet<int> { 1, 4 };

            Assert.Equal(4, Favorites.Next(6, 1, true, allowed.Contains));
            Assert.Equal(1, Favorites.Next(6, 4, true, allowed.Contains));
            Assert.Equal(4, Favorites.Next(6, 1, false, allowed.Contains));
            Assert.Equal(4, Favorites.Next(6, 2, true, allowed.Contains));
            Assert.Equal(1, Favorites.Next(6, 2, false, allowed.Contains));
            Assert.Equal(0, Favorites.Next(6, 5, true, x => true));
            Assert.Equal(5, Favorites.Next(6, 0, false, x => true));
            Assert.Equal(-1, Favorites.Next(6, 0, true, x => false));
            Assert.Equal(-1, Favorites.Next(0, 0, true, x => true));
        }
    }
}
