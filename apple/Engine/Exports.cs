// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Apple
{
    using System;
    using System.IO;
    using System.Linq;
    using System.Runtime.InteropServices;
    using Classes;
    using FFmpeg.AutoGen;
    using Playback;

    [StructLayout(LayoutKind.Sequential)]
    public unsafe struct EngineCallbacks
    {
        public void* Context;

        public delegate* unmanaged[Cdecl]<void*, int, byte*, void> State;

        public delegate* unmanaged[Cdecl]<void*, EngineInfo*, void> Info;

        public delegate* unmanaged[Cdecl]<void*, byte*, void> Caption;

        public delegate* unmanaged[Cdecl]<void*, int, void> Buffer;

        public delegate* unmanaged[Cdecl]<void*, void> CaptionTracks;
    }

    [StructLayout(LayoutKind.Sequential)]
    public unsafe struct EngineInfo
    {
        public byte* VideoCodec;

        public byte* AudioCodec;

        public double FrameRate;

        public int Width;

        public int Height;

        public int Interlaced;

        public int HardwareDecoding;

        public int AudioChannels;

        public int AudioRate;

        public int Captions;
    }

    [StructLayout(LayoutKind.Sequential)]
    public unsafe struct EngineFrame
    {
        public void* Frame;

        public void* PixelBuffer;

        public double Aspect;

        public double Time;

        public double Duration;

        public int Width;

        public int Height;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct EngineAds
    {
        public double SecondsLeft;

        public double AdSecondsLeft;

        public int InAd;

        public int AdNumber;

        public int AdTotal;
    }

    internal sealed unsafe class PlayerHost
    {
        public readonly Player Player = new Player();

        public EngineCallbacks Callbacks;

        public SwsContext* Scaler;

        public PlayerHost(EngineCallbacks callbacks)
        {
            Callbacks = callbacks;

            Player.StateChanged += OnState;
            Player.InfoChanged += OnInfo;
            Player.CaptionChanged += OnCaption;
            Player.BufferChanged += OnBuffer;
            Player.CaptionTracksChanged += OnCaptionTracks;
        }

        private void OnState(PlayerState state, string detail)
        {
            if (Callbacks.State == null)
            {
                return;
            }

            var text = Marshal.StringToCoTaskMemUTF8(detail);

            try
            {
                Callbacks.State(Callbacks.Context, (int)state, (byte*)text);
            }
            finally
            {
                Marshal.FreeCoTaskMem(text);
            }
        }

        private void OnInfo(StreamInfo info)
        {
            if (Callbacks.Info == null || info == null)
            {
                return;
            }

            var video = Marshal.StringToCoTaskMemUTF8(info.VideoCodec);
            var audio = Marshal.StringToCoTaskMemUTF8(info.AudioCodec);

            try
            {
                var packed = new EngineInfo
                {
                    VideoCodec = (byte*)video,
                    AudioCodec = (byte*)audio,
                    FrameRate = info.FrameRate,
                    Width = info.Width,
                    Height = info.Height,
                    Interlaced = info.Interlaced ? 1 : 0,
                    HardwareDecoding = info.HardwareDecoding ? 1 : 0,
                    AudioChannels = info.AudioChannels,
                    AudioRate = info.AudioRate,
                    Captions = info.Captions ? 1 : 0
                };

                Callbacks.Info(Callbacks.Context, &packed);
            }
            finally
            {
                Marshal.FreeCoTaskMem(video);
                Marshal.FreeCoTaskMem(audio);
            }
        }

        private void OnCaption(string caption)
        {
            if (Callbacks.Caption == null)
            {
                return;
            }

            var text = Marshal.StringToCoTaskMemUTF8(caption);

            try
            {
                Callbacks.Caption(Callbacks.Context, (byte*)text);
            }
            finally
            {
                Marshal.FreeCoTaskMem(text);
            }
        }

        private void OnBuffer(int percent)
        {
            if (Callbacks.Buffer != null)
            {
                Callbacks.Buffer(Callbacks.Context, percent);
            }
        }

        private void OnCaptionTracks()
        {
            if (Callbacks.CaptionTracks != null)
            {
                Callbacks.CaptionTracks(Callbacks.Context);
            }
        }

        public void Close()
        {
            Callbacks = default;

            Player.Dispose();

            if (Scaler != null)
            {
                ffmpeg.sws_freeContext(Scaler);

                Scaler = null;
            }
        }
    }

    public static unsafe class Exports
    {
        private const string SdlLibrary = "SDL3";

        private static string _librariesFolder;

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_engine_start")]
        public static int Start(byte* librariesFolder, byte* cacheFolder, byte* tempFolder, byte* version, delegate* unmanaged[Cdecl]<int, byte*, void> log)
        {
            try
            {
                TvCore.LogSink = log;
                TvCore.Version = Text(version) ?? TvCore.Version;
                TvCore.CachePath = Text(cacheFolder) ?? TvCore.CachePath;
                TvCore.TempPath = Text(tempFolder) ?? TvCore.TempPath;

                Directory.CreateDirectory(TvCore.CachePath);
                Directory.CreateDirectory(TvCore.TempPath);

                _librariesFolder = Text(librariesFolder) ?? AppContext.BaseDirectory;

                FFmpegNative.LibrariesFolder = _librariesFolder;

                NativeLibrary.SetDllImportResolver(typeof(SDL.SDL3).Assembly, LoadBundled);

                if (!FFmpegNative.Initialize())
                {
                    return 0;
                }

                if (OperatingSystem.IsIOS() || OperatingSystem.IsTvOS())
                {
                    SDL.SDL3.SDL_SetMainReady();
                }

                return AudioOutput.Initialize() ? 1 : 0;
            }
            catch (Exception ex)
            {
                TvCore.LogError($"[Engine] Start failed: {ex}");

                return 0;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_create")]
        public static void* Create(EngineCallbacks* callbacks)
        {
            try
            {
                return (void*)GCHandle.ToIntPtr(GCHandle.Alloc(new PlayerHost(callbacks == null ? default : *callbacks)));
            }
            catch (Exception ex)
            {
                TvCore.LogError($"[Engine] Create failed: {ex}");

                return null;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_destroy")]
        public static void Destroy(void* player)
        {
            if (player == null)
            {
                return;
            }

            var handle = GCHandle.FromIntPtr((IntPtr)player);

            Guard(() => (handle.Target as PlayerHost)?.Close());

            handle.Free();
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_play")]
        public static void Play(void* player, byte* address, int live, double liveDelay, int quiet, byte* label)
        {
            var host = Host(player);
            var text = Text(address);

            Guard(() =>
            {
                if (host == null || !Uri.TryCreate(text, UriKind.Absolute, out var uri))
                {
                    return;
                }

                host.Player.Play(new MediaRequest { Uri = uri, IsLive = live != 0, LiveDelay = liveDelay, Quiet = quiet != 0, Label = Text(label) });
            });
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_stop")]
        public static void Stop(void* player)
        {
            var host = Host(player);

            Guard(() => host?.Player.Stop());
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_set_muted")]
        public static void SetMuted(void* player, int muted)
        {
            var host = Host(player);

            Guard(() => host.Player.Muted = muted != 0);
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_set_ducked")]
        public static void SetDucked(void* player, int ducked)
        {
            var host = Host(player);

            Guard(() => host.Player.Ducked = ducked != 0);
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_set_volume")]
        public static void SetVolume(void* player, double volume)
        {
            var host = Host(player);

            Guard(() => host.Player.Volume = volume);
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_set_stereo_mode")]
        public static void SetStereoMode(void* player, int mode)
        {
            var host = Host(player);

            Guard(() => host.Player.StereoMode = Enum.IsDefined(typeof(StereoMode), mode) ? (StereoMode)mode : StereoMode.Stereo);
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_set_preferred_caption")]
        public static void SetPreferredCaption(void* player, byte* language)
        {
            var host = Host(player);
            var text = Text(language);

            Guard(() =>
            {
                host.Player.PreferredCaption = text;

                var track = text == null ? null : host.Player.CaptionTracks.FirstOrDefault(x => x.Matches(text));

                if (track != null)
                {
                    host.Player.SelectCaption(track.Id);
                }
            });
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_select_caption")]
        public static void SelectCaption(void* player, byte* id)
        {
            var host = Host(player);
            var text = Text(id);

            Guard(() => host.Player.SelectCaption(text));
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_caption_tracks")]
        public static byte* CaptionTracks(void* player)
        {
            var host = Host(player);

            try
            {
                var selected = host.Player.SelectedCaption;

                return (byte*)Marshal.StringToCoTaskMemUTF8(string.Join("\n", host.Player.CaptionTracks.Select(x => $"{x.Id}\t{x.Name}\t{x.Language}\t{(x.Id == selected ? 1 : 0)}")));
            }
            catch (Exception)
            {
                return null;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_stats")]
        public static byte* Stats(void* player)
        {
            var host = Host(player);

            try
            {
                return (byte*)Marshal.StringToCoTaskMemUTF8(host.Player.Stats?.ToString());
            }
            catch (Exception)
            {
                return null;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_tags")]
        public static byte* Tags(void* player)
        {
            var host = Host(player);

            try
            {
                var info = host.Player.Info;

                if (info == null || info.VideoCodec == null && info.AudioCodec == null)
                {
                    return null;
                }

                var tags = TvIconData.CreateData(info);

                return (byte*)Marshal.StringToCoTaskMemUTF8(string.Join("\n", new[] { tags.ClosedCaptioning ? "CC" : null, tags.VideoCodec, tags.VideoSize, tags.FrameRate, tags.AudioCodec, tags.AudioChannel, tags.AudioRate }.Where(x => !string.IsNullOrWhiteSpace(x))));
            }
            catch (Exception)
            {
                return null;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_text_free")]
        public static void FreeText(byte* text)
        {
            Marshal.FreeCoTaskMem((IntPtr)text);
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_player_take_frame")]
        public static int TakeFrame(void* player, double lead, EngineFrame* taken)
        {
            try
            {
                var frame = Host(player)?.Player.TakeFrame(lead);

                if (frame?.Frame == null || taken == null)
                {
                    frame?.Free();

                    return 0;
                }

                var av = frame.Frame;

                taken->Frame = av;
                taken->PixelBuffer = av->format == (int)AVPixelFormat.AV_PIX_FMT_VIDEOTOOLBOX ? av->data[3] : null;
                taken->Aspect = frame.DisplayAspect(0);
                taken->Time = frame.Time;
                taken->Duration = frame.Duration;
                taken->Width = av->width;
                taken->Height = av->height;

                return 1;
            }
            catch (Exception ex)
            {
                TvCore.LogError($"[Engine] TakeFrame failed: {ex.Message}");

                return 0;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_frame_copy_nv12")]
        public static int CopyNv12(void* player, void* frame, byte* luma, int lumaStride, byte* chroma, int chromaStride)
        {
            try
            {
                var host = Host(player);
                var av = (AVFrame*)frame;

                if (host == null || av == null || av->width <= 0 || av->height <= 0)
                {
                    return 0;
                }

                host.Scaler = ffmpeg.sws_getCachedContext(host.Scaler, av->width, av->height, (AVPixelFormat)av->format, av->width, av->height, AVPixelFormat.AV_PIX_FMT_NV12, (int)SwsFlags.SWS_BILINEAR, null, null, null);

                if (host.Scaler == null)
                {
                    return 0;
                }

                var target = new byte*[] { luma, chroma, null, null };
                var strides = new[] { lumaStride, chromaStride, 0, 0 };
                var sources = new byte*[] { av->data[0], av->data[1], av->data[2], av->data[3] };
                var sourceStrides = new[] { av->linesize[0], av->linesize[1], av->linesize[2], av->linesize[3] };

                ffmpeg.sws_scale(host.Scaler, sources, sourceStrides, 0, av->height, target, strides);

                return 1;
            }
            catch (Exception ex)
            {
                TvCore.LogError($"[Engine] Picture copy failed: {ex.Message}");

                return 0;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_frame_free")]
        public static void FreeFrame(void* frame)
        {
            var av = (AVFrame*)frame;

            if (av != null)
            {
                ffmpeg.av_frame_free(&av);
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_ads_reset")]
        public static void ResetAds()
        {
            Guard(AdDetector.Reset);
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_ads_state")]
        public static void AdsState(EngineAds* ads)
        {
            if (ads == null)
            {
                return;
            }

            ads->InAd = AdDetector.InAd ? 1 : 0;
            ads->AdNumber = AdDetector.AdNumber;
            ads->AdTotal = AdDetector.AdTotal;
            ads->SecondsLeft = AdDetector.SecondsLeft ?? -1;
            ads->AdSecondsLeft = AdDetector.AdSecondsLeft ?? -1;
        }

        [UnmanagedCallersOnly(EntryPoint = "foxiptv_trace_begin")]
        public static void BeginTrace(byte* what)
        {
            var text = Text(what);

            Guard(() => PlaybackTrace.Begin(text));
        }

        private static PlayerHost Host(void* player)
        {
            return player == null ? null : GCHandle.FromIntPtr((IntPtr)player).Target as PlayerHost;
        }

        private static string Text(byte* text)
        {
            return text == null ? null : Marshal.PtrToStringUTF8((IntPtr)text);
        }

        private static void Guard(Action action)
        {
            try
            {
                action();
            }
            catch (Exception ex)
            {
                TvCore.LogError($"[Engine] {ex.Message}");
            }
        }

        private static IntPtr LoadBundled(string library, System.Reflection.Assembly assembly, DllImportSearchPath? searchPath)
        {
            if (library != SdlLibrary || _librariesFolder == null)
            {
                return IntPtr.Zero;
            }

            foreach (var candidate in new[] { Path.Combine(_librariesFolder, $"{SdlLibrary}.framework", SdlLibrary), Path.Combine(_librariesFolder, $"lib{SdlLibrary}.dylib") })
            {
                if (File.Exists(candidate) && NativeLibrary.TryLoad(candidate, out var handle))
                {
                    return handle;
                }
            }

            return IntPtr.Zero;
        }
    }
}
