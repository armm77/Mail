// SPDX-License-Identifier: BSD-2-Clause
// The program that draws the messages written as a page, with Qt WebEngine. engine.c does the same with WebKitGTK.
//
// A message is written by anybody: here nothing of it is executed, nothing is kept, and nothing is asked for to
// anyone, but the pictures of outside when the person wants them.
//
// Orders, a line each, with tabs between their parts (what may have anything goes in base 64):
//   attach WINDOW                    to draw inside that window of X
//   part NUMBER IDENTIFIER TYPE DATA a picture that comes with the message
//   show NUMBER PICTURES PAGE        the message; PICTURES is 1 to ask for those of outside
//   edit COMMAND                     Copy or SelectAll
// News: ready, plug WINDOW, focus, hover ADDRESS, link ADDRESS.

#include <QtWidgets>
#include <QNetworkProxy>
#include <QQuickWidget>
#include <QtWebEngineCore>
#include <QtWebEngineWidgets>
#include <xcb/xcb.h>
#include <fcntl.h>
#include <sys/resource.h>
#include <unistd.h>

static int out = 1;

static void say(const char *what, const QString &value = {}) {
    QString clean = value;
    QByteArray bytes = (what + ('\t' + clean.remove(QRegularExpression("[\\t\\r\\n]"))) + '\n').toUtf8();
    for (qsizetype done = 0; done < bytes.size();) {
        ssize_t n = write(out, bytes.constData() + done, bytes.size() - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        done += n;
    }
}

struct Part { QByteArray type, data; };
static QHash<QString, Part> parts;
static QByteArray page;
static int number;
static bool pictures;

// Until the person wants pictures for the first time there is no way out. The guard does not see what only connects, and
// that already tells somebody that the message was opened. Mail takes it out of the page too: this is in case it fails.
static void closeWayOut() { QNetworkProxy::setApplicationProxy(QNetworkProxy(QNetworkProxy::HttpProxy, "127.0.0.1", 1)); }

// Whatever the page says of itself, this is the last word.
class Guard : public QWebEngineUrlRequestInterceptor {
    void interceptRequest(QWebEngineUrlRequestInfo &info) override {
        QString scheme = info.requestUrl().scheme();
        bool own = scheme == "message" || scheme == "cid" || scheme == "data";
        bool picture = pictures && scheme == "https" && info.resourceType() == QWebEngineUrlRequestInfo::ResourceTypeImage;
        info.block(!own && !picture);
    }
};

class Letters : public QWebEngineUrlSchemeHandler {
    void requestStarted(QWebEngineUrlRequestJob *job) override {
        QUrl url = job->requestUrl();
        QByteArray type = "text/html", data = page;
        if (url.scheme() == "cid") {
            Part part = parts.value(url.path(QUrl::FullyDecoded));
            type = part.type, data = part.data;
            if (!type.startsWith("image/")) { job->fail(QWebEngineUrlRequestJob::UrlNotFound); return; }
        } else if (url.path() != QString::number(number)) { job->fail(QWebEngineUrlRequestJob::UrlNotFound); return; }
        auto *body = new QBuffer(job);
        body->setData(data);
        body->open(QIODevice::ReadOnly);
        job->reply(type, body);
    }
};

class Page : public QWebEnginePage {
public:
    using QWebEnginePage::QWebEnginePage;
    bool acceptNavigationRequest(const QUrl &url, NavigationType type, bool isMainFrame) override {
        // The message itself, and the places inside it.
        if (isMainFrame && url.scheme() == "message" && url.path() == QString::number(number)) return true;
        if (type == NavigationTypeLinkClicked) say("link", url.toString(QUrl::FullyEncoded));
        return false;
    }
    void javaScriptConsoleMessage(JavaScriptConsoleMessageLevel, const QString &, int, const QString &) override {}
};

class View : public QObject {
public:
    QWebEngineView *view;
    QWidget *plug = nullptr;
    xcb_window_t box = 0;

    void attach(xcb_window_t window) {
        if (plug) return;
        box = window;
        auto *c = qApp->nativeInterface<QNativeInterface::QX11Application>()->connection();
        plug = new QWidget(nullptr, Qt::FramelessWindowHint | Qt::BypassWindowManagerHint);
        auto *all = new QVBoxLayout(plug);
        all->setContentsMargins(0, 0, 0, 0);
        all->addWidget(view);
        // Qt makes the window again when the first page comes, because of how it is drawn; with
        // one of these inside it is of that kind from the start.
        auto *kind = new QQuickWidget(plug);
        kind->resize(1, 1);
        kind->lower();
        auto *g = xcb_get_geometry_reply(c, xcb_get_geometry(c, box), nullptr);
        if (g) { plug->resize(g->width, g->height); free(g); }
        plug->move(-20000, -20000);
        plug->show();
        place();
        view->setFocus();
    }

    void place() {
        if (!plug || !plug->windowHandle()) return;
        plug->windowHandle()->setParent(QWindow::fromWinId(box));
        plug->move(0, 0);
        leaveKeys(plug->winId());
        say("plug", QString::number(plug->winId()));
    }

    // Those that X gives to what is under the mouse: Mail gives them when they are of the message.
    static void leaveKeys(xcb_window_t w) {
        auto *c = qApp->nativeInterface<QNativeInterface::QX11Application>()->connection();
        if (auto *a = xcb_get_window_attributes_reply(c, xcb_get_window_attributes(c, w), nullptr)) {
            uint32_t mask = a->your_event_mask & ~(XCB_EVENT_MASK_KEY_PRESS | XCB_EVENT_MASK_KEY_RELEASE);
            xcb_change_window_attributes(c, w, XCB_CW_EVENT_MASK, &mask);
            free(a);
        }
        if (auto *t = xcb_query_tree_reply(c, xcb_query_tree(c, w), nullptr)) {
            for (int i = 0; i < xcb_query_tree_children_length(t); i++) leaveKeys(xcb_query_tree_children(t)[i]);
            free(t);
        }
        xcb_flush(c);
    }

    bool eventFilter(QObject *object, QEvent *event) override {
        if (event->type() == QEvent::WinIdChange && object == plug) QTimer::singleShot(0, this, [this] { place(); });
        if (event->type() == QEvent::MouseButtonPress && object->isWidgetType()) say("focus");
        // Nothing can be left on a message.
        return event->type() == QEvent::DragEnter || event->type() == QEvent::Drop;
    }
};

int main(int argc, char *argv[]) {
    // With those it starts, so that Mail can end them all.
    setpgid(0, 0);
    // Nothing but the news may go out by there, nor may the processes of Chromium keep it open.
    out = fcntl(1, F_DUPFD_CLOEXEC, 3);
    int in = fcntl(0, F_DUPFD_CLOEXEC, 3), nothing = open("/dev/null", O_RDONLY);
    dup2(2, 1);
    dup2(nothing, 0);
    close(nothing);
    struct rlimit none = { 0, 0 };
    setrlimit(RLIMIT_CORE, &none);
    qputenv("QT_QPA_PLATFORM", "xcb");
    for (const char *name : { "message", "cid" }) {
        QWebEngineUrlScheme scheme(name);
        scheme.setSyntax(QWebEngineUrlScheme::Syntax::Path);
        QWebEngineUrlScheme::registerScheme(scheme);
    }
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);

    closeWayOut();
    bool closed = true;
    // Without a name it is only in memory.
    QWebEngineProfile profile;
    Guard guard;
    Letters letters;
    profile.setUrlRequestInterceptor(&guard);
    profile.installUrlSchemeHandler("message", &letters);
    profile.installUrlSchemeHandler("cid", &letters);
    profile.cookieStore()->setCookieFilter([](const QWebEngineCookieStore::FilterRequest &) { return false; });
    QObject::connect(&profile, &QWebEngineProfile::downloadRequested, [](QWebEngineDownloadRequest *d) { d->cancel(); });
    auto *settings = profile.settings();
    using S = QWebEngineSettings;
    for (auto what : { S::JavascriptEnabled, S::JavascriptCanOpenWindows, S::JavascriptCanAccessClipboard, S::LocalStorageEnabled,
                       S::PluginsEnabled, S::PdfViewerEnabled, S::WebGLEnabled, S::HyperlinkAuditingEnabled, S::DnsPrefetchEnabled,
                       S::LocalContentCanAccessRemoteUrls, S::LocalContentCanAccessFileUrls, S::AutoLoadIconsForPage, S::FullScreenSupportEnabled })
        settings->setAttribute(what, false);
    settings->setFontFamily(S::StandardFont, "Helvetica");
    settings->setFontSize(S::DefaultFontSize, 14);

    View all;
    all.view = new QWebEngineView;
    auto *web = new Page(&profile, all.view);
    all.view->setPage(web);
    all.view->setContextMenuPolicy(Qt::PreventContextMenu);
    app.installEventFilter(&all);
    QObject::connect(web, &QWebEnginePage::linkHovered, [](const QString &url) { say("hover", url); });
    QObject::connect(web, &QWebEnginePage::newWindowRequested, [](QWebEngineNewWindowRequest &r) {
        if (r.isUserInitiated()) say("link", r.requestedUrl().toString(QUrl::FullyEncoded));
    });

    QByteArray pending;
    QSocketNotifier news(in, QSocketNotifier::Read);
    QObject::connect(&news, &QSocketNotifier::activated, [&] {
        static char bytes[65536];
        ssize_t n = read(in, bytes, sizeof bytes);
        if (n < 0 && (errno == EINTR || errno == EAGAIN)) return;
        // Mail is gone. quit() would ask the windows, and they may refuse.
        if (n <= 0) { news.setEnabled(false); alarm(5); app.exit(0); return; }
        qsizetype from = pending.size();
        pending.append(bytes, n);
        for (qsizetype end; (end = pending.indexOf('\n', from)) >= 0; from = 0) {
            QList<QByteArray> part = pending.first(end).split('\t');
            pending.remove(0, end + 1);
            QByteArray order = part[0];
            if (order == "attach" && part.size() > 1) all.attach(part[1].toULong());
            else if (order == "part" && part.size() > 4) {
                if (part[1].toInt() != number) parts.clear(), number = part[1].toInt();
                parts[QString::fromUtf8(QByteArray::fromBase64(part[2]))] = { part[3], QByteArray::fromBase64(part[4]) };
            } else if (order == "show" && part.size() > 3) {
                if (part[1].toInt() != number) parts.clear(), number = part[1].toInt();
                pictures = part[2] == "1";
                page = QByteArray::fromBase64(part[3]);
                web->load(QUrl("message:" + QString::number(number)));
                // Chromium knows that it is open when it has already failed once.
                if (pictures && closed) {
                    closed = false;
                    QNetworkProxy::setApplicationProxy(QNetworkProxy(QNetworkProxy::DefaultProxy));
                    for (int wait : { 300, 1200 }) QTimer::singleShot(wait, web, [web, shown = number] { if (shown == number) web->triggerAction(QWebEnginePage::Reload); });
                }
            } else if (order == "edit" && part.size() > 1)
                web->triggerAction(part[1] == "Copy" ? QWebEnginePage::Copy : QWebEnginePage::SelectAll);
        }
    });
    say("ready");
    app.exec();
    if (all.plug) delete all.plug;
    else delete all.view;
    return 0;
}
