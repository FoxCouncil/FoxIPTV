// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Playback
{
    using System;

    public sealed class SoundTail
    {
        public const int FadeOutFrames = 1200;

        public const int FadeInFrames = 2400;

        private float[] _held = Array.Empty<float>();

        private int _heldFrames;

        private int _channels;

        private int _fadedIn;

        public delegate void Sink(float[] samples, int offset, int frames);

        public int HeldFrames => _heldFrames;

        public void Push(float[] samples, int frames, int channels, Sink put)
        {
            if (frames <= 0)
            {
                return;
            }

            if (channels != _channels)
            {
                End(put);

                _channels = channels;
            }

            if (_fadedIn < FadeInFrames)
            {
                var count = Math.Min(frames, FadeInFrames - _fadedIn);

                Ramp(samples, 0, count, channels, true, _fadedIn, FadeInFrames);

                _fadedIn += count;
            }

            if (_heldFrames > 0)
            {
                put(_held, 0, _heldFrames);

                _heldFrames = 0;
            }

            var keep = Math.Min(frames, FadeOutFrames);

            if (frames > keep)
            {
                put(samples, 0, frames - keep);
            }

            if (_held.Length < keep * channels)
            {
                _held = new float[FadeOutFrames * Math.Max(channels, 2)];
            }

            Array.Copy(samples, (frames - keep) * channels, _held, 0, keep * channels);

            _heldFrames = keep;
        }

        public void End(Sink put)
        {
            if (_heldFrames > 0)
            {
                Ramp(_held, 0, _heldFrames, _channels, false, 0, _heldFrames);

                put(_held, 0, _heldFrames);

                _heldFrames = 0;
            }

            _fadedIn = 0;
        }

        public void Reset()
        {
            _heldFrames = 0;
            _fadedIn = 0;
        }

        public static void Ramp(float[] samples, int start, int frames, int channels, bool up, int from, int length)
        {
            for (var f = 0; f < frames; f++)
            {
                var at = from + f;
                var gain = up ? 0.5f - 0.5f * MathF.Cos(MathF.PI * at / length) : 0.5f + 0.5f * MathF.Cos(MathF.PI * (at + 1) / length);
                var index = (start + f) * channels;

                for (var c = 0; c < channels; c++)
                {
                    samples[index + c] *= gain;
                }
            }
        }
    }
}
