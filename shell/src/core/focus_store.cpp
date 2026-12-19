#include "core/focus_store.hpp"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>

FocusStore::FocusStore(QObject* parent) : QObject(parent) {
    path_ = QDir::homePath() + QStringLiteral("/.local/share/refraction/focus.json");
    load();
}

void FocusStore::load() {
    tasks_.clear();
    QFile f(path_);
    if (f.open(QIODevice::ReadOnly)) {
        const auto doc = QJsonDocument::fromJson(f.readAll());
        QJsonArray arr;
        if (doc.isArray()) arr = doc.array();
        else if (doc.isObject() && doc.object().value("tasks").isArray()) arr = doc.object().value("tasks").toArray();

        for (const auto& item : arr) {
            if (item.isObject()) {
                const auto o = item.toObject();
                const QString txt = o.value("text").toString().trimmed();
                if (!txt.isEmpty()) {
                    tasks_.push_back(QVariantMap{{"text", txt}, {"done", o.value("done").toBool(false)}});
                }
            } else if (item.isString()) {
                const QString txt = item.toString().trimmed();
                if (!txt.isEmpty()) {
                    tasks_.push_back(QVariantMap{{"text", txt}, {"done", false}});
                }
            }
        }
    }

    if (tasks_.isEmpty() && !QFileInfo::exists(path_)) {
        tasks_ = {
            QVariantMap{{"text", "Physics — Electrostatics PYQs"}, {"done", false}},
            QVariantMap{{"text", "Biology — NCERT Revision"}, {"done", false}},
            QVariantMap{{"text", "Chemistry — Organic Mechanisms"}, {"done", false}}
        };
        save();
    }
    emit tasksChanged();
}

void FocusStore::save() {
    QDir().mkpath(QFileInfo(path_).absolutePath());
    QJsonArray arr;
    for (const QVariant& item : tasks_) {
        const auto m = item.toMap();
        arr.push_back(QJsonObject{
            {"text", m.value("text").toString()},
            {"done", m.value("done").toBool()}
        });
    }
    QSaveFile out(path_);
    if (out.open(QIODevice::WriteOnly)) {
        out.write(QJsonDocument(arr).toJson(QJsonDocument::Indented));
        out.commit();
    }
}

void FocusStore::toggleTask(int index) {
    if (index < 0 || index >= tasks_.size()) return;
    QVariantMap m = tasks_[index].toMap();
    m["done"] = !m.value("done").toBool();
    tasks_[index] = m;
    save();
    emit tasksChanged();
}

void FocusStore::addTask(const QString& text) {
    const QString cleaned = text.trimmed();
    if (cleaned.isEmpty()) return;
    tasks_.push_back(QVariantMap{{"text", cleaned}, {"done", false}});
    save();
    emit tasksChanged();
}

void FocusStore::editTask(int index, const QString& text) {
    if (index < 0 || index >= tasks_.size()) return;
    const QString cleaned = text.trimmed();
    if (cleaned.isEmpty()) {
        removeTask(index);
        return;
    }
    QVariantMap m = tasks_[index].toMap();
    m["text"] = cleaned;
    tasks_[index] = m;
    save();
    emit tasksChanged();
}

void FocusStore::removeTask(int index) {
    if (index < 0 || index >= tasks_.size()) return;
    tasks_.removeAt(index);
    save();
    emit tasksChanged();
}
