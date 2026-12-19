#include "core/sysmon_backend.hpp"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>
#include <QVariantMap>
#include <algorithm>
#include <cmath>
#include <csignal>
#include <unistd.h>
#include <vector>

SystemMonitorBackend::SystemMonitorBackend(QObject* parent) : QObject(parent) {
    timer_.setInterval(1200);
    connect(&timer_, &QTimer::timeout, this, &SystemMonitorBackend::refreshNow);
}

void SystemMonitorBackend::setActive(bool on) {
    if (active_ == on) return;
    active_ = on;
    emit activeChanged();
    if (active_) {
        refreshNow();
        timer_.start();
    } else {
        timer_.stop();
        prevProcTicks_.clear();
    }
}

void SystemMonitorBackend::setSortByCpu(bool byCpu) {
    if (sortByCpu_ == byCpu) return;
    sortByCpu_ = byCpu;
    if (active_) refreshNow();
}

void SystemMonitorBackend::refreshNow() {
    sampleCpu();
    sampleMemoryAndSwap();
    sampleDisk();
    sampleProcesses();
    emit updated();
}

void SystemMonitorBackend::sampleCpu() {
    QFile f(QStringLiteral("/proc/stat"));
    if (!f.open(QIODevice::ReadOnly)) return;
    const QList<QByteArray> lines = f.readAll().split('\n');
    if (lines.isEmpty()) return;
    const QList<QByteArray> parts = lines.first().simplified().split(' ');
    if (parts.size() < 5 || parts[0] != "cpu") return;

    uint64_t total = 0;
    for (int i = 1; i < parts.size(); ++i) total += parts[i].toULongLong();
    uint64_t idle = parts[4].toULongLong();
    if (parts.size() > 5) idle += parts[5].toULongLong();

    if (prevCpuTotal_ > 0 && total > prevCpuTotal_) {
        const uint64_t dt = total - prevCpuTotal_;
        const uint64_t di = (idle >= prevCpuIdle_) ? (idle - prevCpuIdle_) : 0;
        lastCpuDelta_ = std::max<uint64_t>(1, dt);
        cpuPercent_ = std::clamp(static_cast<int>(std::lround(100.0 * static_cast<double>(dt - di) / static_cast<double>(dt))), 0, 100);
    }
    prevCpuTotal_ = total;
    prevCpuIdle_ = idle;
}

void SystemMonitorBackend::sampleMemoryAndSwap() {
    uint64_t memTotalKb = 0;
    uint64_t memAvailKb = 0;
    QFile f(QStringLiteral("/proc/meminfo"));
    if (f.open(QIODevice::ReadOnly)) {
        const QList<QByteArray> lines = f.readAll().split('\n');
        for (const QByteArray& line : lines) {
            if (line.startsWith("MemTotal:")) {
                const auto p = line.simplified().split(' ');
                if (p.size() >= 2) memTotalKb = p[1].toULongLong();
            } else if (line.startsWith("MemAvailable:")) {
                const auto p = line.simplified().split(' ');
                if (p.size() >= 2) memAvailKb = p[1].toULongLong();
            }
            if (memTotalKb > 0 && memAvailKb > 0) break;
        }
    }

    if (memTotalKb > 0) {
        const uint64_t usedKb = (memTotalKb > memAvailKb) ? (memTotalKb - memAvailKb) : 0;
        ramTotalMb_ = static_cast<int>(memTotalKb / 1024ULL);
        ramUsedMb_ = static_cast<int>(usedKb / 1024ULL);
        ramPercent_ = std::clamp(static_cast<int>(std::lround(100.0 * static_cast<double>(usedKb) / static_cast<double>(memTotalKb))), 0, 100);
    }

    uint64_t swTotalKb = 0;
    uint64_t swUsedKb = 0;
    QFile sf(QStringLiteral("/proc/swaps"));
    if (sf.open(QIODevice::ReadOnly)) {
        const QList<QByteArray> lines = sf.readAll().split('\n');
        for (int i = 1; i < lines.size(); ++i) {
            const auto p = lines[i].simplified().split(' ');
            if (p.size() >= 4) {
                swTotalKb += p[2].toULongLong();
                swUsedKb += p[3].toULongLong();
            }
        }
    }
    zramTotalMb_ = static_cast<int>(swTotalKb / 1024ULL);
    zramUsedMb_ = static_cast<int>(swUsedKb / 1024ULL);
}

