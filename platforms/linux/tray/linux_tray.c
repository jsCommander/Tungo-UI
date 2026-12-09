/* Linux StatusNotifierItem + dbusmenu. No GTK, Qt, shell commands or VPN logic.
 * libdbus is loaded at runtime, so cross-builds need no target DBus SDK.
 * The opaque iterator's public 64-bit ABI is defined by dbus-message.h.
 */
#include "linux_tray.h"
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct DBusConnection Connection;
typedef struct DBusMessage Message;
typedef struct { uint64_t opaque[9]; } Iter;
typedef uint32_t Bool;

#define DBUS_API(X) \
    X(Bool, threads_init_default, (void)) \
    X(Connection *, bus_get_private, (int, void *)) \
    X(void, bus_add_match, (Connection *, const char *, void *)) \
    X(void, connection_set_exit_on_disconnect, (Connection *, Bool)) \
    X(Bool, connection_get_is_connected, (Connection *)) \
    X(Bool, connection_read_write, (Connection *, int)) \
    X(Message *, connection_pop_message, (Connection *)) \
    X(Bool, connection_send, (Connection *, Message *, uint32_t *)) \
    X(void, connection_close, (Connection *)) \
    X(void, connection_unref, (Connection *)) \
    X(Message *, message_new_method_call, (const char *, const char *, const char *, const char *)) \
    X(Message *, message_new_method_return, (Message *)) \
    X(Message *, message_new_error, (Message *, const char *, const char *)) \
    X(Message *, message_new_signal, (const char *, const char *, const char *)) \
    X(void, message_set_auto_start, (Message *, Bool)) \
    X(void, message_unref, (Message *)) \
    X(int, message_get_type, (Message *)) \
    X(const char *, message_get_sender, (Message *)) \
    X(const char *, message_get_path, (Message *)) \
    X(const char *, message_get_interface, (Message *)) \
    X(const char *, message_get_member, (Message *)) \
    X(uint32_t, message_get_reply_serial, (Message *)) \
    X(Bool, message_has_signature, (Message *, const char *)) \
    X(Bool, message_iter_init, (Message *, Iter *)) \
    X(void, message_iter_init_append, (Message *, Iter *)) \
    X(int, message_iter_get_arg_type, (Iter *)) \
    X(void, message_iter_get_basic, (Iter *, void *)) \
    X(Bool, message_iter_next, (Iter *)) \
    X(void, message_iter_recurse, (Iter *, Iter *)) \
    X(Bool, message_iter_append_basic, (Iter *, int, const void *)) \
    X(Bool, message_iter_append_fixed_array, (Iter *, int, const void *, int)) \
    X(Bool, message_iter_open_container, (Iter *, int, const char *, Iter *)) \
    X(Bool, message_iter_close_container, (Iter *, Iter *))
#define DECLARE(result, name, args) static result (*d_##name) args;
DBUS_API(DECLARE)
#undef DECLARE

#define WATCHER "org.kde.StatusNotifierWatcher"
#define ITEM "org.kde.StatusNotifierItem"
#define MENU "com.canonical.dbusmenu"
#define PROPS "org.freedesktop.DBus.Properties"
#define ITEM_PATH "/StatusNotifierItem"
#define MENU_PATH "/Menu"

struct TungoTray {
    Connection *bus;
    uint8_t argb[32 * 32 * 4];
    char tooltip[512], action[64], owner[256];
    uint32_t revision, owner_call, host_call, register_call;
    int host, registered, enabled, events[16], head, count;
    double probe_at;
};

