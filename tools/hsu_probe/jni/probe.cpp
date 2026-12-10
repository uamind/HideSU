// tools/hsu_probe/jni/probe.cpp
// HideSU Zygisk 注入探针 —— 只写日志，不 hook、不改任何返回值。
//
// 目的：验证 Zygisk 载荷是否真的被加载进 com.chunqiunativecheck 的各个进程，
//       尤其是 com.chunqiunativecheck_zygote（u:r:app_zygote:s0，春秋 selinuxfs 探测的执行者）。
//
// 设计约束（见 docs/09-zygisk探针验证.md）：
//   1) 只调用 open/write/close/read/readlink/getpid/getppid/getuid/geteuid/clock_gettime；
//      不 hook 任何 libc 符号，不触碰 libchunqiunative.so。
//   2) 日志 fd 在 onLoad/ctor（root 域）打开，靠 fork 继承把写权限带进 app 进程；
//      postAppSpecialize 结束后立即 close，避免 fd 泄漏。
//   3) pre 阶段设置 DLCLOSE_MODULE_LIBRARY：post 回调完成后本 .so 被 dlclose，
//      目标进程的 /proc/<pid>/maps 不会长期留下探针映射。
//   4) 日志上限 1 MiB（含 header 计数），防止异常刷屏。
#include <android/log.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <stdio.h>
#include <string.h>

#include "zygisk.hpp"

#if ZYGISK_API_VERSION != 4
#warning "ZYGISK_API_VERSION != 4：Zygisk Next 1.4.5 的 loader 只回调 api_version 1..4，可能收不到 pre/post 回调"
#endif

namespace {

constexpr const char *kTag = "HSU_PROBE";
constexpr const char *kLogRoot = "/data/adb/hsu_probe.log";
constexpr const char *kLogTmp = "/data/local/tmp/hsu_probe.log";
constexpr long kMaxBytes = 2L << 20;  // 2 MiB 上限
constexpr int kTargetUid = 10361;     // com.chunqiunativecheck

int g_fd = -1;
long g_written = 0;
unsigned g_seq = 0;
int g_all_cached = -1;

// 运行期开关：root 建 /data/adb/hsu_probe.all 后，所有进程都记录（默认只记关注面）
bool log_all() {
    if (g_all_cached < 0) {
        g_all_cached = (::access("/data/adb/hsu_probe.all", F_OK) == 0) ? 1 : 0;
    }
    return g_all_cached == 1;
}

// 默认只记：目标包任意进程 / 目标 uid / 系统进程 / root 进程 / 隔离进程（9xxx）/ init 直系
// 注意：/proc/self/comm 只有 15 字符（"com.chunqiunativecheck_zygote" 会被截成 "ivecheck_zygote"），
//       所以名字匹配同时看 nice_name（JNI，全名）与 comm 后缀；uid 才是最稳的判据。
bool want(int uid_arg, const char *cmdline, const char *nice, const char *comm) {
    if (log_all()) return true;
    if (::getppid() == 1) return true;
    if (uid_arg == kTargetUid || uid_arg == 0 || uid_arg == 1000 || uid_arg == 2000) return true;
    if (uid_arg >= 9000 && uid_arg <= 9999) return true;  // isolated_app
    if (nice != nullptr && ::strstr(nice, "chunqiu") != nullptr) return true;
    if (comm != nullptr && ::strstr(comm, "chunqiu") != nullptr) return true;
    if (cmdline != nullptr && ::strstr(cmdline, "chunqiu") != nullptr) return true;
    return false;
}

void write_all(const char *s, size_t n) {
    size_t off = 0;
    while (off < n) {
        ssize_t w = ::write(g_fd, s + off, n - off);
        if (w <= 0) return;
        off += static_cast<size_t>(w);
    }
}

void ensure_fd() {
    if (g_fd >= 0) return;
    g_fd = ::open(kLogRoot, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    if (g_fd < 0) {
        g_fd = ::open(kLogTmp, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0666);
    }
    if (g_fd >= 0) {
        struct stat st {};
        if (::fstat(g_fd, &st) == 0) g_written = static_cast<long>(st.st_size);
    }
}

void read_first_line(const char *path, char *out, size_t cap) {
    out[0] = '\0';
    int fd = ::open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return;
    ssize_t n = ::read(fd, out, cap - 1);
    ::close(fd);
    if (n <= 0) {
        out[0] = '\0';
        return;
    }
    out[n] = '\0';
    for (ssize_t i = 0; i < n; ++i) {
        if (out[i] == '\n' || out[i] == '\0') {
            out[i] = '\0';
            break;
        }
    }
}

// /proc/self/attr/current 是普通 proc 文件（read），不是符号链接（readlink 会 EINVAL）
void read_selinux_ctx(char *out, size_t cap) {
    out[0] = '\0';
    int fd = ::open("/proc/self/attr/current", O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        snprintf(out, cap, "?");
        return;
    }
    ssize_t n = ::read(fd, out, cap - 1);
    ::close(fd);
    if (n <= 0) {
        snprintf(out, cap, "?");
        return;
    }
    out[n] = '\0';
    char *nl = ::strchr(out, '\n');
    if (nl != nullptr) *nl = '\0';
}

int child_flag(const jboolean *p) { return p == nullptr ? -1 : static_cast<int>(*p); }

void log_stage(const char *stage, int uid_arg, int child_zygote, const char *nice) {
    ensure_fd();
    char ctx[128];
    char comm[64];
    char cmdline[192];
    read_selinux_ctx(ctx, sizeof(ctx));
    read_first_line("/proc/self/comm", comm, sizeof(comm));
    read_first_line("/proc/self/cmdline", cmdline, sizeof(cmdline));
    if (!want(uid_arg, cmdline, nice, comm)) return;

    struct timespec ts {};
    ::clock_gettime(CLOCK_REALTIME, &ts);
    unsigned long long ms = static_cast<unsigned long long>(ts.tv_sec) * 1000ULL +
                            static_cast<unsigned long long>(ts.tv_nsec) / 1000000ULL;

    char line[768];
    int n = snprintf(
        line, sizeof(line),
        "%llu\tseq=%u\tstage=%s\tpid=%d\tppid=%d\tuid=%d\teuid=%d\tuid_arg=%d"
        "\tchild_zygote=%d\tapi=%d\tctx=%s\tnice=%s\tcomm=%s\tcmdline=%s\n",
        ms, ++g_seq, stage, static_cast<int>(::getpid()), static_cast<int>(::getppid()),
        static_cast<int>(::getuid()), static_cast<int>(::geteuid()), uid_arg, child_zygote,
        ZYGISK_API_VERSION, ctx, (nice && nice[0]) ? nice : "-", comm[0] ? comm : "?",
        cmdline[0] ? cmdline : "?");
    if (n <= 0) return;
    if (n >= static_cast<int>(sizeof(line))) n = static_cast<int>(sizeof(line)) - 1;

    if (g_fd >= 0 && g_written < kMaxBytes) {
        write_all(line, static_cast<size_t>(n));
        g_written += n;
    }
    __android_log_print(ANDROID_LOG_INFO, kTag, "%s", line);
}

void close_log() {
    if (g_fd >= 0) {
        ::close(g_fd);
        g_fd = -1;
    }
}

}  // namespace

// dlopen 进进程时立刻记一行：可区分“加载进 zygote64”与“加载进 app 子进程”
__attribute__((constructor)) static void hsu_probe_ctor() { log_stage("ctor", -1, -1, nullptr); }

class HsuProbeModule : public zygisk::ModuleBase {
  public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        api_ = api;
        env_ = env;
        log_stage("onLoad", -1, -1, nullptr);
    }

