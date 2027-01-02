// SPDX-License-Identifier: BSD-2-Clause
// The program that draws the messages written as a page, with WebKitGTK. The orders and the news are those of
// engine-qt.cpp, where they are explained.

#define _GNU_SOURCE
#include <gtk/gtk.h>
#include <gtk/gtkx.h>
#include <glib-unix.h>
#include <webkit2/webkit2.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

typedef struct { char *type; GBytes *data; } Part;

static int out = 1, number;
static WebKitWebView *view;
static WebKitWebContext *context;
static GtkWidget *plug;
static GHashTable *parts;
static GBytes *page;

static void say(const char *what, const char *value) {
    char *clean = g_strdup(value ? value : ""), *line;
    g_strdelimit(clean, "\t\r\n", ' ');
    line = g_strdup_printf("%s\t%s\n", what, clean);
    for (size_t done = 0, all = strlen(line); done < all;) {
        ssize_t n = write(out, line + done, all - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        done += n;
    }
    g_free(line);
    g_free(clean);
}

static void free_part(gpointer data) {
    Part *part = data;
    g_free(part->type);
    g_bytes_unref(part->data);
    g_free(part);
}

static void answer(WebKitURISchemeRequest *request, GBytes *data, const char *type) {
    if (!data) {
        GError *error = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_NOT_FOUND, "It is not in the message");
        webkit_uri_scheme_request_finish_error(request, error);
        g_error_free(error);
        return;
    }
    GInputStream *stream = g_memory_input_stream_new_from_bytes(data);
    webkit_uri_scheme_request_finish(request, stream, g_bytes_get_size(data), type);
    g_object_unref(stream);
}

static gboolean is_page(const char *address) {
    char own[32];
    int n = g_snprintf(own, sizeof own, "message:%d", number);
    return address && !strncmp(address, own, n) && (!address[n] || address[n] == '#');
}

static void asked_page(WebKitURISchemeRequest *request, gpointer data) {
    answer(request, is_page(webkit_uri_scheme_request_get_uri(request)) ? page : NULL, "text/html");
}

static void asked_part(WebKitURISchemeRequest *request, gpointer data) {
    char *name = g_uri_unescape_string(webkit_uri_scheme_request_get_uri(request) + strlen("cid:"), NULL);
    Part *part = name ? g_hash_table_lookup(parts, name) : NULL;
    gboolean good = part && g_str_has_prefix(part->type, "image/");
    answer(request, good ? part->data : NULL, good ? part->type : NULL);
    g_free(name);
}

static gboolean decide(WebKitWebView *v, WebKitPolicyDecision *decision, WebKitPolicyDecisionType type, gpointer data) {
    if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
        if (webkit_response_policy_decision_is_mime_type_supported(WEBKIT_RESPONSE_POLICY_DECISION(decision))) return FALSE;
        webkit_policy_decision_ignore(decision);
        return TRUE;
    }
    WebKitNavigationAction *action = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    const char *address = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
    // The message itself, and the places inside it.
    if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && is_page(address)) return FALSE;
    if (webkit_navigation_action_get_navigation_type(action) == WEBKIT_NAVIGATION_TYPE_LINK_CLICKED) say("link", address);
    webkit_policy_decision_ignore(decision);
    return TRUE;
}

static void under_mouse(WebKitWebView *v, WebKitHitTestResult *hit, guint modifiers, gpointer data) {
    static char *last;
    const char *now = webkit_hit_test_result_context_is_link(hit) ? webkit_hit_test_result_get_link_uri(hit) : "";
    if (!g_strcmp0(now, last)) return;
    g_free(last);
    last = g_strdup(now);
    say("hover", now);
}

static gboolean pressed(GtkWidget *w, GdkEvent *event, gpointer data) { say("focus", ""); return FALSE; }
static gboolean refuse_menu(void) { return TRUE; }
static gboolean refuse_permission(WebKitWebView *v, WebKitPermissionRequest *request, gpointer data) {
    webkit_permission_request_deny(request);
    return TRUE;
}
static void refuse_download(WebKitWebContext *c, WebKitDownload *download, gpointer data) { webkit_download_cancel(download); }

