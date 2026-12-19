#include <chrono>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <string>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

namespace {
bool sendAll(int fd, const char* data, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = ::write(fd, data + sent, len - sent);
        if (n <= 0) return false;
        sent += static_cast<size_t>(n);
    }
    return true;
}
} // namespace

int main(int argc, char* argv[]) {
    if (argc < 2) return 1;

    std::string msg;
    if (std::strcmp(argv[1], "clip-stdin") == 0) {
        static constexpr char kHex[] = "0123456789abcdef";
        char buf[8192];
        size_t total = 0;
        while (total < sizeof(buf)) {
            ssize_t n = ::read(STDIN_FILENO, buf + total, sizeof(buf) - total);
            if (n <= 0) break;
            total += static_cast<size_t>(n);
        }
        if (total == 0) return 0;
        msg.reserve(total * 2 + 12);
        msg.append("clip-hex ");
        for (size_t i = 0; i < total; ++i) {
            unsigned char b = static_cast<unsigned char>(buf[i]);
            msg.push_back(kHex[b >> 4]);
            msg.push_back(kHex[b & 0x0F]);
        }
        msg.push_back('\n');
    } else if (std::strcmp(argv[1], "clip-img-stdin") == 0) {
        const std::string dir = "/dev/shm/refraction-clip-" + std::to_string(::getuid());
        ::mkdir(dir.c_str(), 0700);
        const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        const std::string imgPath = dir + "/img_" + std::to_string(ms) + "_" + std::to_string(::getpid()) + ".png";

        int outFd = ::open(imgPath.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600);
        if (outFd < 0) return 0;

        char buf[16384];
        size_t total = 0;
        constexpr size_t kMaxBytes = 16ULL * 1024ULL * 1024ULL;
        while (total < kMaxBytes) {
            ssize_t n = ::read(STDIN_FILENO, buf, sizeof(buf));
            if (n <= 0) break;
            if (!sendAll(outFd, buf, static_cast<size_t>(n))) break;
            total += static_cast<size_t>(n);
        }
        ::close(outFd);

        if (total < 16) {
            ::unlink(imgPath.c_str());
            return 0;
        }
        msg = "clip-img " + imgPath + "\n";
    } else {
        for (int i = 1; i < argc; ++i) {
            if (i > 1) msg.push_back(' ');
            msg.append(argv[i]);
        }
        msg.push_back('\n');
    }

    const char* runDir = std::getenv("XDG_RUNTIME_DIR");
    std::string path = std::string(runDir ? runDir : "/tmp") + "/refraction-shell.sock";

    int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 1;

    sockaddr_un addr{};
    addr.sun_family = AF_UNIX;
    std::strncpy(addr.sun_path, path.c_str(), sizeof(addr.sun_path) - 1);

    if (::connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == 0) {
        sendAll(fd, msg.data(), msg.size());
    }
    ::close(fd);
    return 0;
}
