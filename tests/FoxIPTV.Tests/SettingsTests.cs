// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Tests
{
    using System;
    using System.Linq;
    using System.Text;
    using Avalonia.Controls;
    using Avalonia.Headless.XUnit;
    using Avalonia.Markup.Xaml.Styling;
    using Avalonia.Threading;
    using Avalonia.VisualTree;
    using FoxIPTV.Classes;
    using FoxIPTV.Playback.Hls;
    using FoxIPTV.Playback.Video;
    using FoxIPTV.Views;
    using Newtonsoft.Json;

    public class SettingsTests
    {
        private static HlsPlaylist LivePlaylist(int pieces, double seconds)
        {
            var text = new StringBuilder("#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:100\n");

            for (var i = 0; i < pieces; i++)
            {
                text.Append($"#EXTINF:{seconds:0.0},\npiece{i}.ts\n");
            }

            return HlsPlaylist.Parse(text.ToString(), new Uri("https://cdn.example/live/index.m3u8"));
        }

        [Fact]
        public void LiveDelay_StartsThatFarBehindTheNewestPiece()
        {
            var playlist = LivePlaylist(20, 2);

            Assert.Equal(115, HlsLoader.StartSequence(playlist, 10));
            Assert.Equal(117, HlsLoader.StartSequence(playlist, 0));
            Assert.Equal(100, HlsLoader.StartSequence(playlist, 600));
        }

        [Fact]
        public void AdMessages_LoadWithoutDoubling()
        {
            var saved = JsonConvert.SerializeObject(new Settings());
            var settings = new Settings();

            JsonConvert.PopulateObject(saved, settings);
            JsonConvert.PopulateObject(saved, settings);

            Assert.Equal(new Settings().AdMessages, settings.AdMessages);
        }

        [Fact]
        public void DebugLog_IsOffUntilTheSettingsFileTurnsItOn()
        {
            var settings = new Settings();

            Assert.False(settings.DebugLog);

            JsonConvert.PopulateObject("{\"DebugLog\":true}", settings);

            Assert.True(settings.DebugLog);
        }

        [Fact]
        public void AdPicture_ComesFromTheOlderSettingsUntilItIsChosen()
        {
            var settings = new Settings();

            Assert.Equal(AdPicture.Shown, settings.AdPicture);

            JsonConvert.PopulateObject("{\"AdDim\":true}", settings);

            Assert.Equal(AdPicture.Dimmed, settings.AdPicture);

            JsonConvert.PopulateObject("{\"AdMediaFolder\":\"/media\"}", settings);

            Assert.Equal(AdPicture.Media, settings.AdPicture);

            settings.AdPicture = AdPicture.Dimmed;

            var saved = JsonConvert.SerializeObject(settings);
            var loaded = new Settings();

            JsonConvert.PopulateObject(saved, loaded);

            Assert.Equal(AdPicture.Dimmed, loaded.AdPicture);
            Assert.Equal("/media", loaded.AdMediaFolder);
            Assert.DoesNotContain("\"AdPicture\"", saved);

            loaded.AdPicture = AdPicture.Shown;

            Assert.False(loaded.AdDim);
            Assert.Equal(AdPicture.Shown, loaded.AdPicture);
        }

        [Fact]
        public void MediaFolder_SaysWhatItFound()
        {
            var at = new DateTime(2026, 1, 2, 3, 4, 5, DateTimeKind.Local).ToUniversalTime();

            string Line(string folder, MediaFolderRead read, int unshown)
            {
                return string.Join(" | ", MediaFolder.Status(folder, read, unshown).Select(x => $"{x[0]} {x[1]}"));
            }

            Assert.Equal("Folder None | Pictures - | Videos - | Read - | Failed 0", Line(null, null, 0));
            Assert.Equal("Folder Reading | Pictures - | Videos - | Read - | Failed 0", Line("/media", null, 0));
            Assert.Equal("Folder Reading | Pictures - | Videos - | Read - | Failed 0", Line("/media", new MediaFolderRead { Folder = "/other", Found = true, At = at }, 0));
            Assert.Equal("Folder Missing | Pictures - | Videos - | Read 03:04:05 | Failed 0", Line("/media", new MediaFolderRead { Folder = "/media", At = at }, 0));
            Assert.Equal("Folder Error | Pictures - | Videos - | Read 03:04:05 | Failed 0", Line("/media", new MediaFolderRead { Folder = "/media", Found = true, Failure = "denied", At = at }, 0));
            Assert.Equal("Folder Found | Pictures 25388 | Videos 1 | Read 03:04:05 | Failed 3", Line("/media", new MediaFolderRead { Folder = "/media", Found = true, Pictures = 25388, Videos = 1, At = at }, 3));
        }

        [AvaloniaFact]
        public void SettingsWindow_HasItsFourTabs()
        {
            var window = new SettingsWindow();
            var tabs = window.FindControl<TabControl>("Tabs");

            Assert.Equal(new[] { "General", "My Media", "Ad Blocker", "Stats" }, tabs.Items.OfType<TabItem>().Select(x => ((StackPanel)x.Header).Children.OfType<TextBlock>().Single().Text));
            Assert.NotNull(window.FindControl<RadioButton>("AdMediaRadio"));
            Assert.Equal("Clear", window.FindControl<Button>("StatsClearButton").Content);
            Assert.Equal(10, window.FindControl<ComboBox>("TransparencyCombo").ItemCount);
            Assert.Equal(5, window.FindControl<ComboBox>("LiveDelayCombo").ItemCount);
        }

        [AvaloniaFact]
        public void SettingsWindow_ShowsStatsAndStatusAsRows()
        {
            StatsFile.Clear();

            AdStats.Observe("CBC News", true, 2, 75);
            AdStats.Observe("CBC News", false, 0, 1);
            TuneStats.Add("CBC News", 1250, "open", 800);

            try
            {
                var window = new SettingsWindow();

                window.Show();

                string[] Cells(string name)
                {
                    return window.FindControl<Grid>(name).Children.OfType<TextBlock>().Select(x => x.Text).ToArray();
                }

                Assert.Equal(new[] { "Channel", "Breaks", "Ads", "Time", "All", "1", "2", "1:15", "CBC News", "1", "2", "1:15" }, Cells("AdStatsGrid"));
                Assert.Equal(new[] { "Changes", "1", "Average", "1.25s", "Fastest", "1.25s", "Slowest", "1.25s" }, Cells("TuneStatsGrid"));
                Assert.Equal(new[] { "Recent", "Time", "Slowest Step", "CBC News", "1.25s", "open 800ms" }, Cells("TuneRecentGrid"));
                Assert.Equal(new[] { "Folder", "Pictures", "Videos", "Read", "Failed" }, Cells("MediaStatusGrid").Where((x, i) => i % 2 == 0));

                window.FindControl<Button>("StatsClearButton").RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent));

                Assert.Equal(new[] { "Channel", "Breaks", "Ads", "Time", "All", "0", "0", "0:00" }, Cells("AdStatsGrid"));
                Assert.Equal(new[] { "Recent", "Time", "Slowest Step" }, Cells("TuneRecentGrid"));

                window.Close();
            }
            finally
            {
                StatsFile.Clear();
            }
        }

        [Fact]
        public void StatsFile_KeepsTheStatsForTheNextStart()
        {
            var path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "foxiptv-stats-" + Guid.NewGuid().ToString("N") + ".json");

            try
            {
                StatsFile.Open(path);
                StatsFile.Clear();

                AdStats.Observe("CBC News", true, 1, 10);
                AdStats.Observe("CBC News", true, 3, 5);
                AdStats.Observe("CBC News", false, 0, 1);
                TuneStats.Add("CBC News", 1250, "open", 800);
                TuneStats.Add("Pluto Movies", 750, "picture", 400);

                AdStats.Reset();
                TuneStats.Reset();

                Assert.Equal(0, AdStats.Total().Breaks);

                StatsFile.Open(path);

                var total = AdStats.Total();
                var channel = AdStats.PerChannel().Single();
                var tunes = TuneStats.Summary();
                var latest = TuneStats.Latest();

                Assert.Equal(1, total.Breaks);
                Assert.Equal(3, total.Ads);
                Assert.Equal(15, total.Seconds, 3);
                Assert.Equal("CBC News", channel.Channel);
                Assert.Equal(3, channel.Ads);
                Assert.Equal((2, 2000L, 1000L, 750L, 1250L), tunes);
                Assert.Equal(new[] { "Pluto Movies", "CBC News" }, latest.Select(x => x.What));
                Assert.Equal("picture", latest[0].SlowestStage);
                Assert.Equal(400, latest[0].SlowestMilliseconds);

                StatsFile.Clear();
                StatsFile.Open(path);

                Assert.Equal(0, AdStats.Total().Breaks);
                Assert.Equal(0, TuneStats.Summary().Count);

                System.IO.File.WriteAllText(path, "not json");

                StatsFile.Open(path);

                Assert.Equal(0, AdStats.Total().Breaks);
            }
            finally
            {
                StatsFile.Open(null);
                StatsFile.Clear();

                System.IO.File.Delete(path);
                System.IO.File.Delete(path + ".new");
            }
        }

        [AvaloniaFact]
        public void MenuIcons_ShareTheCheckMarkColumn()
        {
            var plain = new MenuItem { Header = "Quit", Icon = new Image { Width = 16, Height = 16 } };
            var check = new MenuItem { Header = "Guide", ToggleType = MenuItemToggleType.CheckBox, IsChecked = true };
            var menu = new Menu { ItemsSource = new[] { new MenuItem { Header = "Top", ItemsSource = new[] { plain, check } } } };
            var window = new Window { Content = menu, Width = 400, Height = 300 };

            window.Styles.Add(new StyleInclude(new Uri("avares://FoxIPTV/")) { Source = new Uri("avares://FoxIPTV/Views/Styles.axaml") });
            window.Show();

            ((MenuItem)menu.ItemsSource.Cast<object>().First()).IsSubMenuOpen = true;
            Dispatcher.UIThread.RunJobs();

            var icon = plain.GetVisualDescendants().OfType<ContentControl>().Single(x => x.Name == "PART_IconPresenter");
            var tick = check.GetVisualDescendants().OfType<ContentControl>().Single(x => x.Name == "PART_ToggleIconPresenter");

            Assert.Equal(0, Grid.GetColumn(icon));
            Assert.Equal(0, Grid.GetColumn(tick));
            Assert.Equal(icon.Bounds.X, tick.Bounds.X, 1);
        }

        [Fact]
        public void FillSource_CropsTheSidesOrTopToCoverTheFrame()
        {
            Assert.Equal(new Avalonia.Rect(240, 0, 1440, 1080), VideoSurface.FillSource(1920, 1080, 16 / 9.0, 400, 300, true));
            Assert.Equal(new Avalonia.Rect(0, 60, 640, 360), VideoSurface.FillSource(640, 480, 4 / 3.0, 1600, 900, true));
            Assert.Equal(new Avalonia.Rect(0, 0, 640, 480), VideoSurface.FillSource(640, 480, 4 / 3.0, 1600, 900, false));
        }

        [AvaloniaFact]
        public void StatusBarText_IsAllCaps()
        {
            var label = new InkTextBlock { AllCaps = true, Text = "Buffer 87%" };

            Assert.Equal("BUFFER 87%", label.Text);

            label.Text = "Playing";

            Assert.Equal("PLAYING", label.Text);

            label.AllCaps = false;
            label.Text = "Playing";

            Assert.Equal("Playing", label.Text);
        }

        [Theory]
        [InlineData(0, 0, 0xFF3B3B)]
        [InlineData(25, 3, 0xFF3B3B)]
        [InlineData(55, 7, 0xFFC857)]
        [InlineData(100, 12, 0x3DDC84)]
        [InlineData(150, 12, 0x3DDC84)]
        public void BufferMeter_LightsAndColoursByLevel(double percent, int lit, int rgb)
        {
            var color = BufferMeter.LevelColor(percent);

            Assert.Equal(lit, BufferMeter.LitSegments(percent));
            Assert.Equal(rgb, (color.R << 16) | (color.G << 8) | color.B);
        }

        [Theory]
        [InlineData(new[] { 1.5 })]
        [InlineData(new[] { 0.5, 1.78, 1.33 })]
        [InlineData(new[] { 0.4, 0.4, 1.78, 1.5, 0.75, 1.0 })]
        [InlineData(new[] { 3.0, 3.0, 3.0, 0.3 })]
        public void Mosaic_FillsTheScreenEdgeToEdge(double[] aspects)
        {
            var cells = MosaicLayout.Arrange(aspects, 1600, 900);

            Assert.Equal(aspects.Length, cells.Count);
            Assert.Equal(1600 * 900, cells.Sum(x => x.Width * x.Height), 0);

            foreach (var row in cells.GroupBy(x => Math.Round(x.Y, 3)))
            {
                Assert.Equal(1600, row.Sum(x => x.Width), 3);
            }

            Assert.Equal(900, cells.Max(x => x.Bottom), 3);

            for (var i = 0; i < cells.Count; i++)
            {
                for (var j = i + 1; j < cells.Count; j++)
                {
                    Assert.False(cells[i].Intersects(cells[j]) && cells[i].Intersect(cells[j]).Width > 0.001 && cells[i].Intersect(cells[j]).Height > 0.001, $"cells {i} and {j} overlap");
                }
            }
        }

        private static void WaitFor(Func<bool> done)
        {
            var watch = System.Diagnostics.Stopwatch.StartNew();

            while (!done() && watch.Elapsed.TotalSeconds < 10)
            {
                Dispatcher.UIThread.RunJobs();
                System.Threading.Thread.Sleep(20);
            }
        }

        [AvaloniaFact]
        public void AdReel_ShowsPreloadedPicturesAtOnceAndLoadsTheNextSet()
        {
            var folder = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "foxiptv-reel-" + Guid.NewGuid().ToString("N"));

            System.IO.Directory.CreateDirectory(folder);

            try
            {
                var pictures = new[] { "iVBORw0KGgoAAAANSUhEUgAAACAAAAASCAIAAAC1qksFAAAAK0lEQVR4nGM8YWPDQEvARFPTGUYtIAKMxgFBMBpEBMFoEBEEo0FEENA8iAAGqQFk0/YocwAAAABJRU5ErkJggg==", "iVBORw0KGgoAAAANSUhEUgAAABIAAAAgCAIAAACQHr+mAAAALUlEQVR4nGM8YWPDQDpgIkMPw6g2LGA0JDHAaJBggNEgwQCjQYIBRoOEAR0AAHlzAYDe6SrJAAAAAElFTkSuQmCC", "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAALElEQVR4nGM8YWPDQA3ARBVTGEYNIgaMBjZhMBpGhMFoGBEGo2FEGAy+MAIAN6sBcEg+gikAAAAASUVORK5CYII=", "iVBORw0KGgoAAAANSUhEUgAAACgAAAAQCAIAAADrtar6AAAAMklEQVR4nGM8YWPDMBCAaUBsZRi1mI6AiZ6WIYNRi+kGmOhnFSoYtZhugIl+VjGMcIsB8yMBYCLbTj4AAAAASUVORK5CYII=" };

                for (var i = 0; i < 12; i++)
                {
                    System.IO.File.WriteAllBytes(System.IO.Path.Combine(folder, $"p{i}.png"), Convert.FromBase64String(pictures[i % pictures.Length]));
                }

                var mosaic = new Canvas();
                var surface = new VideoSurface();
                var panel = new Panel();

                panel.Children.Add(mosaic);
                panel.Children.Add(surface);

                var window = new Window { Content = panel, Width = 800, Height = 450 };

                window.Show();

                var reel = new AdReel(mosaic, surface);
                var nextSet = typeof(AdReel).GetField("_nextSet", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
                var pictureUntil = typeof(AdReel).GetField("_pictureUntil", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);

                reel.Prepare(folder);

                WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                Assert.True(reel.Start(folder));
                Assert.InRange(mosaic.Children.Count, 3, 6);
                Assert.NotNull(nextSet.GetValue(reel));

                var first = mosaic.Children[0];

                WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                pictureUntil.SetValue(reel, DateTime.MinValue);
                reel.Tick();

                Assert.InRange(mosaic.Children.Count, 3, 6);
                Assert.NotSame(first, mosaic.Children[0]);

                reel.Dispose();
            }
            finally
            {
                System.IO.Directory.Delete(folder, true);
            }
        }

        [AvaloniaFact]
        public void AdReel_ReadsTheFolderAgainWhenItWasGoneAtTheStart()
        {
            var folder = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "foxiptv-reel-" + Guid.NewGuid().ToString("N"));

            try
            {
                var mosaic = new Canvas();
                var surface = new VideoSurface();
                var panel = new Panel();

                panel.Children.Add(mosaic);
                panel.Children.Add(surface);

                var window = new Window { Content = panel, Width = 800, Height = 450 };

                window.Show();

                var reel = new AdReel(mosaic, surface);
                var files = typeof(AdReel).GetField("_files", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
                var nextSet = typeof(AdReel).GetField("_nextSet", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
                var scannedAt = typeof(AdReel).GetField("_scannedAt", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);

                reel.Prepare(folder);

                WaitFor(() => files.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                Assert.False(reel.HasFiles);
                Assert.False(reel.Start(folder));

                System.IO.Directory.CreateDirectory(folder);

                for (var i = 0; i < 12; i++)
                {
                    System.IO.File.WriteAllBytes(System.IO.Path.Combine(folder, $"p{i}.png"), Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAACAAAAASCAIAAAC1qksFAAAAK0lEQVR4nGM8YWPDQEvARFPTGUYtIAKMxgFBMBpEBMFoEBEEo0FEENA8iAAGqQFk0/YocwAAAABJRU5ErkJggg=="));
                }

                reel.Prepare(folder);

                Assert.False(reel.HasFiles);

                scannedAt.SetValue(reel, DateTime.UtcNow.AddSeconds(-11));

                reel.Prepare(folder);

                WaitFor(() => reel.HasFiles);
                WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                Assert.True(reel.Start(folder));
                Assert.InRange(mosaic.Children.Count, 3, 6);

                reel.Dispose();
            }
            finally
            {
                if (System.IO.Directory.Exists(folder))
                {
                    System.IO.Directory.Delete(folder, true);
                }
            }
        }

        [AvaloniaFact]
        public void AdReel_ShowsKeptPicturesWhenTheFolderIsGone()
        {
            var folder = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "foxiptv-reel-" + Guid.NewGuid().ToString("N"));

            System.IO.Directory.CreateDirectory(folder);

            try
            {
                var pictures = new[] { "iVBORw0KGgoAAAANSUhEUgAAACAAAAASCAIAAAC1qksFAAAAK0lEQVR4nGM8YWPDQEvARFPTGUYtIAKMxgFBMBpEBMFoEBEEo0FEENA8iAAGqQFk0/YocwAAAABJRU5ErkJggg==", "iVBORw0KGgoAAAANSUhEUgAAABIAAAAgCAIAAACQHr+mAAAALUlEQVR4nGM8YWPDQDpgIkMPw6g2LGA0JDHAaJBggNEgwQCjQYIBRoOEAR0AAHlzAYDe6SrJAAAAAElFTkSuQmCC", "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAALElEQVR4nGM8YWPDQA3ARBVTGEYNIgaMBjZhMBpGhMFoGBEGo2FEGAy+MAIAN6sBcEg+gikAAAAASUVORK5CYII=", "iVBORw0KGgoAAAANSUhEUgAAACgAAAAQCAIAAADrtar6AAAAMklEQVR4nGM8YWPDMBCAaUBsZRi1mI6AiZ6WIYNRi+kGmOhnFSoYtZhugIl+VjGMcIsB8yMBYCLbTj4AAAAASUVORK5CYII=" };

                for (var i = 0; i < 40; i++)
                {
                    System.IO.File.WriteAllBytes(System.IO.Path.Combine(folder, $"p{i}.png"), Convert.FromBase64String(pictures[i % pictures.Length]));
                }

                var mosaic = new Canvas();
                var surface = new VideoSurface();
                var panel = new Panel();

                panel.Children.Add(mosaic);
                panel.Children.Add(surface);

                var window = new Window { Content = panel, Width = 800, Height = 450 };

                window.Show();

                var reel = new AdReel(mosaic, surface);
                var nextSet = typeof(AdReel).GetField("_nextSet", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
                var pictureUntil = typeof(AdReel).GetField("_pictureUntil", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);

                reel.Prepare(folder);

                WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                Assert.True(reel.Start(folder));
                Assert.InRange(mosaic.Children.Count, 3, 6);

                WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                foreach (var file in System.IO.Directory.GetFiles(folder))
                {
                    System.IO.File.Delete(file);
                }

                for (var turn = 0; turn < 4; turn++)
                {
                    pictureUntil.SetValue(reel, DateTime.MinValue);
                    reel.Tick();

                    Assert.InRange(mosaic.Children.Count, 3, 6);

                    WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });
                }

                reel.Show(false, folder);

                Assert.False(reel.IsRunning);
                Assert.Empty(mosaic.Children);

                reel.Show(true, folder);

                Assert.True(reel.IsRunning);
                Assert.InRange(mosaic.Children.Count, 3, 6);

                var shown = mosaic.Children.ToList();

                reel.Show(true, folder);

                Assert.True(shown.SequenceEqual(mosaic.Children));

                WaitFor(() => nextSet.GetValue(reel) is System.Threading.Tasks.Task { IsCompleted: true });

                reel.Stop();

                Assert.Empty(mosaic.Children);
                Assert.True(reel.Start(folder));
                Assert.InRange(mosaic.Children.Count, 3, 6);
                Assert.True((DateTime)pictureUntil.GetValue(reel) > DateTime.UtcNow.AddSeconds(AdReel.PictureSeconds - 2));

                reel.Dispose();
            }
            finally
            {
                System.IO.Directory.Delete(folder, true);
            }
        }

        [Fact]
        public void AdStats_CountBreaksAdsAndTime()
        {
            AdStats.Reset();

            AdStats.Observe("CBC News", true, 1, 0.1);
            AdStats.Observe("CBC News", true, 1, 10);
            AdStats.Observe("CBC News", true, 3, 5);
            AdStats.Observe("CBC News", false, 0, 1);
            AdStats.Observe("Pluto Movies", true, 1, 15);

            var total = AdStats.Total();
            var channel = AdStats.PerChannel().Single(x => x.Channel == "CBC News");

            Assert.Equal(2, total.Breaks);
            Assert.Equal(4, total.Ads);
            Assert.Equal(30.1, total.Seconds, 3);
            Assert.Equal(3, channel.Ads);

            AdStats.Reset();
        }
    }
}