    void preAppSpecialize(zygisk::AppSpecializeArgs *args) override {
        char nice[160];
        if (args != nullptr) jstr(args->nice_name, nice, sizeof(nice));
        log_stage("preApp", args ? static_cast<int>(args->uid) : -1,
                  args ? child_flag(args->is_child_zygote) : -1, args ? nice : nullptr);
        // 只在 pre 阶段设置；post 回调后本 .so 会被 dlclose，减少目标进程内的痕迹
        if (api_ != nullptr) api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
    }

    void postAppSpecialize(const zygisk::AppSpecializeArgs *args) override {
        char nice[160];
        if (args != nullptr) jstr(args->nice_name, nice, sizeof(nice));
        log_stage("postApp", args ? static_cast<int>(args->uid) : -1,
                  args ? child_flag(args->is_child_zygote) : -1, args ? nice : nullptr);
        close_log();
    }

    void preServerSpecialize(zygisk::ServerSpecializeArgs *args) override {
        log_stage("preServer", args ? static_cast<int>(args->uid) : -1, -1, "system_server");
        if (api_ != nullptr) api_->setOption(zygisk::DLCLOSE_MODULE_LIBRARY);
    }

    void postServerSpecialize(const zygisk::ServerSpecializeArgs *args) override {
        log_stage("postServer", args ? static_cast<int>(args->uid) : -1, -1, "system_server");
        close_log();
    }

  private:
    zygisk::Api *api_ = nullptr;
    JNIEnv *env_ = nullptr;

    // 取 nice_name（进程全名）。JNI 异常一律清掉，绝不影响 zygote
    void jstr(jstring s, char *out, size_t cap) {
        out[0] = '\0';
        if (env_ == nullptr || s == nullptr) return;
        const char *p = env_->GetStringUTFChars(s, nullptr);
        if (p != nullptr) {
            snprintf(out, cap, "%s", p);
            env_->ReleaseStringUTFChars(s, p);
        }
        if (env_->ExceptionCheck()) env_->ExceptionClear();
    }
};

REGISTER_ZYGISK_MODULE(HsuProbeModule)
