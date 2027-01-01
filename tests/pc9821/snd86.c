/*
 * snd86 - run a script of PC-9801-86 port operations on the reference Xe10 under Linux, with tight timing.
 *
 *   snd86 [-n] [-f] [-a MINATT] [-R] [-T SECONDS] SCRIPT
 *
 * One process: the script is read and checked whole before the first port access, then run op by op with
 * iopl(3). Port meanings: NP2kai cbus/pcm86io.c and cbus/board86.c, docs/dev/pc9821-port-status.md. The
 * board's interrupt is never used: the run refuses to start unless the slave 8259 masks IRQ12 (0x0A bit 4,
 * the -86's INT5), and the cleanup turns the board's sources off (0x29 <- 00, 0xA468 bit 5 clear).
 *
 * Options:
 *   -n          dry run: a small software stand-in for the ports, no iopl (for testing a script); with
 *               SND86_DRY_WRAP=N in the environment its FIFO wraps (below) at its first N empties
 *   -f          first touch: no YM2608 access before the script (the as-found SSG registers are not read, so
 *               the cleanup does not put them back and `opn 0x07` is refused)
 *   -a MINATT   refuse a 0xA466 PCM volume write (bits 7:5 = 101) below attenuation MINATT (0-15)
 *   -R          no SCHED_FIFO (by default the run takes SCHED_FIFO priority 10; the kernel's RT throttle still
 *               leaves 5% to the rest); -r, the old switch for it, is accepted and changes nothing
 *   -T SECONDS  abort the run after this long (default 1800)
 *
 * Script: one op per line, numbers in C syntax, '#' starts a comment. Times are in microseconds.
 *   title TEXT | note TEXT          a line in the log (note: with its time)
 *   out PORT VAL | outw PORT VAL    one OUT       in PORT | inw PORT    one IN, logged
 *   opn REG VAL | opx REG VAL       a YM2608 write, base (0x188/0x18A) or extended (0x18C/0x18E) bank,
 *                                   each OUT after 0x188 bit 7 (BUSY) reads clear (bounded, 2 ms)
 *   opnr REG | opxr REG             select, then read the data port, logged
 *   wait PORT MASK VAL TMO [TAG]    IN until (v & MASK) == VAL, at most TMO us; logs polls, time, value
 *   onto abort|cont                 what a wait's timeout does (default abort: the cleanup runs)
 *   delay US | at US | anchor       busy wait (feeding the PCM); `at` waits until US after the last anchor
 *   sleep US                        nanosleep, no feeding (refused while a PCM source is active)
 *   cli | sti                       a cli section, aborted past 20 ms (ARTIC). Interrupts stay ON: the
 *                                   kernel emulates iopl(3) and turns a user CLI or STI into a no-op
 *                                   (Linux arch/x86/kernel/traps.c fixup_iopl_exception, "pretending it's
 *                                   a NOP"); the header's cli=nop says so
 *   trace N PORT...                 N rounds of back-to-back INs of each PORT (interrupts on, as for cli);
 *                                   logs the changes per port (round:value) and the ARTIC ticks of the whole
 *   watch PERIOD COUNT PORT...      COUNT samples PERIOD us apart; logs each port's changes with times
 *   art                             logs the clock and the ARTIC counter
 *   mark ID                         the sync marker (below); markcfg ATT DBFS sets its volume
 *   pcmsrc sine HZ DBFS MS FMT RATE the PCM source: a sine for the format FMT (0xA46A bits 6:4) at the
 *   pcmsrc bytes COUNT B...         rate index RATE (0xA468 bits 2:0); or COUNT bytes of the repeated
 *   pcmsrc file PATH                pattern; or a raw file; `pcmsrc none` drops it
 *   pcmfill [N]                     feed until full, the source ends or N bytes; logs the bytes
 *   pcmdrain TMO                    feed to the source's end, then wait for 0xA466 bit 6 (empty); a wrap
 *                                   (below) stops the PCM and logs `wrap` instead of `empty`
 *   pcmw N VAL                      N raw writes of VAL to 0xA46C, no full check (overflow rows)
 *   adpsrc COUNT B...               ADPCM-B bytes fed from the CPU: on BRDY (0x18C bit 3), 0x108 <- byte,
 *   adpfeed US                      then 0x110 <- 80; adpfeed feeds for US, or until COUNT bytes are in
 *   flush                           write the log buffer out (it is otherwise held until no PCM plays)
 *   feed off|on                     stop or resume the background feeding
 * While a PCM or ADPCM-B source is active and feeding is on, every delay, at, wait and watch keeps feeding it.
 *
 * Guards: a 0x188 select of 0x2E is refused unless the last prescaler select was 0x2D (0x2F then 0x2E stops
 * the YM2608 until a reset, docs/dev/opna-vendoring.md "Prescaler"); opn 0x07 keeps the as-found bits 7:6.
 *
 * The marker: 0xA468 <- rate 2, stop and reset; 0xA46A <- B0; 0xA466 <- A0 | ATT (default 6); a 1000 Hz sine
 * at DBFS (default -18) for 100 ms, 50 ms silence, then the ID's 8 bits, MSB first, 20 ms each: 2000 Hz for 1,
 * silence for 0; 20 ms silence; prefilled, started, drained, stopped. Its log line holds the start write's time.
 *
 * The wrap: on the Xe10 a FIFO that runs empty while playing does not always stop. Its count passes zero and
 * the board plays on from its 32 KiB RAM in laps of 65536 bytes, 0xA466 bits 7 and 5 set again, until a later
 * lap happens to stop (docs/probes/LNX-XE10-SND-CAL.TXT, PA11 and PA10). pcmdrain and the marker watch for it
 * from the source's end: bit 5 setting, or bit 7 setting after it had cleared, is a wrap; they then clear
 * 0xA468 bit 7, so the recording holds only the source. Bit 5 already set when the watch starts (after an
 * earlier wrap it stays set until a FIFO reset, todo/audio/pcm86-status.md) hides the first sign, so the
 * watch also stops on time: the FIFO's 32 KiB (plus the byte past full) at the byte rate 0xA468 and 0xA46A
 * select, plus 1/8 and 50 ms. That stop clears 0xA468 bit 7 as well and logs `time` (b5arm=1: bit 5 was set).
 *
 * Underruns: while the PCM plays (0xA468 bit 7) and its source has data left, the feed logs `underrun` when
 * 0xA466 reads empty (bit 6) and `midwrap` when bit 5 sets; the cleanup line counts both and gives the
 * longest gap between two feeds while playing (feedgap_us).
 *
 * Provenance: the header's `H prov` line is the machine's kernel, uptime and, when the image provides it,
 * how the boot began (/run/xe10-boot, written by dosboot's xe10boot).
 *
 * Log (stdout): `H` header, `L line t_us artic op ... result` per logged op, `C` cleanup, `E rc=N reason`.
 * t_us is CLOCK_MONOTONIC from the start; artic is the 307.2 kHz ARTIC counter (0x5C/0x5F) from the start.
 *
 * Built with SND86_SIM defined (tests/pc9821/tb_pc9821_snd86_script.cpp includes this file, as C++), the ports,
 * the clock and the exit are the simulated core's: sim_in, sim_inw, sim_out, sim_now_ns and sim_exit, defined
 * before the include. The rest of the run is this file's.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <sched.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef SND86_SIM
#define SND86_SIM 0
#include <sys/io.h>
#endif
#include <sys/mman.h>
#if !SND86_SIM
#include <sys/utsname.h>
#endif
#include <time.h>
#include <unistd.h>

#define VERSION 1
#define MAXOPS 65536
#define MAXARG 72
#define LOGSZ (1u << 20)
#define CLI_MAX_TICKS 6144u /* 20 ms of ARTIC */
#define BUSY_US 2000

