// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Playback
{
    using System;
    using System.Collections.Generic;
    using System.Diagnostics;
    using System.Linq;
    using System.Threading;
    using System.Threading.Tasks;
    using Classes;
    using FFmpeg.AutoGen;
    using Hls;

    public sealed class PlaybackSession : ISourceEvents
    {
        private const double StartAudioSeconds = 0.25;

        private const double AudioAheadSeconds = 0.4;

        private const double RebufferSeconds = 3.0;

        private const double SoundDrySeconds = 0.05;

        private const double SoundRejoinLeadSeconds = 0.05;

        private static int _ids;

        private readonly Player _owner;

        private readonly MediaRequest _request;

        private readonly AudioOutput _audio;

        private readonly CancellationTokenSource _cts = new CancellationTokenSource();

        private readonly CancellationToken _token;

        private readonly Timeline _timeline = new Timeline();

        private readonly PacketQueue _videoPackets = new PacketQueue(2.0, 600);

        private readonly PacketQueue _audioPackets = new PacketQueue(2.0, 1500);

        private readonly WallClock _wall = new WallClock();

        private readonly DriftControl _drift = new DriftControl();

        private readonly List<Thread> _threads = new List<Thread>();

        private readonly List<Tuple<double, MediaChunk>> _pieceMarks = new List<Tuple<double, MediaChunk>>();

        private static readonly string[] EmbeddedCaptionIds = { "cc1", "cc3" };

        private readonly List<(double Time, string Track, string Text)> _captionMarks = new List<(double Time, string Track, string Text)>();

        private readonly List<CaptionTrack> _captionTracks = new List<CaptionTrack>();

        private readonly List<(double At, Action Fire)> _adMarks = new List<(double At, Action Fire)>();

        private readonly SubtitleTrack _subtitles = new SubtitleTrack();

        private readonly Stopwatch _age = Stopwatch.StartNew();

        private readonly object _infoLock = new object();

        private readonly StreamInfo _info = new StreamInfo();

        private HlsLoader _hls;

        private OpenedSource _opened;

        private Timer _monitor;

        private int _demuxersRunning;

        private int _demuxersStarted;

        private int _demuxersOpened;

        private volatile bool _expectVideo;

        private volatile bool _expectAudio;

        private volatile bool _videoReady;

        private volatile bool _audioReady;

        private volatile bool _started;

        private volatile bool _audioClock;

        private volatile bool _muxed;

        private volatile bool _buffering;

        private volatile bool _videoDone;

        private volatile bool _audioDone;

        private volatile bool _finished;

        private volatile bool _posterTaken;

        private volatile string _selectedCaption;

        private bool _captionChosen;

        private volatile ChunkQueue _subtitleQueue;

        private double _readySince = double.NaN;

        private long _bytes;

        private int _pieces;

        private long _lastPieceAt = -1;

        private long _lastPlaylistAt = -1;

        private long _framesDecoded;

        private long _framesShown;

        private long _underruns;

        private string _variant;

        private string _lastCaption;

        private int _audioSession;

        private int _monitoring;

        private double _driftAt = double.NaN;

        private double _driftLoggedAt;

        public PlaybackSession(Player owner, MediaRequest request, AudioOutput audio)
        {
            _owner = owner;
            _request = request;
            _audio = audio;
            _token = _cts.Token;

            Id = Interlocked.Increment(ref _ids);
        }

        public int Id { get; }

        public FrameQueue Frames { get; } = new FrameQueue(8);

        public bool IsStopped => _token.IsCancellationRequested;

        public double Clock
        {
            get
            {
                if (!_started)
                {
                    return double.NaN;
                }

                return _audioClock ? _audio.Clock : _wall.Now;
            }
        }

        public IReadOnlyList<CaptionTrack> CaptionTracks
        {
            get
            {
                lock (_captionTracks)
                {
                    return _captionTracks.ToList();
                }
            }
        }

        public string SelectedCaption => _selectedCaption;

        public void SelectCaption(string id)
        {
            lock (_captionTracks)
            {
                _captionChosen = true;
            }

            SelectCaptionTrack(id);

            _owner.ReportCaptionTracks(this);
        }

        public PlayerStats Stats
        {
            get
            {
                var now = _age.ElapsedMilliseconds;

                return new PlayerStats
                {
                    BufferedSeconds = BufferedSeconds(),
                    BufferTargetSeconds = RefillTarget,
                    BytesLoaded = Interlocked.Read(ref _bytes),
                    PiecesLoaded = _pieces,
                    LastPieceAgo = Interlocked.Read(ref _lastPieceAt) < 0 ? -1 : (now - Interlocked.Read(ref _lastPieceAt)) / 1000.0,
                    LastPlaylistAgo = Interlocked.Read(ref _lastPlaylistAt) < 0 ? -1 : (now - Interlocked.Read(ref _lastPlaylistAt)) / 1000.0,
                    FramesDecoded = Interlocked.Read(ref _framesDecoded),
                    FramesShown = Interlocked.Read(ref _framesShown),
                    FramesDropped = Frames.Dropped,
                    AudioUnderruns = Interlocked.Read(ref _underruns),
                    Clock = Clock,
                    TimedBySound = _audioClock,
                    Variant = _variant
                };
            }
        }

        public void Start()
        {
            _audioSession = _audio.Claim(Id);

            _monitor = new Timer(state => Monitor(), null, 100, 100);

            Task.Run(Open);
        }

        public void Stop()
        {
            if (!_cts.IsCancellationRequested)
            {
                _cts.Cancel();
            }

            _monitor?.Dispose();
        }

        public void Close()
        {
            Stop();

            Thread[] threads;

            lock (_threads)
            {
                threads = _threads.ToArray();
            }

            foreach (var thread in threads)
            {
                if (!thread.Join(TimeSpan.FromSeconds(5)))
                {
                    TvCore.LogError($"[Player] Session {Id}: thread {thread.Name} did not stop within 5s");
                }
            }

            _videoPackets.Clear();
            _audioPackets.Clear();
            Frames.Clear();

            try
            {
                _opened?.Dispose();
            }
            catch (Exception)
            {
            }

            TvCore.LogInfo($"[Player] Session {Id} closed after {_age.Elapsed.TotalSeconds:0.0}s: {Stats}");
        }

        private async Task Open()
        {
            try
            {
                _owner.Report(this, PlayerState.Opening, null);

                Trace("open", _request.Uri.Host);

                _opened = await OpenedSource.Open(_request, _token).ConfigureAwait(false);

                if (_token.IsCancellationRequested)
                {
                    return;
                }

                if (_opened.Playlist != null)
                {
                    Trace("playlist", _opened.Playlist.IsMaster ? $"{_opened.Playlist.Variants.Count} qualities" : $"{_opened.Playlist.Segments.Count} pieces");

                    Interlocked.Exchange(ref _lastPlaylistAt, _age.ElapsedMilliseconds);

                    _hls = new HlsLoader(_request, this, _token);
                    _hls.Start(_opened.Playlist);

                    var separateAudio = _hls.Audio != null;

                    _muxed = !separateAudio;

                    StartThread("demux", () => DemuxChunks(_hls.Main, true, !separateAudio, true));

                    if (separateAudio)
                    {
                        StartThread("demux audio", () => DemuxChunks(_hls.Audio, false, true, false));
                    }

                    OfferSubtitleTracks();
                }
                else if (_opened.Reader != null)
                {
                    Trace("plain stream");

                    _opened.Reader.OnBytes = count => Interlocked.Add(ref _bytes, count);

                    _muxed = true;

                    StartThread("demux", DemuxProgressive);
                }
                else
                {
                    _muxed = true;

                    StartThread("demux", DemuxUrl);
                }

                StartThread("video", VideoLoop);
                StartThread("audio", AudioLoop);
            }
            catch (OperationCanceledException)
            {
            }
            catch (Exception ex)
            {
                Fail($"{ex.GetType().Name}: {ex.Message}");
            }
        }

        private void StartThread(string name, Action body)
        {
            if (_token.IsCancellationRequested)
            {
                return;
            }

            if (name.StartsWith("demux", StringComparison.Ordinal))
            {
                Interlocked.Increment(ref _demuxersStarted);
            }

            var thread = new Thread(() =>
            {
                try
                {
                    body();
                }
                catch (OperationCanceledException)
                {
                }
                catch (Exception ex)
                {
                    if (!_token.IsCancellationRequested)
                    {
                        TvCore.LogError($"[Player] Session {Id} {name} thread failed: {ex.GetType().Name}: {ex.Message}\n{ex.StackTrace}");

                        Fail(ex.Message);
                    }
                }
            })
            {
                IsBackground = true,
                Name = $"Player {Id} {name}"
            };

            lock (_threads)
            {
                _threads.Add(thread);
            }

            thread.Start();
        }

        private void Fail(string why)
        {
            if (_token.IsCancellationRequested)
            {
                return;
            }

            TvCore.LogError($"[Player] Session {Id} failed: {why}");

            Trace("failed", why);

            _owner.Report(this, PlayerState.Failed, why);

            Stop();
        }

        public void OnProtected(string why)
        {
            if (_token.IsCancellationRequested)
            {
                return;
            }

            TvCore.LogInfo($"[Player] Session {Id}: copy-protected ({why})");

            Trace("copy-protected", why);

            _owner.Report(this, PlayerState.Protected, why);

            Stop();
        }

        public void OnSourceFailed(string why)
        {
            Fail(why);
        }

        public void OnPlaylist(string track, HlsPlaylist playlist, TimeSpan took)
        {
            Interlocked.Exchange(ref _lastPlaylistAt, _age.ElapsedMilliseconds);

            if (took.TotalSeconds > 3)
            {
                TvCore.LogError($"[Player] HLS {track} playlist took {took.TotalMilliseconds:0}ms");
            }
        }

        public void OnPiece(string track, MediaChunk chunk, TimeSpan took)
        {
            Interlocked.Add(ref _bytes, chunk.Data.Length);
            Interlocked.Increment(ref _pieces);
            Interlocked.Exchange(ref _lastPieceAt, _age.ElapsedMilliseconds);

            TraceOnce($"first {track} piece", $"{chunk.Data.Length / 1024}KB in {took.TotalMilliseconds:0}ms");

            if (chunk.Duration > 0 && took.TotalSeconds > chunk.Duration)
            {
                TvCore.LogError($"[Player] HLS {track} piece took {took.TotalSeconds:0.0}s for {chunk.Duration:0.0}s of media: {chunk.Url}");
            }
        }

        public void OnVariant(string description)
        {
            _variant = description;

            TraceQuality(description);
        }

        public bool IsLiveHls => _request.IsLive && _hls != null && _hls.IsLive;

        private double RefillTarget => _hls != null ? RebufferSeconds : 1.5;

        private double BufferedSeconds()
        {
            var queued = Math.Max(_videoPackets.Seconds, _audioPackets.Seconds);

            if (_hls != null)
            {
                queued += _hls.Audio == null ? _hls.Main.BufferedSeconds : Math.Min(_hls.Main.BufferedSeconds, _hls.Audio.BufferedSeconds);
            }

            return queued + (_audioClock ? _audio.QueuedSeconds : 0);
        }

        private unsafe void DemuxChunks(ChunkQueue queue, bool main, bool feedsAudio, bool feedsVideo)
        {
            Interlocked.Increment(ref _demuxersRunning);

            var state = new DemuxState();
            var packet = ffmpeg.av_packet_alloc();
            var skip = new byte[65536];

            try
            {
                while (!_token.IsCancellationRequested)
                {
                    var first = queue.Peek(_token);

                    if (first == null)
                    {
                        break;
                    }

                    var reader = new ChunkReader(queue, first.Period, _token);
                    var hint = first.IsInit ? "mov" : HlsLoader.Sniff(first.Data);

                    Demuxer demuxer;

                    try
                    {
                        demuxer = Demuxer.OpenCustom(reader.Read, null, hint, false, _token);
                    }
                    catch (Exception ex) when (!_token.IsCancellationRequested)
                    {
                        TvCore.LogError($"[Player] Session {Id}: period {first.Period} could not be opened ({ex.Message}), skipping it");

                        fixed (byte* buffer = skip)
                        {
                            while (reader.Read(buffer, skip.Length) > 0)
                            {
                            }
                        }

                        continue;
                    }

                    using (demuxer)
                    {
                        TvCore.LogInfo($"[Player] Session {Id}: period {first.Period} (run {first.Discontinuity}) {demuxer.Describe()}");

                        Pump(demuxer, main ? reader : null, first.Discontinuity, feedsVideo, feedsAudio, packet, state);
                    }

                    if (state.VideoParameters != null)
                    {
                        _videoPackets.Add(new PacketItem { Kind = PacketKind.Drain }, _token);
                    }

                    if (state.AudioParameters != null)
                    {
                        _audioPackets.Add(new PacketItem { Kind = PacketKind.Drain }, _token);
                    }
                }
            }
            finally
            {
                ffmpeg.av_packet_free(&packet);

                FinishDemux(state, feedsVideo, feedsAudio);
            }
        }

        private unsafe void DemuxProgressive()
        {
            var reader = _opened.Reader;

            DemuxWhole(() => Demuxer.OpenCustom(reader.Read, reader.CanSeek ? reader.Seek : null, null, true, _token));
        }

        private void DemuxUrl()
        {
            DemuxWhole(() => Demuxer.OpenUrl(_opened.Url, _request.Headers, _token));
        }

        private unsafe void DemuxWhole(Func<Demuxer> open)
        {
            Interlocked.Increment(ref _demuxersRunning);

            var state = new DemuxState();
            var packet = ffmpeg.av_packet_alloc();

            try
            {
                using (var demuxer = open())
                {
                    TvCore.LogInfo($"[Player] Session {Id}: {demuxer.Describe()}");

                    Pump(demuxer, null, 0, true, true, packet, state);
                }
            }
            finally
            {
                ffmpeg.av_packet_free(&packet);

                FinishDemux(state, true, true);
            }
        }

        private void FinishDemux(DemuxState state, bool feedsVideo, bool feedsAudio)
        {
            state.Free();

            if (_token.IsCancellationRequested)
            {
                return;
            }

            if (feedsVideo)
            {
                _videoPackets.Add(new PacketItem { Kind = PacketKind.End }, _token);
            }

            if (feedsAudio)
            {
                _audioPackets.Add(new PacketItem { Kind = PacketKind.End }, _token);
            }

            if (Interlocked.Decrement(ref _demuxersRunning) == 0)
            {
                TvCore.LogInfo($"[Player] Session {Id}: the source has ended");
            }
        }

        private sealed unsafe class DemuxState
        {
            public AVCodecParameters* VideoParameters;

            public AVCodecParameters* AudioParameters;

            public int Key = int.MinValue;

            public int PreviousKey = int.MinValue;

            public double LastVideo = double.NaN;

            public double LastAudio = double.NaN;

            public int Errors;

            public string LastId3;

            public void Free()
            {
                var video = VideoParameters;
                var audio = AudioParameters;

                if (video != null)
                {
                    ffmpeg.avcodec_parameters_free(&video);
                }

                if (audio != null)
                {
                    ffmpeg.avcodec_parameters_free(&audio);
                }

                VideoParameters = null;
                AudioParameters = null;
            }
        }

        private static unsafe bool SameCodec(AVCodecParameters* a, AVCodecParameters* b)
        {
            if (a == null || b == null || a->codec_id != b->codec_id || a->extradata_size != b->extradata_size)
            {
                return false;
            }

            for (var i = 0; i < a->extradata_size; i++)
            {
                if (a->extradata[i] != b->extradata[i])
                {
                    return false;
                }
            }

            return true;
        }

        private unsafe void Reconfigure(PacketQueue queue, AVStream* stream, ref AVCodecParameters* last)
        {
            if (SameCodec(last, stream->codecpar))
            {
                return;
            }

            var copy = ffmpeg.avcodec_parameters_alloc();

            ffmpeg.avcodec_parameters_copy(copy, stream->codecpar);

            if (last == null)
            {
                last = ffmpeg.avcodec_parameters_alloc();
            }

            ffmpeg.avcodec_parameters_copy(last, stream->codecpar);

            queue.Add(new PacketItem { Kind = PacketKind.Reconfigure, Parameters = copy }, _token);
        }

        private unsafe void Pump(Demuxer demuxer, ChunkReader reader, int key, bool feedsVideo, bool feedsAudio, AVPacket* packet, DemuxState state)
        {
            var videoIndex = feedsVideo ? demuxer.VideoIndex : -1;
            var audioIndex = feedsAudio ? demuxer.AudioIndex : -1;

            if (videoIndex >= 0)
            {
                _expectVideo = true;

                Reconfigure(_videoPackets, demuxer.Stream(videoIndex), ref state.VideoParameters);
            }

            if (audioIndex >= 0)
            {
                _expectAudio = true;

                Reconfigure(_audioPackets, demuxer.Stream(audioIndex), ref state.AudioParameters);
            }

            if (state.Key == int.MinValue || key != 0 || reader != null)
            {
                state.PreviousKey = state.Key == int.MinValue ? key : state.Key;
                state.Key = key;
            }

            Interlocked.Increment(ref _demuxersOpened);

            var firstPacket = true;
            var videoSeen = false;
            var audioSeen = false;

            while (!_token.IsCancellationRequested)
            {
                var result = demuxer.Read(packet);

                if (result == ffmpeg.AVERROR_EOF || result == ffmpeg.AVERROR_EXIT)
                {
                    break;
                }

                if (result == ffmpeg.AVERROR(ffmpeg.EAGAIN))
                {
                    Thread.Sleep(5);

                    continue;
                }

                if (result < 0)
                {
                    if (++state.Errors % 20 == 1)
                    {
                        TvCore.LogError($"[Player] Session {Id}: read error {FFmpegNative.Error(result)} ({state.Errors} so far)");
                    }

                    if (state.Errors > 200)
                    {
                        break;
                    }

                    continue;
                }

                var index = packet->stream_index;
                var isVideo = index == videoIndex;
                var isAudio = index == audioIndex;

                if (!isVideo && !isAudio)
                {
                    if (demuxer.SignalIndices.Contains(index))
                    {
                        OnSignal(packet, demuxer.Stream(index), state);
                    }

                    ffmpeg.av_packet_unref(packet);

                    continue;
                }

                if (ffmpeg.av_packet_get_side_data(packet, AVPacketSideDataType.AV_PKT_DATA_ENCRYPTION_INFO, null) != null)
                {
                    ffmpeg.av_packet_unref(packet);

                    OnProtected("encrypted samples");

                    return;
                }

                videoSeen |= isVideo;
                audioSeen |= isAudio;

                var stream = demuxer.Stream(index);
                var timeBase = ffmpeg.av_q2d(stream->time_base);
                var stamp = packet->pts != ffmpeg.AV_NOPTS_VALUE ? packet->pts : packet->dts;
                var duration = packet->duration > 0 ? packet->duration * timeBase : Estimate(stream);
                var mapped = double.NaN;

                if (stamp != ffmpeg.AV_NOPTS_VALUE)
                {
                    var seconds = stamp * timeBase;
                    var packetKey = state.Key;
                    var last = isVideo ? state.LastVideo : state.LastAudio;

                    mapped = seconds + _timeline.Offset(packetKey, seconds);

                    if (_timeline.IsJump(mapped, last))
                    {
                        var viaPrevious = seconds + _timeline.Offset(state.PreviousKey, seconds);

                        if (state.PreviousKey != state.Key && !_timeline.IsJump(viaPrevious, last))
                        {
                            packetKey = state.PreviousKey;
                            mapped = viaPrevious;
                        }
                        else
                        {
                            state.PreviousKey = state.Key;
                            state.Key = _timeline.NewRun();
                            packetKey = state.Key;

                            mapped = seconds + _timeline.Offset(packetKey, seconds);

                            TvCore.LogInfo($"[Player] Session {Id}: {(isVideo ? "video" : "audio")} time jumped from {last:0.000}s to source {seconds:0.000}s, joined at {mapped:0.000}s");
                        }
                    }

                    var offset = _timeline.Offset(packetKey, seconds);

                    Rewrite(packet, timeBase, offset);

                    _timeline.NoteEnd(mapped + duration);

                    if (isVideo)
                    {
                        state.LastVideo = mapped;

                        if (reader != null && _hls != null && _hls.SubtitleTracks.Count > 0)
                        {
                            _subtitles.NoteVideo(key, seconds, mapped);
                        }
                    }
                    else
                    {
                        state.LastAudio = mapped;
                    }
                }
                else
                {
                    packet->duration = (long)Math.Round(duration * ffmpeg.AV_TIME_BASE);
                    packet->time_base = new AVRational { num = 1, den = ffmpeg.AV_TIME_BASE };
                }

                if (firstPacket)
                {
                    firstPacket = false;

                    TraceOnce("first packet", demuxer.FormatName);
                }

                if (reader != null && !double.IsNaN(mapped))
                {
                    var started = reader.TakeStarted();

                    if (started != null)
                    {
                        lock (_pieceMarks)
                        {
                            foreach (var chunk in started.Where(x => !x.IsInit))
                            {
                                _pieceMarks.Add(Tuple.Create(mapped, chunk));
                            }
                        }
                    }
                }

                var copy = ffmpeg.av_packet_alloc();

                ffmpeg.av_packet_move_ref(copy, packet);

                (isVideo ? _videoPackets : _audioPackets).Add(new PacketItem { Kind = PacketKind.Packet, Packet = copy, Duration = duration }, _token);
            }

            if (!videoSeen)
            {
                state.LastVideo = double.NaN;
            }

            if (!audioSeen)
            {
                state.LastAudio = double.NaN;
            }
        }

        private unsafe void OnSignal(AVPacket* packet, AVStream* stream, DemuxState state)
        {
            if (packet->data == null || packet->size <= 0)
            {
                return;
            }

            var data = new ReadOnlySpan<byte>(packet->data, packet->size);

            if (stream->codecpar->codec_id == AVCodecID.AV_CODEC_ID_SCTE_35)
            {
                var signal = Scte35.Parse(data);

                if (signal == null)
                {
                    TvCore.LogInfo($"[Ads] SCTE-35 section of {packet->size} bytes could not be read: {Convert.ToHexString(data)}");

                    return;
                }

                if (signal.Time.HasValue)
                {
                    var seconds = signal.Time.Value / Scte35.Hz;

                    signal.PlayAt = seconds + _timeline.Offset(state.Key, seconds);
                }
                else
                {
                    signal.PlayAt = double.IsNaN(state.LastVideo) ? state.LastAudio : state.LastVideo;
                }

                TvCore.LogInfo($"[Ads] SCTE-35 {signal}, plays at {signal.PlayAt:0.000}s");

                AddAdMark(signal.PlayAt, () => AdDetector.ObserveSignal(signal));

                return;
            }

            var text = Scte35.DescribeId3(data);

            if (text != null && text != state.LastId3)
            {
                state.LastId3 = text;

                var stamp = packet->pts != ffmpeg.AV_NOPTS_VALUE ? packet->pts : packet->dts;
                var seconds = stamp == ffmpeg.AV_NOPTS_VALUE ? double.NaN : stamp * ffmpeg.av_q2d(stream->time_base);
                var mapped = double.IsNaN(seconds) ? double.NaN : seconds + _timeline.Offset(state.Key, seconds);

                TvCore.LogInfo($"[Ads] ID3 at {mapped:0.000}s: {text}");

                var progress = Scte35.ReadPlutoProgress(data);

                if (progress != null)
                {
                    AddAdMark(mapped, () => AdDetector.ObserveAdProgress(progress));
                }
            }
        }

        private void AddAdMark(double at, Action fire)
        {
            if (_request.Quiet)
            {
                return;
            }

            lock (_adMarks)
            {
                var index = _adMarks.FindIndex(x => x.At > at);

                _adMarks.Insert(index < 0 ? _adMarks.Count : index, (at, fire));
            }
        }

        private void Trace(string stage, string detail = null)
        {
            if (!_request.Quiet)
            {
                PlaybackTrace.Mark(stage, detail);
            }
        }

        private void TraceOnce(string stage, string detail = null)
        {
            if (!_request.Quiet)
            {
                PlaybackTrace.MarkOnce(stage, detail);
            }
        }

        private void TraceQuality(string description)
        {
            if (!_request.Quiet)
            {
                PlaybackTrace.Quality(description);
            }
        }

        private static unsafe void Rewrite(AVPacket* packet, double timeBase, double offset)
        {
            if (packet->pts != ffmpeg.AV_NOPTS_VALUE)
            {
                packet->pts = (long)Math.Round((packet->pts * timeBase + offset) * ffmpeg.AV_TIME_BASE);
            }

            if (packet->dts != ffmpeg.AV_NOPTS_VALUE)
            {
                packet->dts = (long)Math.Round((packet->dts * timeBase + offset) * ffmpeg.AV_TIME_BASE);
            }

            packet->duration = (long)Math.Round(packet->duration * timeBase * ffmpeg.AV_TIME_BASE);
            packet->time_base = new AVRational { num = 1, den = ffmpeg.AV_TIME_BASE };
        }

        private static unsafe double Estimate(AVStream* stream)
        {
            var parameters = stream->codecpar;

            if (parameters->codec_type == AVMediaType.AVMEDIA_TYPE_AUDIO)
            {
                var samples = parameters->frame_size > 0 ? parameters->frame_size : 1024;

                return parameters->sample_rate > 0 ? samples / (double)parameters->sample_rate : 0.021;
            }

            var rate = stream->avg_frame_rate.num > 0 && stream->avg_frame_rate.den > 0 ? stream->avg_frame_rate : stream->r_frame_rate;

            return rate.num > 0 && rate.den > 0 ? rate.den / (double)rate.num : 1 / 30.0;
        }

        private unsafe void VideoLoop()
        {
            VideoDecoder decoder = null;
            AVCodecParameters* parameters = null;
            var frame = ffmpeg.av_frame_alloc();
            var captions = new[] { CaptionDecoder.Open(0), CaptionDecoder.Open(1) };
            var errors = 0;
            var state = new VideoState();

            try
            {
                while (!_token.IsCancellationRequested)
                {
                    var item = _videoPackets.Take(_token);

                    if (item == null)
                    {
                        break;
                    }

                    try
                    {
                        switch (item.Kind)
                        {
                            case PacketKind.Reconfigure:
                            {
                                Drain(decoder, frame, captions, state);

                                decoder?.Dispose();
                                decoder = null;

                                if (parameters != null)
                                {
                                    ffmpeg.avcodec_parameters_free(&parameters);
                                }

                                parameters = item.Parameters;
                                item.Parameters = null;

                                try
                                {
                                    decoder = OpenVideo(parameters, true);
                                }
                                catch (Exception ex)
                                {
                                    TvCore.LogError($"[Player] Session {Id}: no pictures, {ex.Message}");
                                }

                                errors = 0;
                            }
                            break;

                            case PacketKind.Drain:
                            {
                                Drain(decoder, frame, captions, state);

                                decoder?.Flush();
                            }
                            break;

                            case PacketKind.End:
                            {
                                Drain(decoder, frame, captions, state);

                                return;
                            }

                            case PacketKind.Packet:
                            {
                                if (decoder == null)
                                {
                                    break;
                                }

                                var sent = decoder.Send(item.Packet);

                                if (sent == ffmpeg.AVERROR(ffmpeg.EAGAIN))
                                {
                                    Receive(decoder, frame, captions, state);

                                    sent = decoder.Send(item.Packet);
                                }

                                if (sent < 0 && sent != ffmpeg.AVERROR_EOF)
                                {
                                    errors++;

                                    if (decoder.UsesHardware && errors >= 10)
                                    {
                                        TvCore.LogError($"[Player] Session {Id}: {decoder.HardwareName} keeps failing ({FFmpegNative.Error(sent)}), decoding on the CPU from here");

                                        decoder.Dispose();
                                        decoder = OpenVideo(parameters, false);
                                        errors = 0;
                                    }
                                }
                                else
                                {
                                    errors = 0;
                                }

                                Receive(decoder, frame, captions, state);
                            }
                            break;
                        }
                    }
                    finally
                    {
                        item.Free();
                    }
                }
            }
            finally
            {
                _videoDone = true;

                Frames.Complete();

                decoder?.Dispose();
                foreach (var decoder608 in captions)
                {
                    decoder608?.Dispose();
                }

                if (parameters != null)
                {
                    ffmpeg.avcodec_parameters_free(&parameters);
                }

                ffmpeg.av_frame_free(&frame);
            }
        }

        private sealed class VideoState
        {
            public double NextTime = double.NaN;

            public long Number;

            public bool LoggedFormat;
        }

        private unsafe VideoDecoder OpenVideo(AVCodecParameters* parameters, bool allowHardware)
        {
            using var hardware = allowHardware ? _owner.ShareHardware() : null;

            try
            {
                var decoder = VideoDecoder.Open(parameters, hardware);

                TvCore.LogInfo($"[Player] Session {Id}: video decoder {decoder.CodecName} on {(decoder.UsesHardware ? decoder.HardwareName : "the CPU")}");

                return decoder;
            }
            catch (Exception ex) when (hardware != null)
            {
                TvCore.LogError($"[Player] Session {Id}: {hardware.Name} decoder failed to open ({ex.Message}), using the CPU");

                return VideoDecoder.Open(parameters, null);
            }
        }

        private unsafe void Drain(VideoDecoder decoder, AVFrame* frame, CaptionDecoder[] captions, VideoState state)
        {
            if (decoder == null)
            {
                return;
            }

            decoder.Send(null);

            Receive(decoder, frame, captions, state);
        }

        private unsafe void Receive(VideoDecoder decoder, AVFrame* frame, CaptionDecoder[] captions, VideoState state)
        {
            if (decoder == null)
            {
                return;
            }

            while (!_token.IsCancellationRequested && decoder.Receive(frame) >= 0)
            {
                try
                {
                    OnVideoFrame(decoder, frame, captions, state);
                }
                finally
                {
                    ffmpeg.av_frame_unref(frame);
                }
            }
        }

        private unsafe void OnVideoFrame(VideoDecoder decoder, AVFrame* frame, CaptionDecoder[] captions, VideoState state)
        {
            var stamp = frame->best_effort_timestamp;
            var rate = decoder.Codec->framerate;
            var duration = frame->duration > 0 ? frame->duration / (double)ffmpeg.AV_TIME_BASE : rate.num > 0 && rate.den > 0 ? rate.den / (double)rate.num : 1 / 30.0;
            var time = stamp != ffmpeg.AV_NOPTS_VALUE ? stamp / (double)ffmpeg.AV_TIME_BASE : double.IsNaN(state.NextTime) ? 0 : state.NextTime;

            state.NextTime = time + duration;

            var caption = ffmpeg.av_frame_get_side_data(frame, AVFrameSideDataType.AV_FRAME_DATA_A53_CC);

            if (caption != null && caption->size > 0)
            {
                for (var field = 0; field < captions.Length; field++)
                {
                    var text = captions[field]?.Decode(caption->data, (int)caption->size, stamp);

                    if (text == null)
                    {
                        continue;
                    }

                    lock (_captionMarks)
                    {
                        _captionMarks.Add((time, EmbeddedCaptionIds[field], text));
                    }

                    if (text.Trim().Length > 0)
                    {
                        OfferEmbeddedCaptions(field);
                    }
                }

                SetInfo(x => x.Captions = true);
            }

            var hardware = frame->hw_frames_ctx != null;

            if (!state.LoggedFormat)
            {
                state.LoggedFormat = true;

                TvCore.LogInfo($"[Player] Session {Id}: first picture {frame->width}x{frame->height} {ffmpeg.av_get_pix_fmt_name((AVPixelFormat)frame->format)} at {time:0.000}s, {(hardware ? "on the GPU" : "in memory")}, colour {frame->colorspace} {frame->color_range} {frame->color_trc}");
            }

            SetInfo(x =>
            {
                x.VideoCodec = decoder.CodecName;
                x.Width = frame->width;
                x.Height = frame->height;
                x.FrameRate = rate.num > 0 && rate.den > 0 ? rate.num / (double)rate.den : duration > 0 ? 1 / duration : 0;
                x.Interlaced = (frame->flags & ffmpeg.AV_FRAME_FLAG_INTERLACED) != 0;
                x.HardwareDecoding = hardware;
            });

            AVFrame* keep;

            if (hardware && _owner.WantsCpuFrames)
            {
                keep = ffmpeg.av_frame_alloc();

                if (ffmpeg.av_hwframe_transfer_data(keep, frame, 0) < 0)
                {
                    ffmpeg.av_frame_free(&keep);

                    return;
                }

                ffmpeg.av_frame_copy_props(keep, frame);

                hardware = false;
            }
            else
            {
                keep = ffmpeg.av_frame_alloc();

                ffmpeg.av_frame_move_ref(keep, frame);
            }

            Interlocked.Increment(ref _framesDecoded);

            Frames.Add(new VideoFrame { Frame = keep, Time = time, Duration = duration, IsHardware = hardware, Number = ++state.Number, Width = keep->width, Height = keep->height }, () => Clock, _token);

            if (!_videoReady)
            {
                _videoReady = true;

                Trace("first picture decoded", $"{keep->width}x{keep->height}");
            }
        }

        private unsafe void AudioLoop()
        {
            AudioDecoder decoder = null;
            var frame = ffmpeg.av_frame_alloc();
            var resampler = new Resampler(AudioOutput.Rate);
            var state = new AudioState();

            try
            {
                while (!_token.IsCancellationRequested)
                {
                    var item = _audioPackets.Take(_token);

                    if (item == null)
                    {
                        break;
                    }

                    try
                    {
                        switch (item.Kind)
                        {
                            case PacketKind.Reconfigure:
                            {
                                DrainAudio(decoder, frame, resampler, state);

                                _audio.EndSound(_audioSession);

                                decoder?.Dispose();
                                decoder = null;

                                try
                                {
                                    decoder = AudioDecoder.Open(item.Parameters);

                                    TvCore.LogInfo($"[Player] Session {Id}: audio decoder {decoder.CodecName}");
                                }
                                catch (Exception ex)
                                {
                                    TvCore.LogError($"[Player] Session {Id}: no sound, {ex.Message}");
                                }
                            }
                            break;

                            case PacketKind.Drain:
                            {
                                DrainAudio(decoder, frame, resampler, state);

                                _audio.EndSound(_audioSession);

                                decoder?.Flush();
                            }
                            break;

                            case PacketKind.End:
                            {
                                DrainAudio(decoder, frame, resampler, state);

                                _audio.EndSound(_audioSession);

                                return;
                            }

                            case PacketKind.Packet:
                            {
                                if (decoder == null)
                                {
                                    break;
                                }

                                var sent = decoder.Send(item.Packet);

                                if (sent == ffmpeg.AVERROR(ffmpeg.EAGAIN))
                                {
                                    ReceiveAudio(decoder, frame, resampler, state);

                                    decoder.Send(item.Packet);
                                }

                                ReceiveAudio(decoder, frame, resampler, state);
                            }
                            break;
                        }
                    }
                    finally
                    {
                        item.Free();
                    }
                }
            }
            finally
            {
                _audioDone = true;

                decoder?.Dispose();
                resampler.Dispose();

                ffmpeg.av_frame_free(&frame);
            }
        }

        private sealed class AudioState
        {
            public float[] Buffer;

            public double Next = double.NaN;

            public bool Logged;
        }

        private unsafe void DrainAudio(AudioDecoder decoder, AVFrame* frame, Resampler resampler, AudioState state)
        {
            if (decoder == null)
            {
                return;
            }

            decoder.Send(null);

            ReceiveAudio(decoder, frame, resampler, state);
        }

        private unsafe void ReceiveAudio(AudioDecoder decoder, AVFrame* frame, Resampler resampler, AudioState state)
        {
            while (!_token.IsCancellationRequested && decoder.Receive(frame) >= 0)
            {
                try
                {
                    OnAudioFrame(decoder, frame, resampler, state);
                }
                finally
                {
                    ffmpeg.av_frame_unref(frame);
                }
            }
        }

        private unsafe void OnAudioFrame(AudioDecoder decoder, AVFrame* frame, Resampler resampler, AudioState state)
        {
            if (frame->nb_samples <= 0 || frame->sample_rate <= 0)
            {
                return;
            }

            var channels = _owner.StereoMode == StereoMode.Surround && frame->ch_layout.nb_channels >= 6 ? 6 : 2;

            if (!_audio.Open(channels))
            {
                return;
            }

            var count = resampler.Convert(frame, channels, ref state.Buffer);

            if (count <= 0)
            {
                return;
            }

            PostProcess(state.Buffer, count, channels, _owner.StereoMode);

            var stamp = frame->best_effort_timestamp;
            var time = stamp != ffmpeg.AV_NOPTS_VALUE ? stamp / (double)ffmpeg.AV_TIME_BASE : double.IsNaN(state.Next) ? 0 : state.Next;

            if (!double.IsNaN(state.Next) && Math.Abs(time - state.Next) < 0.15)
            {
                time = state.Next;
            }

            if (!state.Logged)
            {
                state.Logged = true;

                TvCore.LogInfo($"[Player] Session {Id}: first sound {decoder.CodecName} {frame->ch_layout.nb_channels}ch {frame->sample_rate}Hz at {time:0.000}s");
            }

            SetInfo(x =>
            {
                x.AudioCodec = decoder.CodecName;
                x.AudioChannels = frame->ch_layout.nb_channels;
                x.AudioRate = frame->sample_rate;
            });

            var seconds = count / (double)AudioOutput.Rate;

            if (_started && !_audioClock && time + seconds < _wall.Now)
            {
                _audio.EndSound(_audioSession);

                state.Next = time + seconds;

                return;
            }

            while (!_token.IsCancellationRequested && _audio.QueuedSeconds > AudioAheadSeconds)
            {
                Thread.Sleep(5);
            }

            if (_token.IsCancellationRequested || !_audio.Write(_audioSession, state.Buffer, count, time))
            {
                return;
            }

            state.Next = time + seconds;

            if (!_audioReady && _audio.QueuedSeconds >= StartAudioSeconds)
            {
                _audioReady = true;

                Trace("sound ready");
            }
        }

        private static void PostProcess(float[] samples, int frames, int channels, StereoMode mode)
        {
            const float gain = 1.8f;

            var total = frames * channels;

            if (channels == 2)
            {
                for (var i = 0; i < total; i += 2)
                {
                    var left = samples[i];
                    var right = samples[i + 1];

                    switch (mode)
                    {
                        case StereoMode.ReverseStereo:
                        {
                            samples[i] = right;
                            samples[i + 1] = left;
                        }
                        break;

                        case StereoMode.Left:
                        {
                            samples[i + 1] = left;
                        }
                        break;

                        case StereoMode.Right:
                        {
                            samples[i] = right;
                        }
                        break;

                        case StereoMode.Mono:
                        {
                            samples[i] = samples[i + 1] = (left + right) * 0.5f;
                        }
                        break;
                    }
                }
            }

            for (var i = 0; i < total; i++)
            {
                var value = samples[i] * gain;

                samples[i] = value > 1 ? 1 : value < -1 ? -1 : value;
            }
        }

        private void SetInfo(Action<StreamInfo> change)
        {
            StreamInfo changed = null;

            lock (_infoLock)
            {
                var before = _info.Clone();

                change(_info);

                if (!_info.Equals(before))
                {
                    changed = _info.Clone();
                }
            }

            if (changed != null)
            {
                _owner.ReportInfo(this, changed);
            }
        }

        public VideoFrame TakeFrame(double lead)
        {
            if (_token.IsCancellationRequested)
            {
                return null;
            }

            var clock = Clock;

            if (double.IsNaN(clock))
            {
                if (_posterTaken)
                {
                    return null;
                }

                var poster = Frames.TakeFirst();

                if (poster != null)
                {
                    _posterTaken = true;

                    Interlocked.Increment(ref _framesShown);
                }

                return poster;
            }

            var due = Frames.TakeDue(clock + lead);

            if (due != null)
            {
                Interlocked.Increment(ref _framesShown);
            }

            return due;
        }

        private void Monitor()
        {
            if (_token.IsCancellationRequested || Interlocked.Exchange(ref _monitoring, 1) == 1)
            {
                return;
            }

            try
            {
                if (!_started)
                {
                    TryStart();
                }
                else
                {
                    _audio.CheckDrain(_audioSession);

                    RejoinSound();
                    CheckBuffering();
                    SteerDrift();
                    FireMarks();
                    CheckEnd();
                }

                _owner.ReportBuffer(this, (int)Math.Min(100, BufferedSeconds() / RefillTarget * 100));
            }
            catch (Exception ex)
            {
                TvCore.LogError($"[Player] Session {Id} monitor: {ex.Message}");
            }
            finally
            {
                Interlocked.Exchange(ref _monitoring, 0);
            }
        }

        private void TryStart()
        {
            if (!_videoReady && !_audioReady)
            {
                return;
            }

            if (double.IsNaN(_readySince))
            {
                _readySince = _age.Elapsed.TotalSeconds;
            }

            var known = _demuxersStarted > 0 && Volatile.Read(ref _demuxersOpened) >= _demuxersStarted;
            var videoOk = _videoReady || (known && !_expectVideo) || _videoDone;
            var audioOk = _audioReady || (known && !_expectAudio) || _audioDone;
            var waited = _age.Elapsed.TotalSeconds - _readySince;

            if (!(videoOk && audioOk) && waited < 3)
            {
                return;
            }

            if (!(videoOk && audioOk))
            {
                TvCore.LogError($"[Player] Session {Id}: starting without {(videoOk ? "sound" : "pictures")}, it did not arrive within 3s");
            }

            _started = true;

            if (_audioReady)
            {
                _audioClock = true;

                _audio.Resume();
            }
            else
            {
                _audioClock = false;

                _wall.Start(double.IsNaN(Frames.FirstTime) ? 0 : Frames.FirstTime);
            }

            Trace("playing", _audioClock ? "timed by the sound" : "timed by the wall clock");

            _owner.Report(this, PlayerState.Playing, null);
        }

        private bool Starving()
        {
            if (_audioClock)
            {
                return !_audioDone && _audioPackets.Count == 0 && _audio.QueuedSeconds < SoundDrySeconds;
            }

            return PicturesDry();
        }

        private bool PicturesDry()
        {
            return !_videoDone && Frames.Count == 0 && _videoPackets.Count == 0;
        }

        private bool PicturesWaitOnSound()
        {
            return _muxed && _audioClock && _videoPackets.IsFull && _audioPackets.Count == 0 && _audio.QueuedSeconds < SoundDrySeconds;
        }

        private bool PlayWithoutSound()
        {
            var from = _audio.Clock;

            if (double.IsNaN(from))
            {
                return false;
            }

            _wall.Restart(from);

            _audioClock = false;

            _audio.Pause();

            TvCore.LogInfo($"[Player] Session {Id}: the sound stopped at {from:0.000}s and the pictures go on, timed by the wall clock");

            return true;
        }

        private void RejoinSound()
        {
            if (_audioClock || _audio.QueuedSeconds < StartAudioSeconds)
            {
                return;
            }

            var sound = _audio.Clock;

            if (double.IsNaN(sound) || !PicturesDry() && _wall.Now < sound - SoundRejoinLeadSeconds)
            {
                return;
            }

            _wall.Pause();

            _audioClock = true;

            _audio.Resume();

            TvCore.LogInfo($"[Player] Session {Id}: the sound is back at {sound:0.000}s, timed by the sound again");

            if (_buffering)
            {
                _buffering = false;

                _owner.Report(this, PlayerState.Playing, null);
            }
        }

        private void CheckBuffering()
        {
            if (!_buffering)
            {
                if (!Starving())
                {
                    return;
                }

                if (PicturesWaitOnSound() && PlayWithoutSound())
                {
                    return;
                }

                _buffering = true;

                Interlocked.Increment(ref _underruns);

                if (_audioClock)
                {
                    _audio.Pause();
                }
                else
                {
                    _wall.Pause();
                }

                TvCore.LogError($"[Player] Session {Id}: ran dry at {Clock:0.000}s, buffering. {Stats}");

                _owner.Report(this, PlayerState.Buffering, null);

                return;
            }

            var sourceDone = _demuxersRunning == 0;
            var cannotHoldMore = _videoPackets.IsFull || _audioPackets.IsFull;

            if (!sourceDone && !cannotHoldMore && BufferedSeconds() < RefillTarget)
            {
                return;
            }

            if (_audioClock && _audio.QueuedSeconds < StartAudioSeconds && !_audioDone)
            {
                if (PicturesWaitOnSound() && PlayWithoutSound())
                {
                    _buffering = false;

                    _owner.Report(this, PlayerState.Playing, null);
                }

                return;
            }

            _buffering = false;

            if (_audioClock)
            {
                _audio.Resume();
            }
            else
            {
                _wall.Start(0);
            }

            TvCore.LogInfo($"[Player] Session {Id}: buffer refilled, playing again at {Clock:0.000}s");

            _owner.Report(this, PlayerState.Playing, null);
        }

        private void SteerDrift()
        {
            var now = _age.Elapsed.TotalSeconds;

            if (!_request.IsLive || _hls != null && !_hls.IsLive || _buffering || _finished)
            {
                _driftAt = double.NaN;

                return;
            }

            var elapsed = double.IsNaN(_driftAt) ? 0 : now - _driftAt;

            _driftAt = now;

            var wasHolding = _drift.IsHolding;
            var speed = _drift.Update(elapsed, BufferedSeconds());

            if (_audioClock)
            {
                _audio.SetSpeed(_audioSession, speed);
            }
            else
            {
                _wall.Speed = speed;
            }

            if (!_drift.IsHolding)
            {
                return;
            }

            if (!wasHolding)
            {
                _driftLoggedAt = now;

                TvCore.LogInfo($"[Player] Session {Id}: holding the buffer at {_drift.Target:0.00}s against sound card clock drift");
            }
            else if (now - _driftLoggedAt >= 600)
            {
                _driftLoggedAt = now;

                TvCore.LogInfo($"[Player] Session {Id}: buffer {_drift.Average:0.00}s, held at {_drift.Target:0.00}s, speed {speed:0.000000}x");
            }
        }

        private void FireMarks()
        {
            var clock = Clock;

            if (double.IsNaN(clock))
            {
                return;
            }

            List<MediaChunk> pieces = null;

            lock (_pieceMarks)
            {
                while (_pieceMarks.Count > 0 && _pieceMarks[0].Item1 <= clock)
                {
                    (pieces ??= new List<MediaChunk>()).Add(_pieceMarks[0].Item2);

                    _pieceMarks.RemoveAt(0);
                }
            }

            if (pieces != null && !_request.Quiet)
            {
                foreach (var piece in pieces)
                {
                    if (piece.StartsDiscontinuity || piece.Marks != null && piece.Marks.Count > 0)
                    {
                        TvCore.LogInfo($"[Ads] Piece {(piece.StartsDiscontinuity ? "after a discontinuity" : "with tags")} at {clock:0.000}s, address reads as {(AdDetector.LooksLikeAd(piece.Url) ? "an ad" : "the programme")}: {piece.Url}{(piece.Title != null ? $" title {piece.Title}" : string.Empty)}{(piece.Marks != null && piece.Marks.Count > 0 ? $" tags {string.Join(" | ", piece.Marks)}" : string.Empty)}");
                    }

                    AdDetector.ObserveSegment(piece.Url, piece.Title, piece.Marks, piece.Duration);

                    if (piece.StartsDiscontinuity)
                    {
                        AdDetector.ObserveDiscontinuity();
                    }
                }
            }

            List<Action> adMarks = null;

            lock (_adMarks)
            {
                while (_adMarks.Count > 0 && (_adMarks[0].At <= clock || double.IsNaN(_adMarks[0].At)))
                {
                    (adMarks ??= new List<Action>()).Add(_adMarks[0].Fire);

                    _adMarks.RemoveAt(0);
                }
            }

            if (adMarks != null)
            {
                foreach (var fire in adMarks)
                {
                    fire();
                }
            }

            string caption = null;
            var changed = false;
            var selected = _selectedCaption;

            lock (_captionMarks)
            {
                while (_captionMarks.Count > 0 && _captionMarks[0].Time <= clock)
                {
                    if (_captionMarks[0].Track == selected)
                    {
                        caption = _captionMarks[0].Text;
                        changed = true;
                    }

                    _captionMarks.RemoveAt(0);
                }
            }

            if (changed && caption != _lastCaption)
            {
                _lastCaption = caption;

                _owner.ReportCaption(this, caption);
            }

            if (selected != null && selected.StartsWith(SubtitlePrefix, StringComparison.Ordinal))
            {
                var text = _subtitles.TextAt(clock);

                if (!string.Equals(text, _lastCaption ?? string.Empty, StringComparison.Ordinal))
                {
                    _lastCaption = text;

                    _owner.ReportCaption(this, text);
                }
            }
        }

        private const string SubtitlePrefix = "vtt:";

        private static string SubtitleId(HlsRendition rendition) => SubtitlePrefix + rendition.Uri;

        private void OfferSubtitleTracks()
        {
            lock (_captionTracks)
            {
                foreach (var rendition in _hls.SubtitleTracks)
                {
                    _captionTracks.Add(new CaptionTrack { Id = SubtitleId(rendition), Name = rendition.Name ?? rendition.Language ?? rendition.GroupId, Language = rendition.Language });
                }
            }

            ChooseCaption();
        }

        private void OfferEmbeddedCaptions(int field)
        {
            var id = EmbeddedCaptionIds[field];

            lock (_captionTracks)
            {
                if (_captionTracks.Any(x => x.Id == id))
                {
                    return;
                }

                var label = _hls?.CaptionLabels.FirstOrDefault(x => string.Equals(x.InstreamId, id, StringComparison.OrdinalIgnoreCase));

                _captionTracks.Add(new CaptionTrack { Id = id, Name = label?.Name ?? id.ToUpperInvariant(), Language = label?.Language });

                TvCore.LogInfo($"[Player] Session {Id}: captions in the video on {id.ToUpperInvariant()}{(label == null ? string.Empty : $" ({label.Name}, {label.Language})")}");
            }

            ChooseCaption();
        }

        private void ChooseCaption()
        {
            string pick;

            lock (_captionTracks)
            {
                if (_captionChosen && _captionTracks.Any(x => x.Id == _selectedCaption))
                {
                    pick = _selectedCaption;
                }
                else
                {
                    var preferred = _owner.PreferredCaption;

                    pick = _captionTracks.FirstOrDefault(x => x.Matches(preferred))?.Id
                        ?? _captionTracks.FirstOrDefault(x => x.Id == EmbeddedCaptionIds[0])?.Id
                        ?? _captionTracks.FirstOrDefault(x => x.Id == EmbeddedCaptionIds[1])?.Id
                        ?? (_hls?.DefaultSubtitles != null ? SubtitleId(_hls.DefaultSubtitles) : null);
                }
            }

            SelectCaptionTrack(pick);

            _owner.ReportCaptionTracks(this);
        }

        private void SelectCaptionTrack(string id)
        {
            HlsRendition load;

            lock (_captionTracks)
            {
                if (id == _selectedCaption || id != null && _captionTracks.All(x => x.Id != id))
                {
                    return;
                }

                _selectedCaption = id;

                load = id != null && id.StartsWith(SubtitlePrefix, StringComparison.Ordinal) ? _hls?.SubtitleTracks.FirstOrDefault(x => SubtitleId(x) == id) : null;
            }

            TvCore.LogInfo($"[Player] Session {Id}: captions from {id ?? "nothing"}");

            _subtitles.Clear();
            _lastCaption = null;
            _owner.ReportCaption(this, null);

            if (load != null)
            {
                var queue = _hls.LoadSubtitles(load);

                _subtitleQueue = queue;

                StartThread("subtitles", () => ReadSubtitles(queue));
            }
            else if (_subtitleQueue != null)
            {
                _subtitleQueue = null;

                _hls?.StopSubtitles();
            }
        }

        private void ReadSubtitles(ChunkQueue queue)
        {
            var refused = false;
            var found = false;

            while (!_token.IsCancellationRequested)
            {
                var chunk = queue.Peek(_token);

                if (chunk == null || !ReferenceEquals(queue, _subtitleQueue))
                {
                    break;
                }

                queue.Take();

                var cues = WebVtt.Parse(Web.Decode(chunk.Data));

                if (cues == null)
                {
                    if (!refused)
                    {
                        refused = true;

                        TvCore.LogError($"[Player] Session {Id}: the subtitle track is not WebVTT, leaving it out: {chunk.Url}");
                    }

                    continue;
                }

                if (!found)
                {
                    found = true;

                    TvCore.LogInfo($"[Player] Session {Id}: subtitles found in their own track");

                    SetInfo(x => x.Captions = true);
                }

                _subtitles.Add(chunk.Discontinuity, cues);
            }
        }

        private void CheckEnd()
        {
            if (_finished || _demuxersRunning > 0 || !_videoDone && _expectVideo || !_audioDone && _expectAudio)
            {
                return;
            }

            if (Frames.Count > 0 || (_audioClock && _audio.QueuedSeconds > 0.02))
            {
                return;
            }

            _finished = true;

            TvCore.LogInfo($"[Player] Session {Id}: played to the end. {Stats}");

            Trace("end reached");

            _owner.Report(this, PlayerState.Ended, null);
        }
    }
}
