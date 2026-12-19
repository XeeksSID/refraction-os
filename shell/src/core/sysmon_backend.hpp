#pragma once
#include <QHash>
#include <QObject>
#include <QTimer>
#include <QVariantList>
#include <cstdint>

class SystemMonitorBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(int cpuPercent READ cpuPercent NOTIFY updated)
    Q_PROPERTY(int ramUsedMb READ ramUsedMb NOTIFY updated)
    Q_PROPERTY(int ramTotalMb READ ramTotalMb NOTIFY updated)
    Q_PROPERTY(int ramPercent READ ramPercent NOTIFY updated)
    Q_PROPERTY(int zramUsedMb READ zramUsedMb NOTIFY updated)
    Q_PROPERTY(int zramTotalMb READ zramTotalMb NOTIFY updated)
    Q_PROPERTY(double diskMbPerSec READ diskMbPerSec NOTIFY updated)
    Q_PROPERTY(bool sortByCpu READ sortByCpu WRITE setSortByCpu NOTIFY updated)
    Q_PROPERTY(QVariantList processes READ processes NOTIFY updated)

public:
    explicit SystemMonitorBackend(QObject* parent = nullptr);

    bool active() const { return active_; }
    void setActive(bool on);

    int cpuPercent() const { return cpuPercent_; }
    int ramUsedMb() const { return ramUsedMb_; }
    int ramTotalMb() const { return ramTotalMb_; }
    int ramPercent() const { return ramPercent_; }
    int zramUsedMb() const { return zramUsedMb_; }
    int zramTotalMb() const { return zramTotalMb_; }
    double diskMbPerSec() const { return diskMbPerSec_; }
    bool sortByCpu() const { return sortByCpu_; }
    void setSortByCpu(bool byCpu);
    QVariantList processes() const { return processes_; }

    Q_INVOKABLE void refreshNow();
    Q_INVOKABLE void endProcess(int pid);
    Q_INVOKABLE void killProcess(int pid);

signals:
    void activeChanged();
    void updated();

private:
    void sampleCpu();
    void sampleMemoryAndSwap();
    void sampleDisk();
    void sampleProcesses();

    QTimer timer_;
    bool active_ = false;
    bool sortByCpu_ = false;

    uint64_t prevCpuTotal_ = 0;
    uint64_t prevCpuIdle_ = 0;
    uint64_t lastCpuDelta_ = 1;
    uint64_t prevDiskSectors_ = 0;
    QHash<int, uint64_t> prevProcTicks_;

    int cpuPercent_ = 0;
    int ramUsedMb_ = 0;
    int ramTotalMb_ = 0;
    int ramPercent_ = 0;
    int zramUsedMb_ = 0;
    int zramTotalMb_ = 0;
    double diskMbPerSec_ = 0.0;
    QVariantList processes_;
};
