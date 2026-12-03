// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

namespace FoxIPTV.Tests.Engine
{
    using System;
    using System.Collections.Generic;
    using System.Linq;
    using FoxIPTV.Playback;

    public sealed class SoundTailTests
    {
        private const int Channels = 2;

        private const int Block = 8192;

        private const float GentleStep = 0.01f;

        private readonly List<float> _out = new List<float>();

        private void Put(float[] samples, int offset, int frames)
        {
            _out.AddRange(samples.Skip(offset * Channels).Take(frames * Channels));
        }

        private static float[] Level(float value, int frames)
        {
            return Enumerable.Repeat(value, frames * Channels).ToArray();
        }

        private static float BiggestStep(IReadOnlyList<float> samples)
        {
            var biggest = 0f;

            for (var i = Channels; i < samples.Count; i++)
            {
                biggest = Math.Max(biggest, Math.Abs(samples[i] - samples[i - Channels]));
            }

            return biggest;
        }

        [Fact]
        public void EverySampleComesOutOnceInOrder()
        {
            var tail = new SoundTail();
            var pushed = 0;

            for (var block = 1; block <= 5; block++)
            {
                var samples = Enumerable.Range(0, Block * Channels).Select(i => (float)(pushed * Channels + i)).ToArray();

                tail.Push(samples, Block, Channels, Put);

                pushed += Block;
            }

            tail.End(Put);

            Assert.Equal(pushed * Channels, _out.Count);
            Assert.Equal(0, tail.HeldFrames);

            for (var i = SoundTail.FadeInFrames * Channels; i < _out.Count - SoundTail.FadeOutFrames * Channels; i++)
            {
                Assert.Equal(i, _out[i]);
            }
        }

        [Fact]
        public void TheSoundStartsAndEndsAtSilence()
        {
            var tail = new SoundTail();

            tail.Push(Level(1, Block), Block, Channels, Put);
            tail.End(Put);

            Assert.Equal(0f, _out[0], 4);
            Assert.Equal(0f, _out[^1], 4);
            Assert.Equal(1f, _out[Block * Channels / 2]);
            Assert.True(BiggestStep(_out) < GentleStep, $"step {BiggestStep(_out)}");
        }

        [Fact]
        public void ABreakBetweenPiecesHasNoJump()
        {
            var tail = new SoundTail();

            tail.Push(Level(1, Block), Block, Channels, Put);
            tail.End(Put);
            tail.Push(Level(-1, Block), Block, Channels, Put);
            tail.End(Put);

            Assert.Equal(2 * Block * Channels, _out.Count);
            Assert.True(BiggestStep(_out) < GentleStep, $"step {BiggestStep(_out)}");
        }

        [Fact]
        public void BlocksOfOnePieceJoinUntouched()
        {
            var tail = new SoundTail();

            tail.Push(Level(1, Block), Block, Channels, Put);
            tail.Push(Level(1, Block), Block, Channels, Put);
            tail.Push(Level(1, Block), Block, Channels, Put);

            Assert.All(_out.Skip(SoundTail.FadeInFrames * Channels), value => Assert.Equal(1f, value));
            Assert.Equal(SoundTail.FadeOutFrames, tail.HeldFrames);
        }

        [Fact]
        public void BlocksShorterThanTheFadeLoseNothing()
        {
            var tail = new SoundTail();
            var small = SoundTail.FadeOutFrames / 3;

            for (var block = 0; block < 10; block++)
            {
                tail.Push(Level(1, small), small, Channels, Put);
            }

            tail.End(Put);

            Assert.Equal(10 * small * Channels, _out.Count);
            Assert.Equal(0f, _out[^1], 4);
        }

        [Fact]
        public void ResetDropsTheHeldSoundAndFadesTheNextStart()
        {
            var tail = new SoundTail();

            tail.Push(Level(1, Block), Block, Channels, Put);

            var before = _out.Count;

            tail.Reset();
            tail.Push(Level(1, Block), Block, Channels, Put);

            Assert.Equal((Block - SoundTail.FadeOutFrames) * Channels, before);
            Assert.Equal(2 * (Block - SoundTail.FadeOutFrames) * Channels, _out.Count);
            Assert.Equal(0f, _out[before], 4);
        }
    }
}