static int same(const char *a, const char *b) { return a && b && strcmp(a, b) == 0; }
static double now(void) {
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    return time.tv_sec + time.tv_nsec / 1000000000.0;
}
static int load_dbus(void) {
    static void *module;
    if (module) return 1;
    void *handle = dlopen("libdbus-1.so.3", RTLD_NOW | RTLD_LOCAL);
    if (!handle) return 0;
#define LOAD(result, name, args) do { \
    void *symbol = dlsym(handle, "dbus_" #name); \
    if (!symbol) { dlclose(handle); return 0; } \
    memcpy(&d_##name, &symbol, sizeof(symbol)); \
} while (0);
    DBUS_API(LOAD)
#undef LOAD
    if (!d_threads_init_default()) { dlclose(handle); return 0; }
    /* Keep libdbus loaded: unloading it would invalidate its global TLS. */
    module = handle;
    return 1;
}
static void basic(Iter *out, int type, const void *value) {
    d_message_iter_append_basic(out, type, value);
}
static void string(Iter *out, const char *value) { basic(out, 's', &value); }
static void number(Iter *out, int32_t value) { basic(out, 'i', &value); }
static void unsigned_number(Iter *out, uint32_t value) { basic(out, 'u', &value); }
static void boolean(Iter *out, Bool value) { basic(out, 'b', &value); }
static void begin(Iter *out, int type, const char *signature, Iter *child) {
    d_message_iter_open_container(out, type, signature, child);
}
static void end(Iter *out, Iter *child) { d_message_iter_close_container(out, child); }
static uint32_t send_message(TungoTray *tray, Message *message) {
    uint32_t serial = 0;
    if (message) {
        d_connection_send(tray->bus, message, &serial);
        d_message_unref(message);
    }
    return serial;
}
static Message *request(const char *destination, const char *path, const char *interface, const char *method) {
    Message *message = d_message_new_method_call(destination, path, interface, method);
    if (message) d_message_set_auto_start(message, 0);
    return message;
}
static void signal_changed(TungoTray *tray, const char *path, const char *interface, const char *name) {
    send_message(tray, d_message_new_signal(path, interface, name));
}
static void menu_changed(TungoTray *tray) {
    Message *message = d_message_new_signal(MENU_PATH, MENU, "LayoutUpdated");
    if (!message) return;
    Iter out;
    d_message_iter_init_append(message, &out);
    unsigned_number(&out, ++tray->revision);
    number(&out, 0);
    send_message(tray, message);
}
static void property_start(Iter *out, const char *name, const char *signature, Iter *entry, Iter *value) {
    begin(out, 'e', NULL, entry);
    string(entry, name);
    begin(entry, 'v', signature, value);
}
static void property_end(Iter *out, Iter *entry, Iter *value) {
    end(entry, value);
    end(out, entry);
}
static void prop_string(Iter *out, const char *name, const char *value) {
    Iter entry, variant;
    property_start(out, name, "s", &entry, &variant);
    string(&variant, value);
    property_end(out, &entry, &variant);
}
static void prop_bool(Iter *out, const char *name, Bool value) {
    Iter entry, variant;
    property_start(out, name, "b", &entry, &variant);
    boolean(&variant, value);
    property_end(out, &entry, &variant);
}
static void pixmap(TungoTray *tray, Iter *out) {
    Iter array, record, bytes;
    begin(out, 'a', "(iiay)", &array);
    begin(&array, 'r', NULL, &record);
    number(&record, 32); number(&record, 32);
    begin(&record, 'a', "y", &bytes);
    const uint8_t *pixels = tray->argb;
    d_message_iter_append_fixed_array(&bytes, 'y', &pixels, sizeof(tray->argb));
    end(&record, &bytes); end(&array, &record); end(out, &array);
}
static const char *item_signature(const char *name) {
    if (same(name, "IconPixmap") || same(name, "AttentionIconPixmap") || same(name, "OverlayIconPixmap")) return "a(iiay)";
    if (same(name, "ToolTip")) return "(sa(iiay)ss)";
    if (same(name, "Menu")) return "o";
    if (same(name, "ItemIsMenu")) return "b";
    if (same(name, "WindowId")) return "i";
    if (same(name, "Category") || same(name, "Id") || same(name, "Title") || same(name, "Status") ||
        same(name, "IconName") || same(name, "AttentionIconName") || same(name, "AttentionMovieName") ||
        same(name, "OverlayIconName") || same(name, "IconThemePath")) return "s";
    return NULL;
}
static void item_value(TungoTray *tray, Iter *out, const char *name) {
    if (same(name, "IconPixmap")) pixmap(tray, out);
    else if (same(name, "AttentionIconPixmap") || same(name, "OverlayIconPixmap")) {
        Iter array; begin(out, 'a', "(iiay)", &array); end(out, &array);
    } else if (same(name, "ToolTip")) {
        Iter record; begin(out, 'r', NULL, &record);
        string(&record, ""); pixmap(tray, &record);
        string(&record, "TunGo"); string(&record, tray->tooltip);
        end(out, &record);
    } else if (same(name, "Menu")) {
        const char *path = MENU_PATH; basic(out, 'o', &path);
    } else if (same(name, "ItemIsMenu")) boolean(out, 0);
    else if (same(name, "WindowId")) number(out, 0);
    else string(out, same(name, "Category") ? "Communications" : same(name, "Id") ? "tungo" :
                     same(name, "Title") ? "TunGo" : same(name, "Status") ? "Active" : "");
}
static const char *menu_signature(const char *name) {
    if (same(name, "Version")) return "u";
    if (same(name, "TextDirection") || same(name, "Status")) return "s";
    if (same(name, "IconThemePath")) return "as";
    return NULL;
}
static void menu_value(Iter *out, const char *name) {
    if (same(name, "Version")) unsigned_number(out, 4);
    else if (same(name, "IconThemePath")) { Iter array; begin(out, 'a', "s", &array); end(out, &array); }
    else string(out, same(name, "TextDirection") ? "ltr" : "normal");
}
static void properties(TungoTray *tray, Message *message, int is_menu) {
    const char *interface = "", *name = "";
    int all = same(d_message_get_member(message), "GetAll");
    if (!d_message_has_signature(message, all ? "s" : "ss")) {
        send_message(tray, d_message_new_error(message, "org.freedesktop.DBus.Error.InvalidArgs", "Invalid property arguments"));
        return;
    }
    Iter input; d_message_iter_init(message, &input);
    d_message_iter_get_basic(&input, &interface);
    if (!same(interface, is_menu ? MENU : ITEM)) {
        send_message(tray, d_message_new_error(message, "org.freedesktop.DBus.Error.UnknownInterface", "Unknown interface"));
        return;
    }
    if (!all) { d_message_iter_next(&input); d_message_iter_get_basic(&input, &name); }
    const char *signature = is_menu ? menu_signature(name) : item_signature(name);
    if (!all && !signature) {
        send_message(tray, d_message_new_error(message, "org.freedesktop.DBus.Error.UnknownProperty", "Unknown property"));
        return;
    }
    Message *reply = d_message_new_method_return(message);
    if (!reply) return;
    Iter out; d_message_iter_init_append(reply, &out);
    if (all) {
        static const char *item_names[] = {"Category","Id","Title","Status","WindowId","IconName","IconPixmap",
            "OverlayIconName","OverlayIconPixmap","AttentionIconName","AttentionIconPixmap","AttentionMovieName",
            "ToolTip","ItemIsMenu","Menu","IconThemePath",NULL};
        static const char *menu_names[] = {"Version","TextDirection","Status","IconThemePath",NULL};
        Iter array; begin(&out, 'a', "{sv}", &array);
        for (const char **key = is_menu ? menu_names : item_names; *key; ++key) {
            Iter entry, value;
            property_start(&array, *key, is_menu ? menu_signature(*key) : item_signature(*key), &entry, &value);
            if (is_menu) menu_value(&value, *key); else item_value(tray, &value, *key);
            property_end(&array, &entry, &value);
        }
        end(&out, &array);
    } else {
        Iter value; begin(&out, 'v', signature, &value);
        if (is_menu) menu_value(&value, name); else item_value(tray, &value, name);
        end(&out, &value);
    }
    send_message(tray, reply);
}
static void node_properties(TungoTray *tray, Iter *out, int id) {
    if (id == 0) prop_string(out, "children-display", "submenu");
    else if (id == 3) prop_string(out, "type", "separator");
    else {
        prop_string(out, "label", id == 1 ? "Открыть TunGo" : id == 2 ? tray->action : "Выход");
        prop_bool(out, "enabled", id != 2 || tray->enabled);
    }
    prop_bool(out, "visible", 1);
}
static void layout(TungoTray *tray, Iter *out, int id, int depth) {
    Iter record, props, children;
    begin(out, 'r', NULL, &record);
    number(&record, id);
    begin(&record, 'a', "{sv}", &props);
    node_properties(tray, &props, id);
    end(&record, &props);
    begin(&record, 'a', "v", &children);
    if (id == 0 && depth != 0) for (int child = 1; child <= 4; ++child) {
        Iter value; begin(&children, 'v', "(ia{sv}av)", &value);
        layout(tray, &value, child, 0);
        end(&children, &value);
    }
    end(&record, &children); end(out, &record);
}
static int enqueue(TungoTray *tray, int id) {
    if (id != 1 && id != 2 && id != 4) return 0;
    if (id == 2 && !tray->enabled) return 0;
    if (tray->count == 16) return 0;
    tray->events[(tray->head + tray->count++) % 16] = id == 4 ? 2 : id - 1;
    return 1;
}
static int menu_event(TungoTray *tray, Iter *input) {
    int32_t id = -1; const char *event = "";
    if (d_message_iter_get_arg_type(input) != 'i') return -1;
    d_message_iter_get_basic(input, &id);
    d_message_iter_next(input);
    if (d_message_iter_get_arg_type(input) != 's') return id;
    d_message_iter_get_basic(input, &event);
    return !same(event, "clicked") || enqueue(tray, id) ? -1 : id;
}
static int menu_method(TungoTray *tray, Message *message, Message *reply) {
    const char *method = d_message_get_member(message);
    Iter input, out;
    d_message_iter_init(message, &input); d_message_iter_init_append(reply, &out);
    if (same(method, "GetLayout") && d_message_has_signature(message, "iias")) {
        int32_t id, depth;
        d_message_iter_get_basic(&input, &id); d_message_iter_next(&input); d_message_iter_get_basic(&input, &depth);
        if (id < 0 || id > 4) return 0;
        unsigned_number(&out, tray->revision); layout(tray, &out, id, depth);
    } else if (same(method, "GetGroupProperties") && d_message_has_signature(message, "aias")) {
        Iter ids, array; d_message_iter_recurse(&input, &ids);
        begin(&out, 'a', "(ia{sv})", &array);
        while (d_message_iter_get_arg_type(&ids) == 'i') {
            int32_t id; d_message_iter_get_basic(&ids, &id);
            if (id >= 0 && id <= 4) {
                Iter record, props; begin(&array, 'r', NULL, &record); number(&record, id);
                begin(&record, 'a', "{sv}", &props); node_properties(tray, &props, id);
                end(&record, &props); end(&array, &record);
            }
            d_message_iter_next(&ids);
        }
        end(&out, &array);
    } else if (same(method, "Event") && d_message_has_signature(message, "isvu")) {
        menu_event(tray, &input);
    } else if (same(method, "EventGroup") && d_message_has_signature(message, "a(isvu)")) {
        Iter events, failed; d_message_iter_recurse(&input, &events);
        begin(&out, 'a', "i", &failed);
        while (d_message_iter_get_arg_type(&events) == 'r') {
            Iter event; d_message_iter_recurse(&events, &event);
            int id = menu_event(tray, &event); if (id >= 0) number(&failed, id);
            d_message_iter_next(&events);
        }
        end(&out, &failed);
    } else if (same(method, "AboutToShow") && d_message_has_signature(message, "i")) boolean(&out, 0);
    else if (same(method, "AboutToShowGroup") && d_message_has_signature(message, "ai")) {
        Iter array; begin(&out, 'a', "i", &array); end(&out, &array);
        begin(&out, 'a', "i", &array); end(&out, &array);
    } else return 0;
    return 1;
}
static const char *introspection =
    "<node><interface name='" ITEM "'>"
    "<method name='Activate'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='SecondaryActivate'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='ContextMenu'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='Scroll'><arg type='i' direction='in'/><arg type='s' direction='in'/></method>"
    "<property name='Category' type='s' access='read'/><property name='Id' type='s' access='read'/>"
    "<property name='Title' type='s' access='read'/><property name='Status' type='s' access='read'/>"
    "<property name='IconName' type='s' access='read'/><property name='IconPixmap' type='a(iiay)' access='read'/>"
    "<property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/><property name='Menu' type='o' access='read'/>"
    "<signal name='NewIcon'/><signal name='NewToolTip'/></interface>"
    "<interface name='" MENU "'>"
    "<method name='GetLayout'><arg type='i' direction='in'/><arg type='i' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='u' direction='out'/><arg type='(ia{sv}av)' direction='out'/></method>"
    "<method name='GetGroupProperties'><arg type='ai' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='a(ia{sv})' direction='out'/></method>"
    "<method name='Event'><arg type='i' direction='in'/><arg type='s' direction='in'/>"
    "<arg type='v' direction='in'/><arg type='u' direction='in'/></method>"
    "<method name='EventGroup'><arg type='a(isvu)' direction='in'/><arg type='ai' direction='out'/></method>"
    "<method name='AboutToShow'><arg type='i' direction='in'/><arg type='b' direction='out'/></method>"
    "<method name='AboutToShowGroup'><arg type='ai' direction='in'/><arg type='ai' direction='out'/><arg type='ai' direction='out'/></method>"
    "<property name='Version' type='u' access='read'/><property name='TextDirection' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/><property name='IconThemePath' type='as' access='read'/>"
    "<signal name='LayoutUpdated'><arg type='u'/><arg type='i'/></signal></interface>"
    "<interface name='" PROPS "'><method name='Get'><arg type='s' direction='in'/><arg type='s' direction='in'/>"
    "<arg type='v' direction='out'/></method><method name='GetAll'><arg type='s' direction='in'/>"
    "<arg type='a{sv}' direction='out'/></method></interface>"
    "<interface name='org.freedesktop.DBus.Introspectable'><method name='Introspect'><arg type='s' direction='out'/></method></interface>"
    "<interface name='org.freedesktop.DBus.Peer'><method name='Ping'/></interface></node>";

static void incoming_call(TungoTray *tray, Message *message) {
    const char *path = d_message_get_path(message), *interface = d_message_get_interface(message);
    const char *method = d_message_get_member(message);
    if (!same(path, ITEM_PATH) && !same(path, MENU_PATH)) return;
    if (same(interface, PROPS) && (same(method, "Get") || same(method, "GetAll"))) {
        properties(tray, message, same(path, MENU_PATH)); return;
    }
    Message *reply = d_message_new_method_return(message);
    if (!reply) return;
    int handled = 1;
    if (same(interface, "org.freedesktop.DBus.Introspectable") && same(method, "Introspect")) {
        Iter out; d_message_iter_init_append(reply, &out); string(&out, introspection);
    } else if (same(interface, "org.freedesktop.DBus.Peer") && same(method, "Ping")) {
        /* No arguments. */
    } else if (same(path, ITEM_PATH) && same(interface, ITEM)) {
        if ((same(method, "Activate") || same(method, "SecondaryActivate")) && d_message_has_signature(message, "ii")) enqueue(tray, 1);
        else if (same(method, "ContextMenu") && d_message_has_signature(message, "ii")) { /* The host displays Menu. */ }
        else if (same(method, "Scroll") && d_message_has_signature(message, "is")) { /* Not a VPN action. */ }
        else handled = 0;
    } else if (same(path, MENU_PATH) && same(interface, MENU)) handled = menu_method(tray, message, reply);
    else handled = 0;
    if (!handled) {
        d_message_unref(reply);
        reply = d_message_new_error(message, "org.freedesktop.DBus.Error.InvalidArgs", "Unknown method or invalid arguments");
    }
    send_message(tray, reply);
}
static void probe_watcher(TungoTray *tray) {
    Message *message = request("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner");
    if (message) {
        Iter out; d_message_iter_init_append(message, &out); string(&out, WATCHER);
        tray->owner_call = send_message(tray, message);
    }
    tray->probe_at = now() + 2.0;
}
static void watcher_reply(TungoTray *tray, Message *message) {
    uint32_t serial = d_message_get_reply_serial(message);
    int success = d_message_get_type(message) == 2;
    Iter input;
    if (serial && serial == tray->owner_call) {
        tray->owner_call = 0;
        const char *owner = "";
        if (success && d_message_has_signature(message, "s")) {
            d_message_iter_init(message, &input); d_message_iter_get_basic(&input, &owner);
        }
        if (!same(owner, tray->owner)) {
            snprintf(tray->owner, sizeof(tray->owner), "%s", owner);
            tray->registered = tray->host = 0;
            tray->host_call = tray->register_call = 0;
        }
        if (!*owner) return;
        Message *query = request(owner, "/StatusNotifierWatcher", PROPS, "Get");
        if (query) {
            Iter out; d_message_iter_init_append(query, &out);
            string(&out, WATCHER); string(&out, "IsStatusNotifierHostRegistered");
            tray->host_call = send_message(tray, query);
        }
        if (!tray->registered) {
            query = request(owner, "/StatusNotifierWatcher", WATCHER, "RegisterStatusNotifierItem");
            if (query) {
                Iter out; d_message_iter_init_append(query, &out); string(&out, ITEM_PATH);
                tray->register_call = send_message(tray, query);
            }
        }
    } else if (serial && serial == tray->host_call) {
        tray->host_call = 0; tray->host = 0;
        if (success && d_message_has_signature(message, "v")) {
            Iter value; d_message_iter_init(message, &input); d_message_iter_recurse(&input, &value);
            if (d_message_iter_get_arg_type(&value) == 'b') {
                Bool host; d_message_iter_get_basic(&value, &host); tray->host = host != 0;
            }
        }
    } else if (serial && serial == tray->register_call) {
        tray->register_call = 0; tray->registered = success;
    }
}
TungoTray *tungo_tray_open(const uint8_t *rgba) {
    if (!rgba || !getenv("DBUS_SESSION_BUS_ADDRESS") || !load_dbus()) return NULL;
    Connection *bus = d_bus_get_private(0, NULL); /* Session bus, never the root/system bus. */
    if (!bus) return NULL;
    TungoTray *tray = calloc(1, sizeof(*tray));
    if (!tray) { d_connection_close(bus); d_connection_unref(bus); return NULL; }
    tray->bus = bus; tray->revision = 1;
    snprintf(tray->tooltip, sizeof(tray->tooltip), "TunGo");
    snprintf(tray->action, sizeof(tray->action), "Подключить");
    tungo_tray_set_icon(tray, rgba);
    d_connection_set_exit_on_disconnect(bus, 0);
    d_bus_add_match(bus, "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='" WATCHER "'", NULL);
    probe_watcher(tray);
    return tray;
}
void tungo_tray_set_icon(TungoTray *tray, const uint8_t *rgba) {
    if (!tray || !rgba) return;
    for (int i = 0; i < 32 * 32; ++i) {
        tray->argb[i * 4] = rgba[i * 4 + 3];
        memcpy(tray->argb + i * 4 + 1, rgba + i * 4, 3);
    }
    if (tray->registered && d_connection_get_is_connected(tray->bus))
        signal_changed(tray, ITEM_PATH, ITEM, "NewIcon");
}
void tungo_tray_update(TungoTray *tray, const char *tooltip, const char *action, int enabled) {
    if (!tray || !d_connection_get_is_connected(tray->bus)) return;
    if (!same(tray->tooltip, tooltip)) {
        snprintf(tray->tooltip, sizeof(tray->tooltip), "%s", tooltip);
        signal_changed(tray, ITEM_PATH, ITEM, "NewToolTip");
    }
    if (!same(tray->action, action) || tray->enabled != enabled) {
        snprintf(tray->action, sizeof(tray->action), "%s", action);
        tray->enabled = enabled; menu_changed(tray);
    }
}
int tungo_tray_poll(TungoTray *tray, int *available) {
    *available = 0;
    if (!tray || !d_connection_read_write(tray->bus, 0)) return -1;
    for (int i = 0; i < 32; ++i) {
        Message *message = d_connection_pop_message(tray->bus);
        if (!message) break;
        int type = d_message_get_type(message);
        if (type == 1) incoming_call(tray, message);
        else if (type == 2 || type == 3) watcher_reply(tray, message);
        else if (type == 4 && same(d_message_get_sender(message), "org.freedesktop.DBus") &&
                 same(d_message_get_interface(message), "org.freedesktop.DBus") &&
                 same(d_message_get_member(message), "NameOwnerChanged") && d_message_has_signature(message, "sss")) {
            tray->host = tray->registered = 0;
            tray->owner[0] = '\0'; tray->probe_at = 0;
        }
        d_message_unref(message);
    }
    if (now() >= tray->probe_at) {
        /* A silent/broken host is not permission to leave the window hidden. */
        if (tray->owner_call || tray->host_call || tray->register_call) tray->host = tray->registered = 0;
        probe_watcher(tray);
    }
    *available = tray->host && tray->registered;
    if (!tray->count) return -1;
    int event = tray->events[tray->head]; tray->head = (tray->head + 1) % 16; --tray->count;
    return event;
}
void tungo_tray_close(TungoTray *tray) {
    if (!tray) return;
    d_connection_close(tray->bus); d_connection_unref(tray->bus);
    free(tray);
}
int tungo_tray_window_visible(uint64_t display, uint64_t window, int visible) {
    if (!display || !window) return 0;
    static void *module;
    static int (*map)(void *, unsigned long), (*unmap)(void *, unsigned long), (*flush)(void *);
    if (!module) {
        void *handle = dlopen("libX11.so.6", RTLD_NOW | RTLD_LOCAL);
        if (!handle) return 0;
        void *a = dlsym(handle, "XMapRaised"), *b = dlsym(handle, "XUnmapWindow"), *c = dlsym(handle, "XFlush");
        if (!a || !b || !c) { dlclose(handle); return 0; }
        memcpy(&map, &a, sizeof(a)); memcpy(&unmap, &b, sizeof(b)); memcpy(&flush, &c, sizeof(c));
        module = handle;
    }
    if (visible) map((void *)(uintptr_t)display, (unsigned long)window);
    else unmap((void *)(uintptr_t)display, (unsigned long)window);
    flush((void *)(uintptr_t)display);
    return 1;
}