enum {
	O_TITLE, O_NOTE, O_OUT, O_OUTW, O_IN, O_INW, O_OPN, O_OPX, O_OPNR, O_OPXR, O_WAIT, O_ONTO, O_DELAY,
	O_AT, O_ANCHOR, O_SLEEP, O_CLI, O_STI, O_TRACE, O_WATCH, O_ART, O_MARK, O_MARKCFG, O_PCMSRC, O_PCMFILL,
	O_PCMDRAIN, O_PCMW, O_ADPSRC, O_ADPFEED, O_FLUSH, O_FEED
};

struct op {
	int kind, line, n;
	long a[MAXARG];
	char *s;
};

static struct op *ops;
static int nops;
static int dry, min_att, rt, first_touch;
static long time_cap = 1800;
static volatile sig_atomic_t stop_req;
static int onto_abort = 1;
static int in_cli;
static uint64_t cli_t0;
static int last_presc, presc_touched, a66e_touched;
static uint8_t r7_found;
static uint8_t sh_a468 = 0x08; /* the last 0xA468 write (OUT) */
static uint8_t sh_a46a = 0x30; /* the last 0xA46A write (OUT), the format */
static int busy_tmo;

/* ---- the log ---- */

static char *logbuf;
static size_t loglen;
static int stdout_dead;
static int log_fd = 1;

static void flush_log(void)
{
	size_t off = 0;
	while (off < loglen && !stdout_dead) {
		ssize_t w = write(log_fd, logbuf + off, loglen - off);
		if (w < 0) {
			if (errno == EINTR)
				continue;
			stdout_dead = 1;
			break;
		}
		off += (size_t)w;
	}
	loglen = 0;
}

static void lg(const char *fmt, ...)
{
	va_list ap;
	int n;
	if (loglen > LOGSZ - 4096)
		flush_log();
	va_start(ap, fmt);
	n = vsnprintf(logbuf + loglen, LOGSZ - loglen, fmt, ap);
	va_end(ap);
	if (n > 0)
		loglen += (size_t)n < LOGSZ - loglen ? (size_t)n : LOGSZ - loglen - 1;
}

/* ---- time ---- */

static uint64_t t_start_ns;