// Whatever the page says of itself, without the permission of the person there is no way out.
static void allow_pictures(gboolean allow) {
    WebKitWebsiteDataManager *data = webkit_web_context_get_website_data_manager(context);
    WebKitNetworkProxySettings *nowhere = webkit_network_proxy_settings_new("http://127.0.0.1:1", NULL);
    webkit_website_data_manager_set_network_proxy_settings(data, allow ? WEBKIT_NETWORK_PROXY_MODE_DEFAULT : WEBKIT_NETWORK_PROXY_MODE_CUSTOM,
                                                           allow ? NULL : nowhere);
    webkit_network_proxy_settings_free(nowhere);
}

// X gives the keys to the window under the mouse: Mail gives them when they are of the message.
static void leave_keys(GdkWindow *window) {
    if (!window) return;
    gdk_window_set_events(window, gdk_window_get_events(window) & ~(GDK_KEY_PRESS_MASK | GDK_KEY_RELEASE_MASK));
    GList *children = gdk_window_get_children(window);
    for (GList *l = children; l; l = l->next) leave_keys(l->data);
    g_list_free(children);
}

static void attach(Window box) {
    if (plug) return;
    plug = gtk_plug_new(box);
    Window root;
    int x, y;
    unsigned width = 0, height = 0, border, depth;
    if (XGetGeometry(gdk_x11_get_default_xdisplay(), box, &root, &x, &y, &width, &height, &border, &depth) && width > 1 && height > 1)
        gtk_window_set_default_size(GTK_WINDOW(plug), width, height);
    gtk_container_add(GTK_CONTAINER(plug), GTK_WIDGET(view));
    gtk_widget_show_all(plug);
    gtk_widget_grab_focus(GTK_WIDGET(view));
    leave_keys(gtk_widget_get_window(plug));
    char name[32];
    g_snprintf(name, sizeof name, "%lu", (unsigned long)gtk_plug_get_id(GTK_PLUG(plug)));
    say("plug", name);
}

static GBytes *decoded(const char *text) {
    gsize size = 0;
    guchar *data = g_base64_decode(text, &size);
    return g_bytes_new_take(data, size);
}

static void of_message(int n) {
    if (n == number) return;
    number = n;
    g_hash_table_remove_all(parts);
}

static void obey(char **part) {
    guint count = g_strv_length(part);
    if (count < 2) return;
    if (!strcmp(part[0], "attach")) attach(strtoul(part[1], NULL, 10));
    else if (!strcmp(part[0], "part") && count > 4) {
        of_message(atoi(part[1]));
        Part *p = g_new0(Part, 1);
        p->type = g_strdup(part[3]);
        p->data = decoded(part[4]);
        GBytes *raw = decoded(part[2]);
        gsize size;
        const char *bytes = g_bytes_get_data(raw, &size);
        g_hash_table_insert(parts, g_strndup(bytes ? bytes : "", size), p);
        g_bytes_unref(raw);
    } else if (!strcmp(part[0], "show") && count > 3) {
        of_message(atoi(part[1]));
        allow_pictures(!strcmp(part[2], "1"));
        g_clear_pointer(&page, g_bytes_unref);
        page = decoded(part[3]);
        char address[32];
        g_snprintf(address, sizeof address, "message:%d", number);
        webkit_web_view_load_uri(view, address);
    } else if (!strcmp(part[0], "edit"))
        webkit_web_view_execute_editing_command(view, !strcmp(part[1], "Copy") ? WEBKIT_EDITING_COMMAND_COPY : WEBKIT_EDITING_COMMAND_SELECT_ALL);
}

static gboolean orders(int in, GIOCondition condition, gpointer data) {
    static GString *pending;
    static char bytes[65536];
    if (!pending) pending = g_string_new(NULL);
    ssize_t n = read(in, bytes, sizeof bytes);
    if (n < 0 && (errno == EINTR || errno == EAGAIN)) return TRUE;
    // Mail is gone.
    if (n <= 0) { alarm(5); gtk_main_quit(); return FALSE; }
    gsize from = pending->len;
    g_string_append_len(pending, bytes, n);
    for (char *end; (end = memchr(pending->str + from, '\n', pending->len - from)); from = 0) {
        *end = 0;
        char **part = g_strsplit(pending->str, "\t", -1);
        g_string_erase(pending, 0, end - pending->str + 1);
        obey(part);
        g_strfreev(part);
    }
    return TRUE;
}

