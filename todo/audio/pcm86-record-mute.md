# PC-9801-86: PCM recording mode (0xA468 bit 6) and the 0xA66E output mute.

- Status: **CAPTURE-PENDING**
- Theme: audio

`src/pcm86/pc9821_pcm86.sv` ignores 0xA468 bit 6 (FIFO to CPU, recording):
with bit 7 set it plays the FIFO whatever the direction (`D_IDLE: if (sample_tick && fifo[7])`;
`assign snd_l   = dac_on ? hold_l : 16'sd0;` with `wire   dac_on  = fifo[7] && !dactrl[0];`), 0xA46C
reads a constant
(`P_DATA[3:1]: io_dout = 8'hEE`), and nothing is recorded or raises the FIFO interrupt
(`irq_set` has drain, write and start terms only). 0xA66E is not decoded (writes dropped, reads
FF via `default:`). undoc98 (`undoc98vol2/io_sound.txt`, entries A466h, A468h, A46Ch, A66Eh)
gives the layout: A468h bit 6 "1 = FIFO -> CPU (recording), 0 = CPU -> FIFO (playback)", A466h
bit 5 "FIFO overflow (recording only)", A46Ch "FIFO in/out", A66Eh bit 0 mute flag ("0 = not
muted, 1 = sound output muted"; bits 7-1 unused; the volume takes a while to return to normal
after unmuting). No reference models recording: NP2kai never tests bit 6 (`cbus/pcm86io.c`,
`sound/pcm86g.c`), reads 0xA46C as `pcm86_inpdummy` and attaches nothing at 0xA66E
(`cbus/pcm86io.c:345-358`); MAME stops playback in record mode
(`src/devices/bus/pc98_cbus/pc9801_86.cpp:471`, `if((m_pcm_ctrl & 0x40)
|| !(m_pcm_ctrl & 0x80)) return;`) with `TODO: recording mode` at the 0xA46C read (:314, returns
0), and models 0xA66E as a read-back register whose bit 0 mutes the PCM DACs only (:339-346).
Existing Xe10 evidence is only the idle read 0xA46C = EE (`docs/probes/XE10T-XE10-AUDIT.TXT`
`BA46C v=EE`; direction unknown, FIFO stopped); no capture holds a bit-6 write or any 0xA66E
access. Software: none known; a recorder (Windows 95's -86 wave-in, AVSDRV's record functions)
would wait for an interrupt or data that never comes. Unknown: what the unconnected ADC records,
the record-side interrupt rule, 0xA466 bit 5 at a record overflow, what 0xA46C reads in each
mode, whether the Xe10's -86 decodes 0xA66E, what bits 7-1 read back, and what bit 0 mutes (the
PCM alone, as MAME, or the FM too). **Xe10 test** (no existing section covers it:
`tools/hwprobe/pcm86ovf` and `pcmvol` only play; add a stage `PCMREC` to `pcm86ovf.s` so it
reuses its ARTIC deadlines, IRQX flag/IRR reads and the PCMKIT; line-out recording as for
`RUNA`, stereo, no AGC). Each step is a deadline-bounded poll, logged as ARTIC ticks plus the
raw bytes; no step may hang, and 0xA466/0xA468/0xA46A are restored at the end. Sections: (R1)
idle: write 0xA468 = 00, then 0x08 then 0x00 (reset), read 0xA466/0xA468/0xA46C x8. (R2) per
rate 7 (4.13 kHz), 2 and 0: write 0xA468 = C7|20 (run, record, IRQ enable, bit 4 = 1), 0xA46A =
3F (threshold), then for 1 s read 0xA466 and 0xA468 and the slave IRR (bit 4) every 1 ms; at the
end read 0xA46C 64 times back to back; record the first tick bit 4 of 0xA468 / IRR set, the
0xA466 empty/full/bit-5 flags over time, and the 64 bytes (constant, EE, 00, FF, or a changing
noise). Repeat with a line-in tone and silence (if the board has a wired source) so "unconnected
ADC" and "ADC records the line" are told apart. (R3) overflow: never read 0xA46C for 2 x 32768
bytes' time at rate 7 with bit 6 set; record when 0xA466 bit 5 and bit 7 first read 1, and
whether a later 0xA46C read still returns bytes. (R4) mode crossing: with playback running write
0xA468 bit 6 = 1 and 0 mid-play and look at the line-out recording and 0xA466 for a stop or a
glitch (confirms MAME's stop-in-record vs ours). (R5) 0xA66E: read it at power-up state, write
00, 01, 02, FF, 00 each followed by 4 reads, with the PCM tone (as `pcmvol` SEG: 689 Hz sine)
and the FM reference both playing across the writes and the line-out recorded: read-back values
(FF, last write, bit 0 only), and which source goes silent (PCM only = MAME; FM too; neither =
port not decoded) and the unmute ramp time. Meaning: R2 interrupt/bytes give the record model to
implement (FIFO fills at the rate from a constant or the line, flag per the threshold rule of
the play side); constant EE with no interrupt and no flags means the unconnected ADC records
nothing and the core only needs bit 6 to stop playback and keep reading EE; R5 FF read-back and
no mute means 0xA66E stays open bus and the item closes for that port. **Done when:** the
probe's captures are committed under `docs/probes/` and the core follows them with fail-first
rows in `tb_pc9821_pcm86` (expected bytes, flag times and 0xA66E read-back values taken from the
capture, not from the RTL): bit 6 stops playback (`snd_l/r` stay 0), 0xA46C returns the captured
bytes, the record interrupt and 0xA466 bit 5 match R2/R3, and 0xA66E read-back and the muted
source match R5 (or the rows assert FF/no effect if the capture shows the port is not decoded).

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a
capture or bench backs it):

- emulator/driver source, https://raw.githubusercontent.com/openbsd/src/master/sys/arch/luna88k/cbus/nec86hw.c: The same NetBSD driver sends 0xD1 and 0xD0 to the volume port (A466) as 'speaker on/off' (nec86hw_speaker_ctl, VOLUME_DELAY 10 us after each volume write).
