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

#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <sys/wait.h>
#include <unistd.h>

namespace {

// Spawn zstd directly via pipe()+fork()+execvp() without a shell.
struct ChildPipe {
    FILE* fp = nullptr;
    pid_t pid = -1;
};

ChildPipe spawnZstd(const std::vector<std::string>& args, bool writeEnd) {
    int fds[2];
    if (pipe(fds) != 0) {
        std::perror("snap: pipe");
        std::exit(1);
    }
    std::fflush(nullptr);
    const pid_t pid = fork();
    if (pid < 0) {
        std::perror("snap: fork");
        ::close(fds[0]);
        ::close(fds[1]);
        std::exit(1);
    }
    if (pid == 0) {
        if (writeEnd) {
            ::close(fds[1]);
            if (dup2(fds[0], STDIN_FILENO) < 0) _exit(127);
            ::close(fds[0]);
        } else {
            ::close(fds[0]);
            if (dup2(fds[1], STDOUT_FILENO) < 0) _exit(127);
            ::close(fds[1]);
        }
        std::vector<char*> argv;
        argv.reserve(args.size() + 1);
        for (const auto& a : args) argv.push_back(const_cast<char*>(a.c_str()));
        argv.push_back(nullptr);
        execvp(argv[0], argv.data());
        _exit(127);
    }
    if (writeEnd) {
        ::close(fds[0]);
        FILE* fp = fdopen(fds[1], "wb");
        if (!fp) {
            std::perror("snap: fdopen");
            ::close(fds[1]);
            std::exit(1);
        }
        return {fp, pid};
    } else {
        ::close(fds[1]);
        FILE* fp = fdopen(fds[0], "rb");
        if (!fp) {
            std::perror("snap: fdopen");
            ::close(fds[0]);
            std::exit(1);
        }
        return {fp, pid};
    }
}

int reapChild(pid_t pid) {
    int st = 0;
    while (waitpid(pid, &st, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    return (WIFEXITED(st) && WEXITSTATUS(st) == 0) ? 0 : -1;
}

// Serialize through a pipe (zstd) or into memory (the state hash).
class PipeSave final : public VerilatedSerialize {
    FILE* m_fp = nullptr;
    pid_t m_pid = -1;
    bool m_hashOnly = false;
public:
    uint64_t m_hash = 1469598103934665603ULL;
    uint64_t m_bytes = 0;
    void openZstd(const std::string& file) {
        ChildPipe cp = spawnZstd({"zstd", "-q", "-1", "-T1", "-f", "-o", file}, true);
        m_fp = cp.fp;
        m_pid = cp.pid;
        m_isOpen = (m_fp != nullptr);
        header();
    }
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
        if (m_fp) {
            const int rc_close = std::fclose(m_fp);
            m_fp = nullptr;
            const int rc_wait = (m_pid > 0) ? reapChild(m_pid) : 0;
            m_pid = -1;
            if (rc_close != 0 || rc_wait != 0) {
                std::fprintf(stderr, "snap: compressor failed\n");
                std::exit(1);
            }
        }
    }
    ~PipeSave() override { close(); }
};

class PipeRestore final : public VerilatedDeserialize {
    FILE* m_fp = nullptr;
    pid_t m_pid = -1;
public:
    void openZstd(const std::string& file) {
        ChildPipe cp = spawnZstd({"zstd", "-q", "-dc", "--", file}, false);
        m_fp = cp.fp;
        m_pid = cp.pid;
        m_isOpen = (m_fp != nullptr);
        m_endp = m_bufp;
        header();
    }
    void fill() override {
        uint8_t* rp = m_bufp;
        for (const uint8_t* sp = m_cp; sp < m_endp; *rp++ = *sp++) {}
        m_endp = m_bufp + (m_endp - m_cp);
        m_cp = m_bufp;
        const size_t want = m_bufp + bufferSize() - m_endp;
        const size_t got = fread(m_endp, 1, want, m_fp);
        if (got == 0 && ferror(m_fp)) {
            std::fprintf(stderr, "snap: read failed\n");
            std::exit(1);
        }
        m_endp += got;
    }
    void close() override {
        if (!m_isOpen) return;
        trailer();
        m_isOpen = false;
        if (m_fp) {
            std::fclose(m_fp);
            m_fp = nullptr;
            const int rc_wait = (m_pid > 0) ? reapChild(m_pid) : 0;
            m_pid = -1;
            if (rc_wait != 0) {
                std::fprintf(stderr, "snap: decompressor failed\n");
                std::exit(1);
            }
        }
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
        os.openZstd(file);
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
            is.openZstd(restore);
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
            if (!is.isOpen()) {
                std::fprintf(stderr, "snap: cannot read %s\n", restore.c_str());
                return 1;
            }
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
        const size_t jobsRaw = jobsS.empty() ? 1 : std::strtoul(jobsS.c_str(), nullptr, 0);
        const size_t jobs = jobsRaw ? jobsRaw : 1;
        size_t running = 0, failed = 0;
        bool isChild = false;
        auto reapOne = [&]() {
            int st = 0;
            pid_t r;
            do { r = wait(&st); } while (r < 0 && errno == EINTR);
            if (r < 0) {
                std::perror("snap: wait");
                ++failed;
                return false;
            }
            --running;
            if (!WIFEXITED(st) || WEXITSTATUS(st)) ++failed;
            return true;
        };
        std::fflush(stdout);
        for (size_t i = 0; i < vals.size(); ++i) {
            if (running == jobs) { if (!reapOne()) break; }
            const pid_t pid = fork();
            if (pid < 0) {
                std::perror("snap: fork");
                ++failed;
                continue;
            }
            if (pid == 0) {
                speed = vals[i];
                std::printf("SWEEP child speed=%u\n", speed);
                isChild = true;
                break;
            }
            ++running;
        }
        if (!isChild) {
            while (running) { if (!reapOne()) break; }
            std::printf("SWEEP done: %zu variants, %zu failed, %.2f s wall\n", vals.size(), failed, secs(t0));
            return failed ? 1 : 0;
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