// What reads the page is shut in: whatever is wrong in WebKit, it sees neither the network nor the files of the person.
// Where the system does not let anybody do it, WebKit would end instead of drawing, so it is tried before.
static void shut_in(void) {
#ifdef __linux__
    char *try[] = { "bwrap", "--unshare-all", "--die-with-parent", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc", "true", NULL };
    int status = 0;
    if (g_spawn_sync(NULL, try, NULL, G_SPAWN_SEARCH_PATH | G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL, NULL, NULL, NULL, NULL, &status, NULL)
        && g_spawn_check_wait_status(status, NULL)) {
        webkit_web_context_set_sandbox_enabled(context, TRUE);
        // Nor the screen and the keys: this program, that has X open already, is the one that shows what it draws.
        g_unsetenv("DISPLAY");
        g_setenv("XAUTHORITY", "/dev/null", TRUE);
    } else g_printerr("MailEngine: this system does not let bubblewrap work, and the messages are drawn without shutting them in.\n");
#endif
}

// The window of the message is inside one of Mail, and goes away with it at any time.
static XErrorHandler gdkErrors;
static int x_error(Display *display, XErrorEvent *error) {
    if (error->error_code == BadWindow || error->error_code == BadDrawable) return 0;
    return gdkErrors(display, error);
}

int main(int argc, char *argv[]) {
    // With those it starts, so that Mail can end them all.
    setpgid(0, 0);
    // Nothing but the news may go out by there, nor may the processes of WebKit keep it open.
    out = fcntl(1, F_DUPFD_CLOEXEC, 3);
    int in = fcntl(0, F_DUPFD_CLOEXEC, 3), nothing = open("/dev/null", O_RDONLY);
    dup2(2, 1);
    dup2(nothing, 0);
    close(nothing);
    setrlimit(RLIMIT_CORE, &(struct rlimit){ 0, 0 });
    g_setenv("NO_AT_BRIDGE", "1", TRUE);
    // A message has nothing to say to the other programs; and WebKit, shut in, waits for them for ever.
    g_unsetenv("DBUS_SESSION_BUS_ADDRESS");
    gdk_set_allowed_backends("x11");
    gtk_init(&argc, &argv);
    gdkErrors = XSetErrorHandler(x_error);
    parts = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, free_part);

    // Only in memory.
    context = webkit_web_context_new_ephemeral();
    shut_in();
    webkit_web_context_set_cache_model(context, WEBKIT_CACHE_MODEL_DOCUMENT_VIEWER);
    webkit_cookie_manager_set_accept_policy(webkit_web_context_get_cookie_manager(context), WEBKIT_COOKIE_POLICY_ACCEPT_NEVER);
    webkit_web_context_register_uri_scheme(context, "message", asked_page, NULL, NULL);
    webkit_web_context_register_uri_scheme(context, "cid", asked_part, NULL, NULL);
    g_signal_connect(context, "download-started", G_CALLBACK(refuse_download), NULL);
    allow_pictures(FALSE);
    WebKitSettings *settings = webkit_settings_new_with_settings(
        "enable-javascript", FALSE, "enable-javascript-markup", FALSE, "enable-html5-database", FALSE, "enable-html5-local-storage", FALSE,
        "enable-media", FALSE, "enable-webgl", FALSE, "enable-webaudio", FALSE, "enable-dns-prefetching", FALSE,
        "enable-hyperlink-auditing", FALSE, "enable-page-cache", FALSE, "enable-developer-extras", FALSE, "enable-fullscreen", FALSE,
        "default-font-family", "Helvetica", "default-font-size", 14, NULL);
    view = g_object_ref_sink(g_object_new(WEBKIT_TYPE_WEB_VIEW, "web-context", context, "settings", settings, NULL));
    gtk_drag_dest_unset(GTK_WIDGET(view));
    g_signal_connect(view, "decide-policy", G_CALLBACK(decide), NULL);
    g_signal_connect(view, "mouse-target-changed", G_CALLBACK(under_mouse), NULL);
    g_signal_connect(view, "button-press-event", G_CALLBACK(pressed), NULL);
    g_signal_connect(view, "context-menu", G_CALLBACK(refuse_menu), NULL);
    g_signal_connect(view, "permission-request", G_CALLBACK(refuse_permission), NULL);
    g_unix_fd_add(in, G_IO_IN | G_IO_HUP, orders, NULL);
    say("ready", "");
    gtk_main();
    if (plug) gtk_widget_destroy(plug);
    return 0;
}
