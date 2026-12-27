// tb_pc9821_snd86_script's C side: tools/xe10/snd86/snd86.c, the tool the reference Xe10 runs, compiled against
// the simulated core. snd86 runs as a coroutine (ucontext): each port access and each clock read it makes hands
// control back to the bench, which performs it on the core's I/O bus and resumes it with the answer.
//
// The bench calls (DPI): snd86_sim_start (the script and the tool's options), snd86_sim_next (the answer to the
// last request in, the next request out), snd86_wav_open/put/close (the 48 kHz line-out WAV).

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <ucontext.h>
#include <unistd.h>

namespace {

enum { REQ_IN = 0, REQ_INW = 1, REQ_OUT = 2, REQ_TIME = 3, REQ_DONE = 4 };

ucontext_t uc_bench, uc_tool;
char *tool_stack;
const size_t TOOL_STACK = 8u << 20;
int req_kind, req_port, req_val;
long long answer;
int started, done;
int tool_argc;
char *tool_argv[16];

void yield_to_bench(int kind, int port, int val)
{
	req_kind = kind;
	req_port = port;
	req_val = val;
	swapcontext(&uc_tool, &uc_bench);
}

uint8_t sim_in(uint16_t p)
{
	yield_to_bench(REQ_IN, p, 0);
	return (uint8_t)answer;
}

uint16_t sim_inw(uint16_t p)
{
	yield_to_bench(REQ_INW, p, 0);
	return (uint16_t)answer;
}

void sim_out(uint16_t p, uint8_t v)
{
	yield_to_bench(REQ_OUT, p, v);
}

uint64_t sim_now_ns(void)
{
	yield_to_bench(REQ_TIME, 0, 0);
	return (uint64_t)answer;
}

[[noreturn]] void sim_exit(int rc)
{
	done = 1;
	for (;;)
		yield_to_bench(REQ_DONE, 0, rc);
}

} // namespace

#define SND86_SIM 1
#include "../../tools/xe10/snd86/snd86.c"

namespace {

void tool_entry()
{
	sim_exit(snd86_main(tool_argc, tool_argv));
}

FILE *wav;
uint32_t wav_frames;

void put32(uint32_t v)
{
	uint8_t b[4] = {(uint8_t)v, (uint8_t)(v >> 8), (uint8_t)(v >> 16), (uint8_t)(v >> 24)};
	fwrite(b, 1, 4, wav);
}

void put16(uint16_t v)
{
	uint8_t b[2] = {(uint8_t)v, (uint8_t)(v >> 8)};
	fwrite(b, 1, 2, wav);
}

void wav_header(uint32_t frames)
{
	fseek(wav, 0, SEEK_SET);
	fwrite("RIFF", 1, 4, wav);
	put32(36 + frames * 4);
	fwrite("WAVEfmt ", 1, 8, wav);
	put32(16);
	put16(1);
	put16(2);
	put32(48000);
	put32(48000 * 4);
	put16(4);
	put16(16);
	fwrite("data", 1, 4, wav);
	put32(frames * 4);
}

} // namespace

// args: the tool's options and the script path, blank-separated (as snd86's command line); log: the run log's path.
extern "C" int snd86_sim_start(const char *args, const char *log)
{
	static char buf[1024];
	snprintf(buf, sizeof buf, "snd86 %s", args);
	tool_argc = 0;
	for (char *sp = nullptr, *t = strtok_r(buf, " ", &sp); t && tool_argc < 15; t = strtok_r(nullptr, " ", &sp))
		tool_argv[tool_argc++] = t;
	tool_argv[tool_argc] = nullptr;
	log_fd = open(log, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (log_fd < 0)
		return -1;
	tool_stack = (char *)malloc(TOOL_STACK);
	getcontext(&uc_tool);
	uc_tool.uc_stack.ss_sp = tool_stack;
	uc_tool.uc_stack.ss_size = TOOL_STACK;
	uc_tool.uc_link = nullptr;
	makecontext(&uc_tool, tool_entry, 0);
	started = 1;
	return 0;
}

// Resume the tool with the answer to its last request (a read's value, the clock in ns), and take its next
// request: kind 0 IN, 1 INW, 2 OUT (val the byte), 3 the clock, 4 the end (val the exit code).
extern "C" void snd86_sim_next(long long ans, int *kind, int *port, int *val)
{
	if (started && !done) {
		answer = ans;
		swapcontext(&uc_bench, &uc_tool);
	}
	*kind = done ? REQ_DONE : req_kind;
	*port = req_port;
	*val = req_val;
	if (done && log_fd > 1) {
		close(log_fd);
		log_fd = 1;
	}
}

extern "C" int snd86_wav_open(const char *path)
{
	wav = fopen(path, "wb");
	if (!wav)
		return -1;
	wav_frames = 0;
	wav_header(0);
	return 0;
}

extern "C" void snd86_wav_put(int l, int r)
{
	if (!wav)
		return;
	put16((uint16_t)l);
	put16((uint16_t)r);
	wav_frames++;
}

extern "C" void snd86_wav_close(void)
{
	if (!wav)
		return;
	wav_header(wav_frames);
	fclose(wav);
	wav = nullptr;
}
