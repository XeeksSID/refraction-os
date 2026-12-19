#include <chrono>
#include <cstdint>
#include <fcntl.h>
#include <fstream>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace {
constexpr int kIoprioWhoProcess = 1;
constexpr int kIoprioClassIdle = 3;
constexpr uint64_t kMaxWarmBytes = 420ULL * 1024ULL * 1024ULL;
constexpr uint64_t kMinAvailMb = 1800ULL;

uint64_t availRamMb() {
    std::ifstream f("/proc/meminfo");
    std::string key;
    uint64_t val = 0;
    while (f >> key >> val) {
        if (key == "MemAvailable:") return val / 1024ULL;
        std::string rest;
        std::getline(f, rest);
    }
    return 0;
}

uint64_t readSdaSectors() {
    std::ifstream f("/proc/diskstats");
    std::string line;
    while (std::getline(f, line)) {
        std::istringstream iss(line);
        uint64_t maj, min, rComp, rMerg, rSect, rMs, wComp, wMerg, wSect;
        std::string dev;
        if (iss >> maj >> min >> dev >> rComp >> rMerg >> rSect >> rMs >> wComp >> wMerg >> wSect) {
            if (dev == "sda") return rSect + wSect;
        }
    }
    return 0;
}

bool waitDiskIdle(int requiredSec, int maxWaitSec) {
    int streak = 0;
    uint64_t prev = readSdaSectors();
    for (int elapsed = 0; elapsed < maxWaitSec; elapsed += 2) {
        std::this_thread::sleep_for(std::chrono::seconds(2));
        uint64_t cur = readSdaSectors();
        if ((cur >= prev ? cur - prev : 0) < 32) {
            streak += 2;
            if (streak >= requiredSec) return true;
        } else {
            streak = 0;
        }
        prev = cur;
    }
    return false;
}
} // namespace

int main() {
    ::nice(19);
    ::syscall(SYS_ioprio_set, kIoprioWhoProcess, 0, (kIoprioClassIdle << 13) | 7);

    std::this_thread::sleep_for(std::chrono::seconds(12));
    if (!waitDiskIdle(8, 180) || availRamMb() < kMinAvailMb) return 0;

    const std::vector<std::string> targets = {
        "/usr/bin/refraction-shell",
        "/usr/bin/thunar",
        "/usr/bin/sumatrapdf",
        "/opt/microsoft/msedge/msedge",
        "/opt/microsoft/msedge/resources.pak",
        "/opt/microsoft/msedge/icudtl.dat",
        "/opt/brave.com/brave/brave",
        "/opt/brave.com/brave/resources.pak"
    };

    uint64_t budget = kMaxWarmBytes;
    for (const auto& p : targets) {
        if (budget == 0 || availRamMb() < (kMinAvailMb - 256)) break;
        struct stat st{};
        if (::stat(p.c_str(), &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) continue;
        uint64_t sz = static_cast<uint64_t>(st.st_size);
        if (sz > budget) continue;

        int fd = ::open(p.c_str(), O_RDONLY);
        if (fd < 0) continue;

        const uint64_t step = 2ULL * 1024ULL * 1024ULL;
        for (uint64_t off = 0; off < sz; off += step) {
            uint64_t before = readSdaSectors();
            uint64_t chunk = (off + step <= sz) ? step : (sz - off);
            ::posix_fadvise(fd, static_cast<off_t>(off), static_cast<off_t>(chunk), POSIX_FADV_WILLNEED);
            std::this_thread::sleep_for(std::chrono::milliseconds(25));
            uint64_t after = readSdaSectors();
            if (after > before + 6144) {
                std::this_thread::sleep_for(std::chrono::milliseconds(1200));
            }
        }
        ::close(fd);
        budget -= sz;
    }
    return 0;
}
