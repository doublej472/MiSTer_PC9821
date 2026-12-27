// The C++ driver for a --savable (no --timing) tier: it owns the clock and saves or restores the whole
// Verilated model.
//
//   +SNAP_KEY=<hex>      the key the runner computed for this build and its input images; written into
//                        every snapshot and compared on restore (a mismatch exits 3, nothing is run)
//   +SAVE=<file>         save the model when snap_point first rises, or at posedge +SAVE_AT=<n>
//   +SAVE_EXIT           stop after the save (building a snapshot only)
//   +RESTORE=<file>      restore the model, then run on from the saved cycle
//   +FINAL_SAVE=<file>   save the model once $finish is reached (to compare end states byte for byte)
//   +SPEED=<n>           drive tb_speed (the OSD CPU Speed selector) from posedge +SPEED_AT=<n> (default 0)
//   +SWEEP=<a,b,...>     after the restore, fork one child per value: each drives tb_speed to it and runs
//                        to $finish from the same in-memory state (+SWEEP_JOBS=<n> at once, default 1)
//   +STATE_HASH          print an FNV-1a hash of the final model state instead of writing it
// A file name ending in .zst is written and read through zstd.
#include "verilated.h"
#include "verilated_save.h"
#define SNAP_STR2(x) #x
#define SNAP_STR(x) SNAP_STR2(x)
#include SNAP_STR(VM_TOP.h)

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <sys/wait.h>
#include <unistd.h>

namespace {

// Serialize through a pipe (zstd) or into memory (the state hash).
class PipeSave final : public VerilatedSerialize {
    FILE* m_fp = nullptr;
    bool m_hashOnly = false;
public:
    uint64_t m_hash = 1469598103934665603ULL;
    uint64_t m_bytes = 0;
    void openPipe(const std::string& cmd) { m_fp = popen(cmd.c_str(), "w"); m_isOpen = m_fp; header(); }
    void openHash() { m_hashOnly = true; m_isOpen = true; header(); }
    void flush() override {
        const size_t n = m_cp - m_bufp;
        if (m_hashOnly) {
            for (size_t i = 0; i < n; ++i) m_hash = (m_hash ^ m_bufp[i]) * 1099511628211ULL;
        } else if (n && fwrite(m_bufp, 1, n, m_fp) != n) {
            std::fprintf(stderr, "snap: write failed\n");
            std::exit(1);
        }
        m_bytes += n;
        m_cp = m_bufp;
    }
    void close() override {
        if (!m_isOpen) return;
        trailer();
        flush();
        m_isOpen = false;
        if (m_fp && pclose(m_fp) != 0) { std::fprintf(stderr, "snap: compressor failed\n"); std::exit(1); }
    }
    ~PipeSave() override { close(); }
};

class PipeRestore final : public VerilatedDeserialize {
    FILE* m_fp = nullptr;
public:
    void openPipe(const std::string& cmd) {
        m_fp = popen(cmd.c_str(), "r");
        m_isOpen = m_fp;
        m_endp = m_bufp;
        header();
    }
    void fill() override {
        uint8_t* rp = m_bufp;
        for (const uint8_t* sp = m_cp; sp < m_endp; *rp++ = *sp++) {}
        m_endp = m_bufp + (m_endp - m_cp);
        m_cp = m_bufp;
        m_endp += fread(m_endp, 1, m_bufp + bufferSize() - m_endp, m_fp);
    }
    void close() override {
        if (!m_isOpen) return;
        trailer();
        m_isOpen = false;
        pclose(m_fp);
    }
    ~PipeRestore() override { close(); }
};

bool endsWith(const std::string& s, const char* suf) {
    const size_t n = std::strlen(suf);
    return s.size() >= n && s.compare(s.size() - n, n, suf) == 0;
}

std::string plusArg(VerilatedContext& ctx, const char* name) {
    const std::string pfx = std::string("+") + name + "=";
    const char* m = ctx.commandArgsPlusMatch((std::string(name) + "=").c_str());
    if (!m || std::strncmp(m, pfx.c_str(), pfx.size()) != 0) return "";
    return std::string(m + pfx.size());
}

bool plusFlag(VerilatedContext& ctx, const char* name) {
    const char* m = ctx.commandArgsPlusMatch(name);
    return m && m[0] == '+' && std::strcmp(m + 1, name) == 0;
}

double secs(std::chrono::steady_clock::time_point a) {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - a).count();
}

void writeState(VerilatedContext& ctx, VM_TOP& top, const std::string& file, const std::string& key,
                uint64_t posedges, const char* what) {
    const auto t0 = std::chrono::steady_clock::now();
    if (endsWith(file, ".zst")) {
        PipeSave os;
        os.openPipe("zstd -q -1 -T1 -f -o '" + file + "'");
        os << key << posedges << &ctx << top;
        os.close();
        std::printf("SNAP %s %s at posedge %llu: %llu bytes raw (%.2f s)\n", what, file.c_str(),
                    (unsigned long long)posedges, (unsigned long long)os.m_bytes, secs(t0));
    } else {
        VerilatedSave os;
        os.open(file.c_str());
        if (!os.isOpen()) { std::fprintf(stderr, "snap: cannot write %s\n", file.c_str()); std::exit(1); }
        os << key << posedges << &ctx << top;
        os.close();
        std::printf("SNAP %s %s at posedge %llu (%.2f s)\n", what, file.c_str(),
                    (unsigned long long)posedges, secs(t0));
    }
    std::fflush(stdout);
}

}  // namespace