static uint64_t mono_ns(void)
{
#if SND86_SIM
	return sim_now_ns();
#endif
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static uint64_t now_us(void)
{
	return (mono_ns() - t_start_ns) / 1000u;
}

/* ---- ports: the machine, or the dry-run stand-in ---- */

static uint8_t fake_in(uint16_t p);
static void fake_out(uint16_t p, uint8_t v);

#if SND86_SIM
#define inb(p) sim_in(p)
#define inw(p) sim_inw(p)
#define outb(v, p) sim_out(p, v)
#define outw(v, p) (sim_out(p, (uint8_t)(v)), sim_out((uint16_t)((p) + 1), (uint8_t)((v) >> 8)))
#endif

static inline uint8_t IN(uint16_t p)
{
	return dry ? fake_in(p) : inb(p);
}

static inline uint16_t INW(uint16_t p)
{
	return dry ? (uint16_t)(fake_in(p) | (fake_in((uint16_t)(p + 1)) << 8)) : inw(p);
}

static inline void RAWOUT(uint16_t p, uint8_t v)
{
	if (dry)
		fake_out(p, v);
	else
		outb(v, p);
}

/* interrupts off and on: the machine's cli/sti (the simulation has no interrupts to mask) */
static inline void irq_off(void)
{
	if (!dry && !SND86_SIM)
		__asm__ volatile("cli");
}

static inline void irq_on(void)
{
	if (!dry && !SND86_SIM)
		__asm__ volatile("sti");
}

/* the end of the run */
static void finish(int code)
{
#if SND86_SIM
	sim_exit(code);
#endif
	exit(code);
}

/* ARTIC: 24 bits at 307.2 kHz, the high byte at 0x5F, a coherent low word from two reads of 0x5C
 * (tools/hwprobe/xe10t/lib.inc artic_read). Extended to 64 bits from the start. */
static uint32_t art_last;
static uint64_t art_ext;

static uint32_t art_raw(void)
{
	for (;;) {
		uint8_t h1 = IN(0x5F), h2;
		uint16_t a = INW(0x5C), b;
		for (int k = 0; k < 8; k++) {
			b = INW(0x5C);
			if ((uint16_t)(b - a) <= 2)
				break;
			a = b;
		}
		h2 = IN(0x5F);
		if (h1 == h2)
			return ((uint32_t)h1 << 16) | a;
	}
}

static uint64_t art(void)
{
	uint32_t r = art_raw();
	art_ext += (r - art_last) & 0xFFFFFFu;
	art_last = r;
	return art_ext;
}

static void fail(int line, const char *fmt, ...);

static void OUT(int line, uint16_t p, uint8_t v)
{
	if (p == 0x188 && v >= 0x2D && v <= 0x2F) {
		if (v == 0x2E && last_presc != 0x2D)
			fail(line, "refused: prescaler select 2E not straight after 2D (2F then 2E stops the chip)");
		last_presc = v;
		presc_touched = 1;
	}
	if (p == 0xA466 && (v & 0xE0) == 0xA0 && (v & 0x0F) < min_att)
		fail(line, "refused: 0xA466 <- %02X is below the attenuation cap %d (-a)", v, min_att);
	if (p == 0xA66E)
		a66e_touched = 1;
	if (p == 0xA468)
		sh_a468 = v;
	if (p == 0xA46A)
		sh_a46a = v;
	RAWOUT(p, v);
}

/* ---- dry-run stand-in: enough for a script to run its course ---- */

static uint8_t f_reg[2][256], f_sel[2], f_a460 = 0x40, f_a468 = 0x08, f_a46a = 0xB0;
static double f_cnt, f_lastdrain;
static int f_wraps, f_b5;
static const double rate_hz[8] = {44100, 33075, 22050, 16537.5, 11025, 8268.75, 5512.5, 4134.375};

static int fmt_bpf(int fmt)
{
	static const int b[8] = {2, 2, 2, 4, 1, 1, 1, 2};
	return b[(fmt >> 4) & 7];
}

static void f_drain(void)
{
	double t = (double)mono_ns() * 1e-9;
	if (f_a468 & 0x80) {
		f_cnt -= (t - f_lastdrain) * rate_hz[f_a468 & 7] * fmt_bpf(f_a46a);
		if (f_cnt < fmt_bpf(f_a46a) && f_wraps > 0) {
			f_wraps--;
			f_cnt += 65536;
			f_b5 = 1;
		}
		if (f_cnt < 0)
			f_cnt = 0;
	}
	f_lastdrain = t;
}

static uint8_t fake_in(uint16_t p)
{
	switch (p) {
	case 0x5C: case 0x5D: case 0x5F: {
		uint64_t tk = mono_ns() * 3072ull / 10000000ull;
		return p == 0x5C ? (uint8_t)tk : p == 0x5D ? (uint8_t)(tk >> 8) : (uint8_t)(tk >> 16);
	}
	case 0x0A: return 0xFF;
	case 0x188: return 0x03;
	case 0x18C: return 0x0C;
	case 0x18A: return f_reg[0][f_sel[0]];
	case 0x18E: return f_reg[1][f_sel[1]];
	case 0xA460: return f_a460;
	case 0xA466: {
		f_drain();
		uint8_t v = (uint8_t)(((mono_ns() / 11338u) & 1) | (f_b5 ? 0x20 : 0));
		if (f_cnt >= 32768)
			v |= 0x80;
		else if (f_cnt < fmt_bpf(f_a46a))
			v |= 0x40;
		return v;
	}
	case 0xA468: return f_a468 & 0xEF;
	case 0xA46A: return f_a46a | 0x80;
	default: return 0xFF;
	}
}

static void fake_out(uint16_t p, uint8_t v)
{
	switch (p) {
	case 0x188: f_sel[0] = v; break;
	case 0x18C: f_sel[1] = v; break;
	case 0x18A: f_reg[0][f_sel[0]] = v; break;
	case 0x18E: f_reg[1][f_sel[1]] = v; break;
	case 0xA460: f_a460 = (uint8_t)(0x40 | (v & 3)); break;
	case 0xA468:
		f_drain();
		if ((v & 8) && !(f_a468 & 8))
			f_cnt = 0, f_b5 = 0;
		f_a468 = v;
		break;
	case 0xA46A: if (!(f_a468 & 0x20)) f_a46a = v & 0x7F; break;
	case 0xA46C: f_drain(); if (f_cnt < 65536) f_cnt += 1; break;
	default: break;
	}
}

/* ---- the YM2608 ---- */

static void busy(void)
{
	uint64_t t0 = mono_ns();
	unsigned k = 0;
	while (IN(0x188) & 0x80) {
		if ((++k & 15) == 0 && mono_ns() - t0 > BUSY_US * 1000ull) {
			busy_tmo++;
			return;
		}
	}
}

static void opw(int line, int ext, uint8_t r, uint8_t v)
{
	uint16_t a = ext ? 0x18C : 0x188;
	if (!ext && r == 0x07) {
		if (first_touch)
			fail(line, "refused: opn 0x07 under -f (bits 7:6 as found are unknown)");
		v = (uint8_t)((v & 0x3F) | (r7_found & 0xC0));
	}
	busy();
	OUT(line, a, r);
	busy();
	OUT(line, (uint16_t)(a + 2), v);
}

static uint8_t opr(int line, int ext, uint8_t r)
{
	uint16_t a = ext ? 0x18C : 0x188;
	busy();
	OUT(line, a, r);
	return IN((uint16_t)(a + 2));
}

/* ---- sources ---- */

#define TBL 4096
static int16_t sintab[TBL];

struct pcmsrc {
	int active, kind; /* 1 sine, 2 bytes, 3 file */
	uint32_t total, done;
	int bpf, b16, chl, chr;
	uint32_t ph, inc;
	int amp;
	uint8_t pat[MAXARG];
	int patn;
	uint8_t *buf;
	uint8_t frame[4];
	int fi;
} pcm;

struct adpsrc {
	int active;
	uint32_t total, done;
	uint8_t pat[MAXARG];
	int patn;
} adp;

static void pcm_frame(void)
{
	int16_t s = 0;
	if (pcm.kind == 1) {
		s = (int16_t)(((int32_t)sintab[pcm.ph >> 20] * pcm.amp) >> 15);
		pcm.ph += pcm.inc;
	}
	int n = 0;
	if (pcm.b16) {
		if (pcm.chl) { pcm.frame[n++] = (uint8_t)((uint16_t)s >> 8); pcm.frame[n++] = (uint8_t)s; }
		if (pcm.chr) { pcm.frame[n++] = (uint8_t)((uint16_t)s >> 8); pcm.frame[n++] = (uint8_t)s; }
	} else {
		if (pcm.chl) pcm.frame[n++] = (uint8_t)((uint16_t)s >> 8);
		if (pcm.chr) pcm.frame[n++] = (uint8_t)((uint16_t)s >> 8);
	}
	while (n < pcm.bpf) /* a format with no channel still takes its bytes per frame */
		pcm.frame[n++] = 0;
	pcm.fi = 0;
}

static uint8_t pcm_next(void)
{
	uint8_t b;
	if (pcm.kind == 2) {
		b = pcm.pat[pcm.done % (uint32_t)pcm.patn];
	} else if (pcm.kind == 3) {
		b = pcm.buf[pcm.done];
	} else {
		if (pcm.fi == 0 || pcm.fi >= pcm.bpf)
			pcm_frame();
		b = pcm.frame[pcm.fi++];
	}
	pcm.done++;
	return b;
}

/* underruns and stalls while playing with source data left (see "Underruns") */
static unsigned n_underrun, n_midwrap;
static uint64_t feed_last_us, feed_gap_max;
static uint8_t feed_v0;

/* feed the PCM: one 0xA466 read before every byte, so no byte is written at full; at most max bytes */
static uint32_t pcm_feed(uint32_t max)
{
	uint32_t n = 0;
	int play = pcm.active && pcm.done < pcm.total && (sh_a468 & 0x80);
	int first = play && !feed_last_us; /* the first read of a play is the baseline */
	if (play) {
		uint64_t t = now_us();
		if (feed_last_us && t - feed_last_us > feed_gap_max)
			feed_gap_max = t - feed_last_us;
		feed_last_us = t;
	} else {
		feed_last_us = 0;
	}
	while (pcm.active && pcm.done < pcm.total && n < max) {
		uint8_t v = IN(0xA466);
		if (play && first) {
			first = 0;
		} else if (play) {
			if ((v & 0x40) && !(feed_v0 & 0x40) && n_underrun++ < 64)
				lg("L %04d %llu - underrun done=%u/%u v=%02X\n", 0, (unsigned long long)now_us(), pcm.done,
				   pcm.total, v);
			if ((v & 0x20) && !(feed_v0 & 0x20) && n_midwrap++ < 64)
				lg("L %04d %llu - midwrap done=%u/%u v=%02X\n", 0, (unsigned long long)now_us(), pcm.done,
				   pcm.total, v);
		}
		if (play)
			feed_v0 = v;
		if (v & 0x80)
			break;
		RAWOUT(0xA46C, pcm_next());
		n++;
	}
	return n;
}

static uint32_t adp_feed(void)
{
	if (!adp.active || adp.done >= adp.total)
		return 0;
	if ((IN(0x18C) & 0x88) != 0x08)
		return 0;
	opw(0, 1, 0x08, adp.pat[adp.done % (uint32_t)adp.patn]);
	opw(0, 1, 0x10, 0x80);
	adp.done++;
	return 1;
}

static int feed_on = 1;

static void feed(void)
{
	if (!feed_on)
		return;
	if (pcm.active)
		pcm_feed(64);
	if (adp.active)
		adp_feed();
}

static int feeding(void)
{
	return feed_on && ((pcm.active && pcm.done < pcm.total) || (adp.active && adp.done < adp.total));
}

/* the end of a PCM play, from the source's end: 1 empty (0xA466 bit 6), 2 a wrap (bit 5 setting, or bit 7
 * setting after it had cleared), 3 the time stop (see "The wrap"); after 2 and 3, 0xA468 bit 7 is cleared;
 * 0 a call that saw none of them (v: the last read) */
struct pend {
	int armed, nf;
	uint8_t v0, v;
	uint64_t dl;
};

#define FIFO_BYTES 32769u

/* the PCM's bytes per second at the format and rate last written */
static double byte_rate(void)
{
	return rate_hz[sh_a468 & 7] * fmt_bpf(sh_a46a);
}

/* queued: the most bytes the FIFO can still hold to play */
static void pend_arm(struct pend *e, uint32_t queued)
{
	e->v0 = e->v = IN(0xA466);
	e->nf = !(e->v0 & 0x80);
	e->armed = 1;
	double us = (double)queued / byte_rate() * 1e6;
	e->dl = now_us() + (uint64_t)(us * 1.125) + 50000u;
}

static int pend_poll(struct pend *e)
{
	uint8_t v = IN(0xA466);
	e->v = v;
	if (v & 0x40)
		return 1;
	int wrap = ((v & 0x20) && !(e->v0 & 0x20)) || ((v & 0x80) && e->nf);
	if (wrap || now_us() > e->dl) {
		RAWOUT(0xA468, (uint8_t)(sh_a468 & 0x7F));
		sh_a468 &= 0x7F;
		return wrap ? 2 : 3;
	}
	if (!(v & 0x80))
		e->nf = 1;
	return 0;
}

static const char *const pend_name[4] = {"empty", "empty", "wrap", "time"};

/* ---- control ---- */

static int rc;
static const char *reason = "ok";
static int cur_line;
static void cleanup(void);

static void fail(int line, const char *fmt, ...)
{
	va_list ap;
	char m[256];
	va_start(ap, fmt);
	vsnprintf(m, sizeof m, fmt, ap);
	va_end(ap);
	lg("L %04d %llu - FAIL %s\n", line, (unsigned long long)now_us(), m);
	if (in_cli)
		irq_on();
	in_cli = 0;
	rc = 3;
	reason = "fail";
	cleanup();
	finish(rc);
}

static void check_stop(void)
{
	art(); /* keeps the 24-bit ARTIC's extension through its 54.6 s wrap */
	if (in_cli && art() - cli_t0 > CLI_MAX_TICKS)
		fail(cur_line, "cli section longer than 20 ms");
	if (stop_req)
		fail(cur_line, "stopped by signal %d", (int)stop_req);
	if (time_cap && now_us() > (uint64_t)time_cap * 1000000ull)
		fail(cur_line, "time cap of %ld s", time_cap);
}

static void spin_until(uint64_t t_us)
{
	unsigned k = 0;
	while (now_us() < t_us) {
		feed();
		if ((++k & 63) == 0)
			check_stop();
	}
}

static void sigh(int s)
{
	stop_req = s;
}

/* ---- the as-found state, and the cleanup ---- */

static uint8_t f0_a460, f0_a468, f0_a46a, f0_imr, f0_ssg[14];
static int found_ok;

static void read_found(void)
{
	f0_imr = IN(0x0A);
	f0_a460 = IN(0xA460);
	f0_a468 = IN(0xA468);
	f0_a46a = IN(0xA46A);
	found_ok = 1;
	if (first_touch) {
		lg("H found imr_s=%02X a460=%02X a466=%02X a468=%02X a46a=%02X ym2608=untouched\n", f0_imr, f0_a460,
		   IN(0xA466), f0_a468, f0_a46a);
		return;
	}
	for (int r = 0; r < 14; r++)
		f0_ssg[r] = opr(0, 0, (uint8_t)r);
	r7_found = f0_ssg[7];
	lg("H found imr_s=%02X a460=%02X a466=%02X a468=%02X a46a=%02X st188=%02X ssg=", f0_imr, f0_a460,
	   IN(0xA466), f0_a468, f0_a46a, IN(0x188));
	for (int r = 0; r < 14; r++)
		lg("%02X", f0_ssg[r]);
	lg("\n");
}

static void cleanup(void)
{
	static int done;
	if (done || !found_ok)
		return;
	done = 1;
	pcm.active = 0;
	adp.active = 0;
	/* the PCM: stop, reset, interrupt off, the format as found */
	RAWOUT(0xA468, 0x00);
	RAWOUT(0xA468, 0x08);
	RAWOUT(0xA468, f0_a468 & 0x0F & ~0x08);
	RAWOUT(0xA468, f0_a468 & 0x0F);
	RAWOUT(0xA46A, f0_a46a & 0x7F);
	if (a66e_touched)
		RAWOUT(0xA66E, 0x00);
	/* the extension open while the YM2608 is silenced */
	RAWOUT(0xA460, (uint8_t)(f0_a460 | 1));
	if (presc_touched) { /* 2F (-> /2), then 2D (-> /6): never 2E */
		busy(); RAWOUT(0x188, 0x2F); busy(); RAWOUT(0x18A, 0x00);
		busy(); RAWOUT(0x188, 0x2D); busy(); RAWOUT(0x18A, 0x00);
	}
	opw(0, 0, 0x27, 0x30); /* timers stopped, flags reset, CH3 normal (ends CSM) */
	opw(0, 0, 0x29, 0x00); /* channels 4-6 off and every interrupt enable clear: the reset value */
	for (int c = 0; c < 8; c++)
		if ((c & 3) != 3)
			opw(0, 0, 0x28, (uint8_t)c);
	for (int b = 0; b < 2; b++)
		for (int r = 0; r < 16; r++)
			if ((r & 3) != 3) {
				opw(0, b, (uint8_t)(0x40 + r), 0x7F);
				opw(0, b, (uint8_t)(0x80 + r), 0xFF);
			}
	opw(0, 0, 0x10, 0xBF); /* rhythm dump */
	opw(0, 1, 0x00, 0x01); /* ADPCM-B reset */
	opw(0, 1, 0x00, 0x00);
	opw(0, 1, 0x10, 0x80);
	opw(0, 1, 0x10, 0x00);
	if (first_touch) {
		for (int r = 8; r < 11; r++)
			opw(0, 0, (uint8_t)r, 0x00); /* the SSG volumes to 0, the rest left */
	} else {
		for (int r = 0; r < 14; r++)
			if (r != 7)
				opw(0, 0, (uint8_t)r, f0_ssg[r]);
		busy(); RAWOUT(0x188, 0x07); busy(); RAWOUT(0x18A, f0_ssg[7]);
	}
	RAWOUT(0xA460, f0_a460 & 0x03);
	RAWOUT(0xA466, 0x00); /* select 000 (the YM2608) at 0, select 101 (the PCM) at 0: the kits' ending */
	RAWOUT(0xA466, 0xA0);
	if (in_cli)
		irq_on();
	in_cli = 0;
	lg("C restored a460=%02X a468=%02X a46a=%02X ssg=%s presc=%s a66e=%s busy_tmo=%d imr_s=%02X underruns=%u "
	   "midwraps=%u feedgap_us=%llu\n",
	   IN(0xA460), IN(0xA468), IN(0xA46A), first_touch ? "vol0" : "0-13", presc_touched ? "2F,2D" : "-", a66e_touched ? "00" : "-", busy_tmo,
	   IN(0x0A), n_underrun, n_midwrap, (unsigned long long)feed_gap_max);
	lg("E rc=%d %s t=%llu\n", rc, reason, (unsigned long long)now_us());
	flush_log();
}

/* ---- parsing ---- */

static const struct { const char *name; int kind, min, max; } optab[] = {
	{"title", O_TITLE, 0, -1}, {"note", O_NOTE, 0, -1}, {"out", O_OUT, 2, 2}, {"outw", O_OUTW, 2, 2},
	{"in", O_IN, 1, 1}, {"inw", O_INW, 1, 1}, {"opn", O_OPN, 2, 2}, {"opx", O_OPX, 2, 2},
	{"opnr", O_OPNR, 1, 1}, {"opxr", O_OPXR, 1, 1}, {"wait", O_WAIT, 4, 5}, {"onto", O_ONTO, 1, 1},
	{"delay", O_DELAY, 1, 1}, {"at", O_AT, 1, 1}, {"anchor", O_ANCHOR, 0, 0}, {"sleep", O_SLEEP, 1, 1},
	{"cli", O_CLI, 0, 0}, {"sti", O_STI, 0, 0}, {"trace", O_TRACE, 2, 9}, {"watch", O_WATCH, 3, 10},
	{"art", O_ART, 0, 0}, {"mark", O_MARK, 1, 1}, {"markcfg", O_MARKCFG, 2, 2}, {"pcmsrc", O_PCMSRC, 1, MAXARG},
	{"pcmfill", O_PCMFILL, 0, 1}, {"pcmdrain", O_PCMDRAIN, 1, 1}, {"pcmw", O_PCMW, 2, 2},
	{"adpsrc", O_ADPSRC, 2, MAXARG}, {"adpfeed", O_ADPFEED, 1, 1}, {"flush", O_FLUSH, 0, 0},
	{"feed", O_FEED, 1, 1},
};

static int perr(int line, const char *m, const char *tok)
{
	fprintf(stderr, "snd86: line %d: %s%s%s\n", line, m, tok ? ": " : "", tok ? tok : "");
	return -1;
}

static int num(const char *t, long *v)
{
	char *e;
	errno = 0;
	*v = strtol(t, &e, 0);
	return errno || *t == 0 || *e != 0 ? -1 : 0;
}

static int parse(char *text)
{
	int line = 0;
	char *save = NULL;
	for (char *l = strtok_r(text, "\n", &save); l; l = strtok_r(NULL, "\n", &save)) {
		line++;
		char *h = strchr(l, '#');
		if (h)
			*h = 0;
		char *tok[MAXARG + 2];
		int nt = 0;
		char *sp = NULL;
		for (char *t = strtok_r(l, " \t\r", &sp); t && nt < MAXARG + 2; t = strtok_r(NULL, " \t\r", &sp))
			tok[nt++] = t;
		if (nt == 0)
			continue;
		int k = -1;
		for (size_t i = 0; i < sizeof optab / sizeof optab[0]; i++)
			if (!strcmp(tok[0], optab[i].name))
				k = (int)i;
		if (k < 0)
			return perr(line, "unknown op", tok[0]);
		if (nops >= MAXOPS)
			return perr(line, "too many ops", NULL);
		struct op *o = &ops[nops++];
		o->kind = optab[k].kind;
		o->line = line;
		if (o->kind == O_TITLE || o->kind == O_NOTE) {
			size_t len = 0;
			for (int i = 1; i < nt; i++)
				len += strlen(tok[i]) + 1;
			o->s = (char *)calloc(1, len + 1);
			for (int i = 1; i < nt; i++) {
				strcat(o->s, tok[i]);
				if (i + 1 < nt)
					strcat(o->s, " ");
			}
			continue;
		}
		if (nt - 1 < optab[k].min || (optab[k].max >= 0 && nt - 1 > optab[k].max))
			return perr(line, "wrong number of arguments", tok[0]);
		int first = 1;
		if (o->kind == O_FEED) {
			if (strcmp(tok[1], "on") && strcmp(tok[1], "off"))
				return perr(line, "feed takes on or off", tok[1]);
			o->a[0] = !strcmp(tok[1], "on");
			continue;
		}
		if (o->kind == O_ONTO) {
			if (strcmp(tok[1], "abort") && strcmp(tok[1], "cont"))
				return perr(line, "onto takes abort or cont", tok[1]);
			o->a[0] = !strcmp(tok[1], "abort");
			continue;
		}
		if (o->kind == O_PCMSRC) {
			o->s = strdup(tok[1]);
			first = 2;
			if (!strcmp(tok[1], "file")) {
				if (nt != 3)
					return perr(line, "pcmsrc file PATH", NULL);
				o->s = strdup(tok[2]);
				o->a[0] = 3;
				continue;
			}
			if (!strcmp(tok[1], "none")) {
				o->a[0] = 0;
				continue;
			}
		}
		if (o->kind == O_WAIT && nt == 6) {
			o->s = strdup(tok[5]);
			nt = 5;
		}
		for (int i = first; i < nt; i++) {
			long v;
			if (o->kind == O_PCMSRC && !strcmp(o->s, "sine") && (i == 2 || i == 3)) {
				char *e;
				double d = strtod(tok[i], &e);
				if (*e)
					return perr(line, "bad number", tok[i]);
				v = (long)lround(d * (i == 2 ? 1000.0 : 100.0)); /* HZ in mHz, DBFS in 1/100 dB */
			} else if (num(tok[i], &v)) {
				return perr(line, "bad number", tok[i]);
			}
			o->a[o->n++] = v;
		}
		if (o->kind == O_PCMSRC) {
			if (!strcmp(o->s, "sine")) {
				if (o->n != 5)
					return perr(line, "pcmsrc sine HZ DBFS MS FMT RATE", NULL);
				if (o->a[1] > 0 || o->a[4] < 0 || o->a[4] > 7 || o->a[2] <= 0 || o->a[2] > 600000)
					return perr(line, "pcmsrc sine: DBFS <= 0, RATE 0-7, MS 1-600000", NULL);
				memmove(o->a + 1, o->a, sizeof(long) * 5);
				o->a[0] = 1;
			} else if (!strcmp(o->s, "bytes")) {
				if (o->n < 2)
					return perr(line, "pcmsrc bytes COUNT B...", NULL);
				memmove(o->a + 1, o->a, sizeof(long) * (size_t)o->n);
				o->a[0] = 2;
			} else {
				return perr(line, "pcmsrc sine|bytes|file|none", o->s);
			}
		}
		if ((o->kind == O_OUT || o->kind == O_OUTW || o->kind == O_IN || o->kind == O_INW) &&
		    (o->a[0] < 0 || o->a[0] > 0xFFFF))
			return perr(line, "port out of range", NULL);
		if ((o->kind == O_TRACE && o->a[0] * (o->n - 1) > 8192) || (o->kind == O_TRACE && o->a[0] < 1))
			return perr(line, "trace: 1 to 8192 reads in all", NULL);
		if (o->kind == O_WATCH && (o->a[1] < 1 || o->a[1] > 100000 || o->a[0] < 0))
			return perr(line, "watch: COUNT 1-100000", NULL);
		if (o->kind == O_PCMW && (o->a[0] < 0 || o->a[0] > 70000))
			return perr(line, "pcmw: N 0-70000", NULL);
	}
	return 0;
}

/* ---- running ---- */

static uint64_t anchor_us;
static int mark_att = 6;
static long mark_cdb = -1800;

static void pcm_set_sine(double hz, long cdb, long ms, int fmt, int rate)
{
	memset(&pcm, 0, sizeof pcm);
	pcm.kind = 1;
	pcm.bpf = fmt_bpf(fmt);
	pcm.b16 = !((fmt >> 6) & 1);
	pcm.chl = (fmt >> 5) & 1;
	pcm.chr = (fmt >> 4) & 1;
	double fs = rate_hz[rate & 7];
	double frames = fs * (double)ms / 1000.0;
	pcm.total = (uint32_t)frames * (uint32_t)pcm.bpf;
	pcm.inc = (uint32_t)llround(hz / fs * 4294967296.0);
	pcm.amp = (int)lround(32767.0 * pow(10.0, (double)cdb / 2000.0));
	pcm.active = 1;
}

static void do_mark(int line, long id)
{
	if (pcm.active && pcm.done < pcm.total)
		fail(line, "mark while a PCM source plays");
	/* the burst: 1000 Hz 100 ms, 50 ms silence, 8 bits of 20 ms, 20 ms silence, at rate 2, 16-bit stereo */
	static uint8_t buf[32768];
	const double fs = 22050.0;
	uint32_t n = 0;
	double amp = 32767.0 * pow(10.0, (double)mark_cdb / 2000.0);
	int seg_f[11], seg_ms[11];
	seg_f[0] = 1000; seg_ms[0] = 100;
	seg_f[1] = 0; seg_ms[1] = 50;
	for (int b = 0; b < 8; b++) {
		seg_f[2 + b] = ((id >> (7 - b)) & 1) ? 2000 : 0;
		seg_ms[2 + b] = 20;
	}
	seg_f[10] = 0; seg_ms[10] = 20;
	for (int s = 0; s < 11; s++) {
		uint32_t frames = (uint32_t)(fs * seg_ms[s] / 1000.0);
		for (uint32_t i = 0; i < frames && n + 4 <= sizeof buf; i++) {
			double w = seg_f[s] ? amp * sin(2.0 * M_PI * seg_f[s] * (double)i / fs) : 0.0;
			int16_t v = (int16_t)lround(w);
			buf[n++] = (uint8_t)((uint16_t)v >> 8);
			buf[n++] = (uint8_t)v;
			buf[n++] = (uint8_t)((uint16_t)v >> 8);
			buf[n++] = (uint8_t)v;
		}
	}
	OUT(line, 0xA468, 0x02);
	OUT(line, 0xA468, 0x0A);
	OUT(line, 0xA468, 0x02);
	OUT(line, 0xA46A, 0xB0);
	OUT(line, 0xA466, (uint8_t)(0xA0 | mark_att));
	uint32_t w = 0;
	while (w < n) {
		if (IN(0xA466) & 0x80)
			break;
		RAWOUT(0xA46C, buf[w++]);
	}
	uint64_t a0 = art();
	uint64_t t0 = now_us();
	OUT(line, 0xA468, 0x82);
	uint64_t a1 = art();
	uint64_t dl = t0 + 2000000u;
	unsigned k = 0;
	struct pend pe;
	int end = 0;
	pend_arm(&pe, w);
	while (!(end = pend_poll(&pe))) {
		if (now_us() > dl)
			break;
		if ((++k & 255) == 0)
			check_stop();
	}
	uint64_t t1 = now_us();
	OUT(line, 0xA468, 0x02);
	OUT(line, 0xA468, 0x0A);
	OUT(line, 0xA468, 0x02);
	lg("L %04d %llu %llu mark %ld bytes=%u wrote=%u start_art=%llu,%llu %s_us=%llu%s\n", line,
	   (unsigned long long)t0, (unsigned long long)a0, id, n, w, (unsigned long long)a0, (unsigned long long)a1,
	   end ? pend_name[end] : "TIMEOUT", (unsigned long long)(t1 - t0), (pe.v0 & 0x20) ? " b5arm=1" : "");
}

static void run_op(struct op *o)
{
	cur_line = o->line;
	check_stop();
	switch (o->kind) {
	case O_TITLE:
		lg("L %04d %llu %llu title %s\n", o->line, (unsigned long long)now_us(), (unsigned long long)art(), o->s);
		break;
	case O_NOTE:
		lg("L %04d %llu %llu note %s\n", o->line, (unsigned long long)now_us(), (unsigned long long)art(), o->s);
		break;
	case O_OUT:
		OUT(o->line, (uint16_t)o->a[0], (uint8_t)o->a[1]);
		break;
	case O_OUTW:
		if (dry) {
			fake_out((uint16_t)o->a[0], (uint8_t)o->a[1]);
		} else {
			outw((uint16_t)o->a[1], (uint16_t)o->a[0]);
		}
		break;
	case O_IN: {
		uint64_t a = art();
		uint8_t v = IN((uint16_t)o->a[0]);
		lg("L %04d %llu %llu in %04lX =%02X\n", o->line, (unsigned long long)now_us(), (unsigned long long)a,
		   o->a[0], v);
		break;
	}
	case O_INW: {
		uint64_t a = art();
		uint16_t v = INW((uint16_t)o->a[0]);
		lg("L %04d %llu %llu inw %04lX =%04X\n", o->line, (unsigned long long)now_us(), (unsigned long long)a,
		   o->a[0], v);
		break;
	}
	case O_OPN:
	case O_OPX:
		opw(o->line, o->kind == O_OPX, (uint8_t)o->a[0], (uint8_t)o->a[1]);
		break;
	case O_OPNR:
	case O_OPXR: {
		uint8_t v = opr(o->line, o->kind == O_OPXR, (uint8_t)o->a[0]);
		lg("L %04d %llu - %s %02lX =%02X\n", o->line, (unsigned long long)now_us(),
		   o->kind == O_OPXR ? "opxr" : "opnr", o->a[0], v);
		break;
	}
	case O_WAIT: {
		uint16_t p = (uint16_t)o->a[0];
		uint8_t m = (uint8_t)o->a[1], want = (uint8_t)o->a[2], v;
		uint64_t a0 = art(), t0 = now_us(), dl = t0 + (uint64_t)o->a[3];
		unsigned long n = 0;
		int ok = 0;
		for (;;) {
			v = IN(p);
			n++;
			if ((v & m) == want) {
				ok = 1;
				break;
			}
			if ((n & 7) == 0) {
				if (in_cli) {
					if (art() - a0 > (uint64_t)o->a[3] * 3072u / 10000u + 1)
						break;
				} else if (now_us() > dl) {
					break;
				}
				if (!in_cli)
					feed();
				if ((n & 255) == 0)
					check_stop();
			}
		}
		uint64_t a1 = art(), t1 = now_us();
		lg("L %04d %llu %llu wait %04X %s n=%lu us=%llu ticks=%llu v=%02X%s%s\n", o->line,
		   (unsigned long long)t1, (unsigned long long)a1, p, ok ? "ok" : "TIMEOUT", n,
		   (unsigned long long)(t1 - t0), (unsigned long long)(a1 - a0), v, o->s ? " " : "", o->s ? o->s : "");
		if (!ok && onto_abort) {
			rc = 2;
			reason = "timeout";
			cleanup();
			finish(rc);
		}
		break;
	}
	case O_ONTO:
		onto_abort = (int)o->a[0];
		break;
	case O_DELAY:
		if (in_cli) {
			uint64_t a0 = art(), ticks = (uint64_t)o->a[0] * 3072u / 10000u;
			while (art() - a0 < ticks)
				check_stop();
		} else {
			spin_until(now_us() + (uint64_t)o->a[0]);
		}
		break;
	case O_AT:
		if (in_cli)
			fail(o->line, "at inside cli");
		spin_until(anchor_us + (uint64_t)o->a[0]);
		break;
	case O_ANCHOR:
		anchor_us = now_us();
		lg("L %04d %llu %llu anchor\n", o->line, (unsigned long long)anchor_us, (unsigned long long)art());
		break;
	case O_SLEEP: {
		if (feeding() || in_cli)
			fail(o->line, "sleep while feeding or inside cli");
		uint64_t end = now_us() + (uint64_t)o->a[0];
		while (now_us() + 1000 < end) {
			uint64_t left = end - now_us();
			if (left > 500000)
				left = 500000;
			struct timespec ts = {(time_t)(left / 1000000u), (long)(left % 1000000u) * 1000L};
			nanosleep(&ts, NULL);
			check_stop();
			art();
		}
		spin_until(end);
		break;
	}
	case O_CLI:
		if (!in_cli) {
			irq_off();
			in_cli = 1;
			cli_t0 = art();
		}
		break;
	case O_STI:
		if (in_cli)
			irq_on();
		in_cli = 0;
		break;
	case O_TRACE: {
		int np = o->n - 1;
		long rounds = o->a[0];
		static uint8_t tv[8192];
		int was = in_cli;
		if (!was)
			irq_off();
		uint64_t a0 = art();
		uint64_t c0 = mono_ns();
		for (long r = 0; r < rounds; r++)
			for (int i = 0; i < np; i++)
				tv[r * np + i] = IN((uint16_t)o->a[1 + i]);
		uint64_t a1 = art();
		if (!was)
			irq_on();
		uint64_t c1 = mono_ns();
		lg("L %04d %llu %llu trace rounds=%ld ticks=%llu ns=%llu", o->line, (unsigned long long)now_us(),
		   (unsigned long long)a0, rounds, (unsigned long long)(a1 - a0), (unsigned long long)(c1 - c0));
		for (int i = 0; i < np; i++) {
			lg(" | %04lX", o->a[1 + i]);
			int prev = -1;
			for (long r = 0; r < rounds; r++) {
				int v = tv[r * np + i];
				if (v != prev)
					lg(" %ld:%02X", r, v);
				prev = v;
			}
		}
		lg("\n");
		break;
	}
	case O_WATCH: {
		int np = o->n - 2;
		int prev[8];
		uint64_t t0 = now_us();
		lg("L %04d %llu %llu watch period=%ld count=%ld", o->line, (unsigned long long)t0,
		   (unsigned long long)art(), o->a[0], o->a[1]);
		size_t ll[8] = {0};
		char *seg[8];
		for (int i = 0; i < np; i++) {
			seg[i] = (char *)malloc(1 << 16);
			seg[i][0] = 0;
			prev[i] = -1;
		}
		for (long c = 0; c < o->a[1]; c++) {
			spin_until(t0 + (uint64_t)(c * o->a[0]));
			uint64_t t = now_us() - t0;
			for (int i = 0; i < np; i++) {
				int v = IN((uint16_t)o->a[2 + i]);
				if ((v != prev[i] || c == o->a[1] - 1) && ll[i] < (1 << 16) - 32)
					ll[i] += (size_t)snprintf(seg[i] + ll[i], (1 << 16) - ll[i], " %llu:%02X",
								  (unsigned long long)t, v);
				prev[i] = v;
			}
		}
		for (int i = 0; i < np; i++) {
			lg(" | %04lX%s", o->a[2 + i], seg[i]);
			free(seg[i]);
		}
		lg("\n");
		break;
	}
	case O_ART:
		lg("L %04d %llu %llu art\n", o->line, (unsigned long long)now_us(), (unsigned long long)art());
		break;
	case O_MARK:
		do_mark(o->line, o->a[0]);
		break;
	case O_MARKCFG:
		if (o->a[0] < min_att)
			fail(o->line, "marker attenuation below the cap");
		mark_att = (int)o->a[0] & 15;
		mark_cdb = o->a[1] * 100;
		break;
	case O_PCMSRC:
		free(pcm.buf);
		memset(&pcm, 0, sizeof pcm);
		if (o->a[0] == 1) {
			pcm_set_sine((double)o->a[1] / 1000.0, o->a[2], o->a[3], (int)o->a[4], (int)o->a[5]);
		} else if (o->a[0] == 2) {
			pcm.kind = 2;
			pcm.total = (uint32_t)o->a[1];
			pcm.patn = o->n - 1;
			for (int i = 0; i < pcm.patn; i++)
				pcm.pat[i] = (uint8_t)o->a[2 + i];
			pcm.active = 1;
		} else if (o->a[0] == 3) {
			FILE *f = fopen(o->s, "rb");
			if (!f)
				fail(o->line, "cannot open %s", o->s);
			fseek(f, 0, SEEK_END);
			long len = ftell(f);
			fseek(f, 0, SEEK_SET);
			pcm.buf = (uint8_t *)malloc((size_t)len + 1);
			if (!pcm.buf || fread(pcm.buf, 1, (size_t)len, f) != (size_t)len)
				fail(o->line, "cannot read %s", o->s);
			fclose(f);
			pcm.kind = 3;
			pcm.total = (uint32_t)len;
			pcm.active = 1;
		}
		break;
	case O_PCMFILL: {
		uint64_t t0 = now_us();
		uint32_t max = o->n ? (uint32_t)o->a[0] : 0xFFFFFFFFu;
		uint32_t n = pcm_feed(max);
		lg("L %04d %llu %llu pcmfill bytes=%u done=%u/%u us=%llu st=%02X\n", o->line, (unsigned long long)t0,
		   (unsigned long long)art(), n, pcm.done, pcm.total, (unsigned long long)(now_us() - t0), IN(0xA466));
		break;
	}
	case O_PCMDRAIN: {
		uint64_t t0 = now_us(), dl = t0 + (uint64_t)o->a[0], tsrc = 0;
		unsigned k = 0;
		struct pend pe = {0, 0, 0, 0, 0};
		int ok = 0;
		while (now_us() < dl) {
			if (pcm.active && pcm.done < pcm.total) {
				pcm_feed(64);
				if (pcm.done >= pcm.total)
					tsrc = now_us();
			} else {
				if (!pe.armed)
					pend_arm(&pe, FIFO_BYTES);
				if ((ok = pend_poll(&pe)))
					break;
			}
			if ((++k & 63) == 0)
				check_stop();
		}
		uint64_t t1 = now_us();
		lg("L %04d %llu %llu pcmdrain %s src_end=%llu %s=%llu done=%u/%u v=%02X%s\n", o->line,
		   (unsigned long long)t1, (unsigned long long)art(), ok == 1 ? "ok" : ok ? pend_name[ok] : "TIMEOUT",
		   (unsigned long long)tsrc, pend_name[ok], (unsigned long long)t1, pcm.done, pcm.total, pe.v,
		   pe.armed && (pe.v0 & 0x20) ? " b5arm=1" : "");
		if (!ok && onto_abort) {
			rc = 2;
			reason = "timeout";
			cleanup();
			finish(rc);
		}
		break;
	}
	case O_PCMW: {
		uint64_t a0 = art();
		for (long i = 0; i < o->a[0]; i++)
			RAWOUT(0xA46C, (uint8_t)o->a[1]);
		lg("L %04d %llu %llu pcmw n=%ld ticks=%llu st=%02X\n", o->line, (unsigned long long)now_us(),
		   (unsigned long long)a0, o->a[0], (unsigned long long)(art() - a0), IN(0xA466));
		break;
	}
	case O_ADPSRC:
		memset(&adp, 0, sizeof adp);
		adp.total = (uint32_t)o->a[0];
		adp.patn = o->n - 1;
		for (int i = 0; i < adp.patn; i++)
			adp.pat[i] = (uint8_t)o->a[1 + i];
		adp.active = 1;
		break;
	case O_ADPFEED: {
		uint64_t t0 = now_us(), dl = t0 + (uint64_t)o->a[0];
		uint32_t d0 = adp.done;
		unsigned k = 0;
		while (adp.done < adp.total && now_us() < dl) {
			adp_feed();
			if (feed_on && pcm.active)
				pcm_feed(64);
			if ((++k & 63) == 0)
				check_stop();
		}
		lg("L %04d %llu %llu adpfeed %s bytes=%u us=%llu\n", o->line, (unsigned long long)now_us(),
		   (unsigned long long)art(), adp.done >= adp.total ? "done" : "time", adp.done - d0,
		   (unsigned long long)(now_us() - t0));
		break;
	}
	case O_FLUSH:
		flush_log();
		break;
	case O_FEED:
		feed_on = (int)o->a[0];
		lg("L %04d %llu %llu feed %s\n", o->line, (unsigned long long)now_us(), (unsigned long long)art(),
		   feed_on ? "on" : "off");
		break;
	}
	if (!feeding() && !in_cli && loglen > LOGSZ / 2)
		flush_log();
}

/* H prov: the kernel, the uptime and the boot record (/run/xe10-boot), one line */
static void prov(void)
{
#if !SND86_SIM
	char up[64] = "-", boot[256] = "-";
	FILE *f;
	struct utsname u;
	if (dry)
		return;
	if ((f = fopen("/proc/uptime", "r"))) {
		if (fgets(up, sizeof up, f))
			up[strcspn(up, " .\n")] = 0;
		fclose(f);
	}
	if ((f = fopen("/run/xe10-boot", "r"))) {
		if (fgets(boot, sizeof boot, f))
			boot[strcspn(boot, "\n")] = 0;
		fclose(f);
	}
	if (uname(&u) < 0)
		strcpy(u.release, "-");
	lg("H prov kernel=%s uptime_s=%s %s\n", u.release, up, boot);
#endif
}

static uint64_t fnv(const char *s, size_t n)
{
	uint64_t h = 1469598103934665603ull;
	for (size_t i = 0; i < n; i++) {
		h ^= (uint8_t)s[i];
		h *= 1099511628211ull;
	}
	return h;
}

#if SND86_SIM
static int snd86_main(int argc, char **argv)
#else
int main(int argc, char **argv)
#endif
{
	int c;
	rt = 1;
	while ((c = getopt(argc, argv, "nfa:rRT:")) != -1) {
		switch (c) {
		case 'n': dry = 1; break;
		case 'f': first_touch = 1; break;
		case 'a': min_att = atoi(optarg); break;
		case 'r': break;
		case 'R': rt = 0; break;
		case 'T': time_cap = atol(optarg); break;
		default:
			fprintf(stderr, "usage: snd86 [-n] [-f] [-a MINATT] [-R] [-T SECONDS] SCRIPT\n");
			return 64;
		}
	}
	if (optind + 1 != argc) {
		fprintf(stderr, "usage: snd86 [-n] [-f] [-a MINATT] [-R] [-T SECONDS] SCRIPT\n");
		return 64;
	}
	if (dry && getenv("SND86_DRY_WRAP"))
		f_wraps = atoi(getenv("SND86_DRY_WRAP"));
	FILE *f = strcmp(argv[optind], "-") ? fopen(argv[optind], "rb") : stdin;
	if (!f) {
		perror(argv[optind]);
		return 66;
	}
	size_t cap = 1 << 16, len = 0;
	char *text = (char *)malloc(cap);
	for (;;) {
		if (len + 4096 > cap)
			text = (char *)realloc(text, cap *= 2);
		size_t r = fread(text + len, 1, cap - len - 1, f);
		if (r == 0)
			break;
		len += r;
	}
	text[len] = 0;
	uint64_t sha = fnv(text, len);
	/* number lines by keeping empty ones: replace each empty line by a comment */
	char *t2 = (char *)malloc(len * 2 + 2);
	size_t j = 0;
	for (size_t i = 0; i < len; i++) {
		if (text[i] == '\n' && (i == 0 || text[i - 1] == '\n'))
			t2[j++] = '#';
		t2[j++] = text[i];
	}
	t2[j] = 0;
	ops = (struct op *)calloc(MAXOPS, sizeof *ops);
	if (parse(t2))
		return 65;
	logbuf = (char *)malloc(LOGSZ);
	for (int i = 0; i < TBL; i++)
		sintab[i] = (int16_t)lround(32767.0 * sin(2.0 * M_PI * i / TBL));
#if !SND86_SIM
	if (!dry) {
		if (iopl(3) < 0) {
			perror("snd86: iopl(3)");
			return 1;
		}
		if (mlockall(MCL_CURRENT | MCL_FUTURE) < 0)
			perror("snd86: mlockall (continuing)");
		if (rt) {
			struct sched_param sp;
			memset(&sp, 0, sizeof sp);
			sp.sched_priority = 10;
			if (sched_setscheduler(0, SCHED_FIFO, &sp) < 0) {
				perror("snd86: SCHED_FIFO (continuing)");
				rt = 0;
			}
		}
	}
#endif
	if (!SND86_SIM) {
		signal(SIGINT, sigh);
		signal(SIGTERM, sigh);
		signal(SIGHUP, sigh);
		signal(SIGPIPE, SIG_IGN);
	}
	t_start_ns = mono_ns();
	art_last = art_raw();
	art_ext = 0;
	lg("H snd86 v%d script_fnv=%016llx ops=%d dry=%d first=%d min_att=%d rt=%d cli=%s\n", VERSION,
	   (unsigned long long)sha, nops, dry, first_touch, min_att, dry || SND86_SIM ? 0 : rt,
	   dry || SND86_SIM ? "none" : "nop");
	prov();
	read_found();
	if (!(f0_imr & 0x10)) {
		lg("L 0000 0 0 FAIL the slave 8259 does not mask IRQ12 (0x0A=%02X): a handler owns it\n", f0_imr);
		rc = 4;
		reason = "irq12-unmasked";
		found_ok = 0;
		lg("E rc=%d %s t=%llu\n", rc, reason, (unsigned long long)now_us());
		flush_log();
		return rc;
	}
	flush_log();
	for (int i = 0; i < nops; i++)
		run_op(&ops[i]);
	if (in_cli)
		irq_on();
	in_cli = 0;
	cleanup();
	return rc;
}
