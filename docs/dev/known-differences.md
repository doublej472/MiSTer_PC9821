# Known low-level differences

Details a program could measure where the core differs from a real PC-9821Xe10 (port and register numbers are
hexadecimal). Limits a player can notice are in the
[known issues](../user/troubleshooting.md#known-issues).

- Some unused rows of the user-defined character codes read back fixed values.
- Two YM2608 status reads differ: the first read of port `18A` after start-up, and port `18E` with register
  `0F` selected.
- An odd last byte written to a full PC-9801-86 PCM buffer is stored. The machine drops it.
- Playback started on an empty PCM buffer never repeats old data. The machine sometimes does.
- Writing to port `BF` changes the floppy interface setting.

Open items: [`ym2608-18a-18e`](../../todo/audio/ym2608-18a-18e.md), [`pcm86-status`](../../todo/audio/pcm86-status.md),
[`pcm86-underrun-mute`](../../todo/audio/pcm86-underrun-mute.md).
