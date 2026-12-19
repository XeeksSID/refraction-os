#include <cstdlib>
#include <cstring>
#include <string>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

int main(int argc, char* argv[]) {
    if (argc < 2) return 1;
    std::string msg;
    for (int i = 1; i < argc; ++i) {
        if (i > 1) msg.push_back(' ');
        msg.append(argv[i]);
    }
    msg.push_back('\n');

    const char* runDir = std::getenv("XDG_RUNTIME_DIR");
    std::string path = std::string(runDir ? runDir : "/tmp") + "/refraction-shell.sock";

    int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 1;

    sockaddr_un addr{};
    addr.sun_family = AF_UNIX;
    std::strncpy(addr.sun_path, path.c_str(), sizeof(addr.sun_path) - 1);

    if (::connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == 0) {
        ssize_t ignored = ::write(fd, msg.data(), msg.size());
        (void)ignored;
    }
    ::close(fd);
    return 0;
}