int main(int argc, char** argv) {
    VerilatedContext ctx;
    ctx.commandArgs(argc, argv);
    ctx.threads(1);  // no worker pool: the +SWEEP children are fork()ed from this process
    VM_TOP top(&ctx);

    const std::string key = plusArg(ctx, "SNAP_KEY");
    const std::string save = plusArg(ctx, "SAVE");
    const std::string saveAtS = plusArg(ctx, "SAVE_AT");
    const std::string restore = plusArg(ctx, "RESTORE");
    const std::string finalSave = plusArg(ctx, "FINAL_SAVE");
    const bool saveExit = plusFlag(ctx, "SAVE_EXIT");
    const bool stateHash = plusFlag(ctx, "STATE_HASH");
    const uint64_t saveAt = saveAtS.empty() ? 0 : std::strtoull(saveAtS.c_str(), nullptr, 0);
    if ((!save.empty() || !restore.empty()) && key.empty()) {
        std::fprintf(stderr, "snap: +SAVE/+RESTORE need +SNAP_KEY (the runner computes it)\n");
        return 2;
    }

    uint64_t posedges = 0;
    const auto t0 = std::chrono::steady_clock::now();
    if (!restore.empty()) {
        std::string fkey;
        if (endsWith(restore, ".zst")) {
            PipeRestore is;
            is.openPipe("zstd -q -dc '" + restore + "'");
            is >> fkey;
            if (fkey != key) {
                std::fprintf(stderr, "SNAP STALE %s: key %s, this build %s\n", restore.c_str(),
                             fkey.c_str(), key.c_str());
                std::fflush(nullptr);
                std::_Exit(3);
            }
            is >> posedges >> &ctx >> top;
            is.close();
        } else {
            VerilatedRestore is;
            is.open(restore.c_str());
            is >> fkey;
            if (fkey != key) {
                std::fprintf(stderr, "SNAP STALE %s: key %s, this build %s\n", restore.c_str(),
                             fkey.c_str(), key.c_str());
                std::fflush(nullptr);
                std::_Exit(3);
            }
            is >> posedges >> &ctx >> top;
            is.close();
        }
        std::printf("SNAP restored %s at posedge %llu (%.2f s)\n", restore.c_str(),
                    (unsigned long long)posedges, secs(t0));
        std::fflush(stdout);
    }

    const std::string speedS = plusArg(ctx, "SPEED");
    const std::string speedAtS = plusArg(ctx, "SPEED_AT");
    unsigned speed = speedS.empty() ? 0 : std::strtoul(speedS.c_str(), nullptr, 0);
    const uint64_t speedAt = speedAtS.empty() ? 0 : std::strtoull(speedAtS.c_str(), nullptr, 0);
    const std::string sweepS = plusArg(ctx, "SWEEP");
    const std::string jobsS = plusArg(ctx, "SWEEP_JOBS");
    if (!sweepS.empty()) {
        std::vector<unsigned> vals;
        for (size_t p = 0; p <= sweepS.size();) {
            size_t q = sweepS.find(',', p);
            if (q == std::string::npos) q = sweepS.size();
            vals.push_back(std::strtoul(sweepS.substr(p, q - p).c_str(), nullptr, 0));
            p = q + 1;
        }
        const size_t jobs = jobsS.empty() ? 1 : std::strtoul(jobsS.c_str(), nullptr, 0);
        size_t running = 0, failed = 0;
        std::fflush(stdout);
        for (size_t i = 0; i < vals.size(); ++i) {
            if (running == jobs) { int st; wait(&st); --running; if (!WIFEXITED(st) || WEXITSTATUS(st)) ++failed; }
            const pid_t pid = fork();
            if (pid == 0) { speed = vals[i]; std::printf("SWEEP child speed=%u\n", speed); break; }
            ++running;
            if (i + 1 == vals.size()) {
                while (running) { int st; wait(&st); --running; if (!WIFEXITED(st) || WEXITSTATUS(st)) ++failed; }
                std::printf("SWEEP done: %zu variants, %zu failed, %.2f s wall\n", vals.size(), failed, secs(t0));
                return failed ? 1 : 0;
            }
        }
    }

    bool saved = false;
    while (!ctx.gotFinish()) {
        top.tb_speed = posedges >= speedAt ? speed : 0;
        top.clk_sys = !top.clk_sys;
        ctx.timeInc(10);
        top.eval();
        if (top.clk_sys) ++posedges;
        if (!saved && !save.empty() && !top.clk_sys
            && (saveAt ? posedges == saveAt : top.snap_point)) {
            saved = true;
            writeState(ctx, top, save, key, posedges, "saved");
            if (saveExit) return 0;
        }
    }
    top.final();
    std::printf("SNAP run: %llu posedges, %.2f s wall\n", (unsigned long long)posedges, secs(t0));
    if (stateHash) {
        PipeSave os;
        os.openHash();
        os << key << posedges << &ctx << top;
        os.close();
        std::printf("SNAP final state: %llu bytes, fnv1a64 %016llx\n", (unsigned long long)os.m_bytes,
                    (unsigned long long)os.m_hash);
    }
    if (!finalSave.empty()) writeState(ctx, top, finalSave, key, posedges, "final");
    return 0;
}