void SystemMonitorBackend::sampleDisk() {
    QFile f(QStringLiteral("/proc/diskstats"));
    if (!f.open(QIODevice::ReadOnly)) return;

    static const QRegularExpression wholeDisk(QStringLiteral("^(sd[a-z]|nvme[0-9]+n[0-9]+|vd[a-z])$"));
    uint64_t totalSectors = 0;
    const QList<QByteArray> lines = f.readAll().split('\n');
    for (const QByteArray& line : lines) {
        const auto p = line.simplified().split(' ');
        if (p.size() < 10) continue;
        if (wholeDisk.match(QString::fromLatin1(p[2])).hasMatch()) {
            totalSectors += p[5].toULongLong() + p[9].toULongLong();
        }
    }
    if (prevDiskSectors_ > 0 && totalSectors >= prevDiskSectors_) {
        const double bytes = static_cast<double>(totalSectors - prevDiskSectors_) * 512.0;
        diskMbPerSec_ = std::round((bytes / (1024.0 * 1024.0 * 1.2)) * 10.0) / 10.0;
    } else {
        diskMbPerSec_ = 0.0;
    }
    prevDiskSectors_ = totalSectors;
}

void SystemMonitorBackend::sampleProcesses() {
    struct ProcRow {
        int pid = 0;
        QString name;
        int rssMb = 0;
        double cpuPct = 0.0;
        bool isSelf = false;
    };

    const long pageSize = std::max<long>(4096, ::sysconf(_SC_PAGESIZE));
    const int myPid = static_cast<int>(::getpid());
    const unsigned int myUid = static_cast<unsigned int>(::getuid());

    QDir procDir(QStringLiteral("/proc"));
    const auto entries = procDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot);

    std::vector<ProcRow> rows;
    rows.reserve(96);
    QHash<int, uint64_t> nextTicks;

    for (const QString& d : entries) {
        bool ok = false;
        const int pid = d.toInt(&ok);
        if (!ok || pid <= 1) continue;

        QFileInfo fi(QString("/proc/%1").arg(pid));
        if (fi.ownerId() != myUid) continue;

        QFile statFile(QString("/proc/%1/stat").arg(pid));
        if (!statFile.open(QIODevice::ReadOnly)) continue;
        const QByteArray statRaw = statFile.readAll();
        const qsizetype lpar = statRaw.indexOf('(');
        const qsizetype rpar = statRaw.lastIndexOf(')');
        if (lpar < 0 || rpar <= lpar) continue;

        const QString comm = QString::fromUtf8(statRaw.mid(lpar + 1, rpar - lpar - 1));
        const QList<QByteArray> fields = statRaw.mid(rpar + 2).simplified().split(' ');
        if (fields.size() < 22) continue;

        const uint64_t ticks = fields[11].toULongLong() + fields[12].toULongLong();
        const uint64_t rssPages = fields[21].toULongLong();
        const int rssMb = static_cast<int>((rssPages * static_cast<uint64_t>(pageSize)) / (1024ULL * 1024ULL));

        double cpuPct = 0.0;
        if (prevProcTicks_.contains(pid) && ticks >= prevProcTicks_.value(pid)) {
            const uint64_t dt = ticks - prevProcTicks_.value(pid);
            cpuPct = std::clamp(100.0 * static_cast<double>(dt) / static_cast<double>(lastCpuDelta_), 0.0, 100.0);
        }
        nextTicks.insert(pid, ticks);

        if (rssMb < 4 && cpuPct < 0.5) continue;
        rows.push_back(ProcRow{pid, comm, rssMb, std::round(cpuPct * 10.0) / 10.0, pid == myPid});
    }

    prevProcTicks_ = std::move(nextTicks);

    std::sort(rows.begin(), rows.end(), [this](const ProcRow& a, const ProcRow& b) {
        if (sortByCpu_) {
            if (a.cpuPct != b.cpuPct) return a.cpuPct > b.cpuPct;
            return a.rssMb > b.rssMb;
        }
        if (a.rssMb != b.rssMb) return a.rssMb > b.rssMb;
        return a.cpuPct > b.cpuPct;
    });

    QVariantList out;
    const size_t limit = std::min<size_t>(rows.size(), 28);
    out.reserve(static_cast<qsizetype>(limit));
    for (size_t i = 0; i < limit; ++i) {
        const auto& r = rows[i];
        out.push_back(QVariantMap{
            {"pid", r.pid},
            {"name", r.name},
            {"rssMb", r.rssMb},
            {"cpuPct", r.cpuPct},
            {"canKill", !r.isSelf && r.name != QStringLiteral("wayfire")}
        });
    }
    processes_ = std::move(out);
}

void SystemMonitorBackend::endProcess(int pid) {
    if (pid <= 1 || pid == static_cast<int>(::getpid())) return;
    ::kill(static_cast<pid_t>(pid), SIGTERM);
    QTimer::singleShot(300, this, &SystemMonitorBackend::refreshNow);
}

void SystemMonitorBackend::killProcess(int pid) {
    if (pid <= 1 || pid == static_cast<int>(::getpid())) return;
    ::kill(static_cast<pid_t>(pid), SIGKILL);
    QTimer::singleShot(250, this, &SystemMonitorBackend::refreshNow);
}
