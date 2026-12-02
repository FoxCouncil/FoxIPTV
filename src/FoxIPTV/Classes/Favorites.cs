// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Classes
{
    using System;
    using System.Collections.Generic;
    using System.Linq;

    public static class Favorites
    {
        public static HashSet<string> SharedIds(IEnumerable<Channel> channels)
        {
            return new HashSet<string>(channels.GroupBy(Id, StringComparer.Ordinal).Where(x => x.Key.Length == 0 || x.Skip(1).Any()).Select(x => x.Key), StringComparer.Ordinal);
        }

        public static bool Contains(ISet<string> favorites, Channel channel)
        {
            if (channel == null || favorites.Count == 0)
            {
                return false;
            }

            return favorites.Contains(Id(channel)) || channel.Stream != null && favorites.Contains(channel.Stream.ToString());
        }

        public static void Toggle(ISet<string> favorites, Channel channel, IEnumerable<Channel> channels, ISet<string> sharedIds)
        {
            var id = Id(channel);
            var address = channel.Stream?.ToString();

            if (!Contains(favorites, channel))
            {
                if (address != null && (id.Length == 0 || sharedIds.Contains(id)))
                {
                    favorites.Add(address);
                }
                else if (id.Length > 0)
                {
                    favorites.Add(id);
                }

                return;
            }

            if (favorites.Remove(id))
            {
                foreach (var other in channels.Where(x => x.Stream != null && Id(x) == id))
                {
                    favorites.Add(other.Stream.ToString());
                }
            }

            if (address != null)
            {
                favorites.Remove(address);
            }
        }

        public static int Next(int count, int from, bool up, Func<int, bool> allowed)
        {
            for (var step = 1; step <= count; step++)
            {
                var position = ((from + (up ? step : -step)) % count + count) % count;

                if (allowed(position))
                {
                    return position;
                }
            }

            return -1;
        }

        private static string Id(Channel channel) => channel.Id ?? string.Empty;
    }
}
