// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Classes
{
    using System;
    using System.IO;
    using System.Linq;
    using Newtonsoft.Json;
    using Newtonsoft.Json.Linq;

    public static class StatsFile
    {
        private static readonly object Lock = new object();

        private static string _path;

        public static void Open(string path)
        {
            lock (Lock)
            {
                _path = path;

                if (path == null || !File.Exists(path))
                {
                    return;
                }

                try
                {
                    Read(JObject.Parse(File.ReadAllText(path)));
                }
                catch (Exception ex)
                {
                    TvCore.LogError($"[Stats] Unable to read {path}: {ex.Message}");
                }
            }
        }

        public static void Save()
        {
            lock (Lock)
            {
                if (_path == null)
                {
                    return;
                }

                try
                {
                    var next = _path + ".new";

                    File.WriteAllText(next, Write().ToString(Formatting.None));
                    File.Move(next, _path, true);
                }
                catch (Exception ex)
                {
                    TvCore.LogError($"[Stats] Unable to write {_path}: {ex.Message}");
                }
            }
        }

        public static void Clear()
        {
            AdStats.Reset();
            TuneStats.Reset();

            Save();
        }

        private static JObject Write()
        {
            var ads = AdStats.Total();
            var tunes = TuneStats.Summary();

            return new JObject
            {
                ["ads"] = new JObject
                {
                    ["breaks"] = ads.Breaks,
                    ["ads"] = ads.Ads,
                    ["seconds"] = ads.Seconds,
                    ["channels"] = new JArray(AdStats.PerChannel().Select(x => new JObject { ["channel"] = x.Channel, ["breaks"] = x.Breaks, ["ads"] = x.Ads, ["seconds"] = x.Seconds }))
                },
                ["tunes"] = new JObject
                {
                    ["count"] = tunes.Count,
                    ["total"] = tunes.Total,
                    ["fastest"] = tunes.Fastest,
                    ["slowest"] = tunes.Slowest,
                    ["recent"] = new JArray(TuneStats.Latest().Select(x => new JObject { ["what"] = x.What, ["milliseconds"] = x.Milliseconds, ["stage"] = x.SlowestStage, ["stageMilliseconds"] = x.SlowestMilliseconds }))
                }
            };
        }

        private static void Read(JObject root)
        {
            var ads = root["ads"] as JObject ?? new JObject();
            var tunes = root["tunes"] as JObject ?? new JObject();

            AdStats.Restore(Tally(ads), (ads["channels"] as JArray ?? new JArray()).OfType<JObject>().Select(Tally).ToList());

            TuneStats.Restore((int?)tunes["count"] ?? 0, (long?)tunes["total"] ?? 0, (long?)tunes["fastest"] ?? 0, (long?)tunes["slowest"] ?? 0, (tunes["recent"] as JArray ?? new JArray()).OfType<JObject>().Select(x => new Tune { What = (string)x["what"], Milliseconds = (long?)x["milliseconds"] ?? 0, SlowestStage = (string)x["stage"], SlowestMilliseconds = (long?)x["stageMilliseconds"] ?? 0 }).ToList());
        }

        private static AdTally Tally(JObject from)
        {
            return new AdTally { Channel = (string)from["channel"], Breaks = (int?)from["breaks"] ?? 0, Ads = (int?)from["ads"] ?? 0, Seconds = (double?)from["seconds"] ?? 0 };
        }
    }
}
