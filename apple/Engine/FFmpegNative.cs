// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Playback
{
    using System;
    using System.IO;
    using System.Runtime.InteropServices;
    using Classes;
    using FFmpeg.AutoGen;

    public static unsafe class FFmpegNative
    {
        private static readonly object Lock = new object();

        private static bool _initialized;

        private static av_log_set_callback_callback _logCallback;

        internal static string LibrariesFolder { get; set; } = AppContext.BaseDirectory;

        public static bool IsAvailable { get; private set; }

        public static string Version { get; private set; }

        public static string Failure { get; private set; }

        public static bool Initialize()
        {
            lock (Lock)
            {
                if (_initialized)
                {
                    return IsAvailable;
                }

                _initialized = true;

                try
                {
                    DynamicallyLoadedBindings.FunctionResolver = new BundledLibraries();

                    ffmpeg.RootPath = LibrariesFolder ?? string.Empty;

                    Version = ffmpeg.av_version_info();

                    _logCallback = OnLog;

                    ffmpeg.av_log_set_level(ffmpeg.AV_LOG_WARNING);
                    ffmpeg.av_log_set_callback(_logCallback);

                    IsAvailable = true;

                    TvCore.LogInfo($"[Player] FFmpeg {Version} loaded from {LibrariesFolder}");
                }
                catch (Exception ex)
                {
                    Failure = ex.Message;
                    IsAvailable = false;

                    TvCore.LogError($"[Player] FFmpeg failed to load: {ex.GetType().Name}: {ex.Message}");
                }

                return IsAvailable;
            }
        }

        public static string Error(int code)
        {
            var buffer = stackalloc byte[256];

            ffmpeg.av_strerror(code, buffer, 256);

            return $"{Marshal.PtrToStringAnsi((IntPtr)buffer)} ({code})";
        }

        public static void Check(int code, string what)
        {
            if (code < 0)
            {
                throw new PlayerException($"{what} failed: {Error(code)}");
            }
        }

        internal static string BundledName(string library, int version)
        {
            var framework = Path.Combine($"{library}.framework", library);

            return File.Exists(Path.Combine(LibrariesFolder ?? string.Empty, framework)) ? framework : $"lib{library}.{version}.dylib";
        }

        private static void OnLog(void* avcl, int level, string format, byte* vl)
        {
            if (level > ffmpeg.av_log_get_level())
            {
                return;
            }

            try
            {
                const int size = 1024;

                var line = stackalloc byte[size];
                var prefix = 1;

                ffmpeg.av_log_format_line2(avcl, level, format, vl, line, size, &prefix);

                var text = Marshal.PtrToStringUTF8((IntPtr)line)?.TrimEnd();

                if (string.IsNullOrEmpty(text))
                {
                    return;
                }

                if (level <= ffmpeg.AV_LOG_ERROR)
                {
                    TvCore.LogError($"[FFmpeg] {text}");
                }
                else
                {
                    TvCore.LogInfo($"[FFmpeg] {text}");
                }
            }
            catch (Exception)
            {
            }
        }

        private sealed class BundledLibraries : FunctionResolverBase
        {
            protected override string GetNativeLibraryName(string libraryName, int version)
            {
                return BundledName(libraryName, version);
            }

            protected override IntPtr LoadNativeLibrary(string libraryName)
            {
                return NativeLibrary.Load(libraryName);
            }

            protected override IntPtr FindFunctionPointer(IntPtr nativeLibraryHandle, string functionName)
            {
                return NativeLibrary.TryGetExport(nativeLibraryHandle, functionName, out var address) ? address : IntPtr.Zero;
            }
        }
    }

    public class PlayerException : Exception
    {
        public PlayerException(string message) : base(message)
        {
        }
    }
}
