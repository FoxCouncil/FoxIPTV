// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Classes
{
    using System;
    using System.IO;
    using System.Runtime.InteropServices;

    public static unsafe class TvCore
    {
        private const int ErrorLevel = 1;

        private const int InfoLevel = 2;

        private const int DebugLevel = 3;

        private const int MessageLevel = 4;

        internal static delegate* unmanaged[Cdecl]<int, byte*, void> LogSink;

        public static string Version { get; internal set; } = "0.0.0";

        public static string TempPath { get; internal set; } = Path.Combine(Path.GetTempPath(), "FoxIPTV");

        public static string CachePath { get; internal set; } = Path.Combine(Path.GetTempPath(), "FoxIPTV", "cache");

        public static void LogError(string message) => Log(ErrorLevel, message);

        public static void LogInfo(string message) => Log(InfoLevel, message);

        public static void LogDebug(string message) => Log(DebugLevel, message);

        public static void LogMessage(string message) => Log(MessageLevel, message);

        private static void Log(int level, string message)
        {
            var sink = LogSink;

            if (sink == null || message == null)
            {
                return;
            }

            var text = Marshal.StringToCoTaskMemUTF8(message);

            try
            {
                sink(level, (byte*)text);
            }
            finally
            {
                Marshal.FreeCoTaskMem(text);
            }
        }
    }
}
