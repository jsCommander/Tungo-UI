/* Godot's main-thread C ABI adapter for the Linux tray only. No VPN transport. */
#include "gdextension_interface.h"
#include "linux_tray.h"
#include <stdlib.h>
#include <string.h>

_Static_assert(sizeof(void *) == 8, "The tray requires a 64-bit target");
typedef struct { uint64_t data[3]; } Value;
typedef struct { uint64_t data; } Name;
typedef struct { TungoTray *tray; } TrayInstance;

static GDExtensionClassLibraryPtr library;
static Name tray_class;
static GDExtensionInterfaceVariantNewNil new_nil;
static GDExtensionInterfaceVariantDestroy destroy;
static GDExtensionInterfaceVariantGetType get_type;
static GDExtensionInterfaceVariantConstruct construct;
static GDExtensionInterfaceVariantSet set;
static GDExtensionInterfaceVariantCall call;
static GDExtensionInterfaceVariantNewCopy copy;
static GDExtensionInterfaceGetVariantFromTypeConstructor from_type;
static GDExtensionInterfaceGetVariantToTypeConstructor to_type;
static GDExtensionInterfaceVariantGetPtrDestructor destructor;
static GDExtensionInterfaceStringNewWithUtf8Chars new_string;
static GDExtensionInterfaceStringToUtf8Chars string_utf8;
static GDExtensionInterfaceStringNameNewWithUtf8Chars new_name;
static GDExtensionInterfaceClassdbConstructObject2 construct_object;
static GDExtensionInterfaceObjectSetInstance set_instance;
static GDExtensionInterfaceClassdbRegisterExtensionClass4 register_class;
static GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
static GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
static GDExtensionInterfaceClassdbGetMethodBind get_method_bind;
static GDExtensionInterfaceObjectMethodBindPtrcall object_ptrcall;
static GDExtensionInterfacePackedByteArrayOperatorIndexConst packed_bytes;
static GDExtensionMethodBindPtr notification;

#define STR GDEXTENSION_VARIANT_TYPE_STRING
#define INT GDEXTENSION_VARIANT_TYPE_INT
#define BOOL GDEXTENSION_VARIANT_TYPE_BOOL
#define DICT GDEXTENSION_VARIANT_TYPE_DICTIONARY

static Value text(const char *s) {
    Name str;
    Value v;
    new_string(&str, s);
    from_type(STR)(&v, &str);
    destructor(STR)(&str);
    return v;
}
static Value integer(int64_t n) { Value v; from_type(INT)(&v, &n); return v; }
static Value boolean_value(GDExtensionBool b) { Value v; from_type(BOOL)(&v, &b); return v; }
static void put(Value *dict, const char *key, Value v) {
    Value k = text(key);
    GDExtensionBool valid;
    set(dict, &k, &v, &valid);
    destroy(&k); destroy(&v);
}
static char *argument_string(GDExtensionConstVariantPtr v) {
    Name str;
    to_type(STR)(&str, (GDExtensionVariantPtr)v);
    int64_t size = string_utf8(&str, NULL, 0);
    char *out = calloc(size + 1, 1);
    if (out) string_utf8(&str, out, size);
    destructor(STR)(&str);
    return out;
}
static int64_t argument_int(GDExtensionConstVariantPtr v) {
    int64_t out; to_type(INT)(&out, (GDExtensionVariantPtr)v); return out;
}
typedef struct {
    const char *name;
    int count;
    GDExtensionVariantType args[3], result;
} TrayMethod;
static TrayMethod methods[] = {
    {"open", 1, {GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, BOOL},
    {"set_icon", 1, {GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, BOOL},
    {"update", 3, {STR, STR, BOOL}, BOOL},
    {"poll", 0, {0}, DICT},
    {"close", 0, {0}, BOOL},
    {"set_window_visible", 3, {INT, INT, BOOL}, BOOL},
};

static void method_call(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstVariantPtr *args, GDExtensionInt count,
        GDExtensionVariantPtr ret, GDExtensionCallError *error) {
    TrayMethod *method = userdata;
    TrayInstance *self = instance;
    error->error = GDEXTENSION_CALL_OK;
    if (count != method->count) {
        error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT; new_nil(ret); return;
    }
    for (int i = 0; i < method->count; ++i) if (get_type(args[i]) != method->args[i]) {
        error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
        error->argument = i; error->expected = method->args[i]; new_nil(ret); return;
    }
    Value result;
    if (strcmp(method->name, "open") == 0 || strcmp(method->name, "set_icon") == 0) {
        int opening = strcmp(method->name, "open") == 0;
        Name size_name; new_name(&size_name, "size");
        Value size;
        GDExtensionCallError size_error;
        call((GDExtensionVariantPtr)args[0], &size_name, NULL, 0, &size, &size_error);
        destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&size_name);
        int valid = argument_int(&size) == 32 * 32 * 4;
        destroy(&size);
        if (valid && (opening ? self->tray == NULL : self->tray != NULL)) {
            uint64_t array[2];
            to_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(array, (GDExtensionVariantPtr)args[0]);
            if (opening) self->tray = tungo_tray_open(packed_bytes(array, 0));
            else tungo_tray_set_icon(self->tray, packed_bytes(array, 0));
            destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(array);
        } else valid = 0;
        result = boolean_value(valid && self->tray != NULL);
    } else if (strcmp(method->name, "update") == 0) {
        char *tooltip = argument_string(args[0]), *action = argument_string(args[1]);
        GDExtensionBool enabled;
        to_type(BOOL)(&enabled, (GDExtensionVariantPtr)args[2]);
        if (tooltip && action) tungo_tray_update(self->tray, tooltip, action, enabled);
        result = boolean_value(tooltip && action && self->tray);
        free(tooltip); free(action);
    } else if (strcmp(method->name, "poll") == 0) {
        int available;
        int action = tungo_tray_poll(self->tray, &available);
        GDExtensionCallError construction_error;
        construct(DICT, &result, NULL, 0, &construction_error);
        put(&result, "available", boolean_value(available));
        put(&result, "action", integer(action));
    } else if (strcmp(method->name, "set_window_visible") == 0) {
        GDExtensionBool visible;
        to_type(BOOL)(&visible, (GDExtensionVariantPtr)args[2]);
        result = boolean_value(tungo_tray_window_visible(argument_int(args[0]), argument_int(args[1]), visible));
    } else {
        tungo_tray_close(self->tray); self->tray = NULL;
        result = boolean_value(1);
    }
    copy(ret, &result); destroy(&result);
}
static void method_ptrcall(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstTypePtr *args, GDExtensionTypePtr ret) {
    TrayMethod *method = userdata;
    Value values[3], result;
    GDExtensionConstVariantPtr pointers[3];
    for (int i = 0; i < method->count; ++i) {
        from_type(method->args[i])(&values[i], (GDExtensionTypePtr)args[i]); pointers[i] = &values[i];
    }
    GDExtensionCallError error;
    method_call(userdata, instance, pointers, method->count, &result, &error);
    to_type(method->result)(ret, &result); destroy(&result);
    for (int i = 0; i < method->count; ++i) destroy(&values[i]);
}
static GDExtensionObjectPtr create_instance(void *userdata, GDExtensionBool postinitialize) {
    (void)userdata;
    Name parent; new_name(&parent, "RefCounted");
    GDExtensionObjectPtr object = construct_object(&parent);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&parent);
    set_instance(object, &tray_class, calloc(1, sizeof(TrayInstance)));
    if (postinitialize) {
        int64_t what = 0; GDExtensionBool reversed = 0;
        GDExtensionConstTypePtr args[] = {&what, &reversed};
        object_ptrcall(notification, object, args, NULL);
    }
    return object;
}
static void free_instance(void *userdata, GDExtensionClassInstancePtr instance) {
    (void)userdata;
    TrayInstance *self = instance;
    tungo_tray_close(self->tray); free(self);
}
static void initialize(void *userdata, GDExtensionInitializationLevel level) {
    (void)userdata;
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    Name parent, empty, hint, object_name, notification_name;
    new_name(&object_name, "Object"); new_name(&notification_name, "notification");
    notification = get_method_bind(&object_name, &notification_name, 4023243586);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&object_name);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&notification_name);
    new_name(&tray_class, "TunGoTray"); new_name(&parent, "RefCounted");
    new_name(&empty, ""); new_string(&hint, "");
    GDExtensionClassCreationInfo4 info = {0};
    info.is_exposed = 1; info.create_instance_func = create_instance; info.free_instance_func = free_instance;
    register_class(library, &tray_class, &parent, &info);
    for (unsigned i = 0; i < sizeof(methods) / sizeof(*methods); ++i) {
        TrayMethod *method = &methods[i];
        Name name, names[3]; new_name(&name, method->name);
        GDExtensionPropertyInfo args[3] = {0}, result = {0};
        GDExtensionClassMethodArgumentMetadata metadata[3] = {0};
        const char *labels[] = {"tooltip", "action", "enabled"};
        if (strcmp(method->name, "set_window_visible") == 0) {
            labels[0] = "display"; labels[1] = "window"; labels[2] = "visible";
        }
        for (int j = 0; j < method->count; ++j) {
            new_name(&names[j], method->args[j] == GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY ? "rgba" : labels[j]);
            args[j].type = method->args[j]; args[j].name = &names[j];
            args[j].class_name = &empty; args[j].hint_string = &hint;
        }
        result.type = method->result; result.name = &empty; result.class_name = &empty; result.hint_string = &hint;
        GDExtensionClassMethodInfo registration = {0};
        registration.name = &name; registration.method_userdata = method;
        registration.call_func = method_call; registration.ptrcall_func = method_ptrcall;
        registration.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL; registration.has_return_value = 1;
        registration.return_value_info = &result; registration.argument_count = method->count;
        registration.arguments_info = args; registration.arguments_metadata = metadata;
        register_method(library, &tray_class, &registration);
        for (int j = 0; j < method->count; ++j) destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&names[j]);
        destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&name);
    }
    destructor(STR)(&hint);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&empty);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&parent);
}
static void deinitialize(void *userdata, GDExtensionInitializationLevel level) {
    (void)userdata;
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    unregister_class(library, &tray_class);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&tray_class);
}

__attribute__((visibility("default")))
GDExtensionBool tungo_tray_init(GDExtensionInterfaceGetProcAddress get,
        GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *init) {
    library = p_library;
#define LOAD(variable, type, name) do { \
    GDExtensionInterfaceFunctionPtr address = get(name); \
    if (!address) return 0; \
    _Static_assert(sizeof(type) == sizeof(address), "Incompatible Godot function pointer ABI"); \
    memcpy(&variable, &address, sizeof(variable)); \
} while (0)
    LOAD(new_nil, GDExtensionInterfaceVariantNewNil, "variant_new_nil");
    LOAD(destroy, GDExtensionInterfaceVariantDestroy, "variant_destroy");
    LOAD(copy, GDExtensionInterfaceVariantNewCopy, "variant_new_copy");
    LOAD(get_type, GDExtensionInterfaceVariantGetType, "variant_get_type");
    LOAD(construct, GDExtensionInterfaceVariantConstruct, "variant_construct");
    LOAD(set, GDExtensionInterfaceVariantSet, "variant_set");
    LOAD(call, GDExtensionInterfaceVariantCall, "variant_call");
    LOAD(from_type, GDExtensionInterfaceGetVariantFromTypeConstructor, "get_variant_from_type_constructor");
    LOAD(to_type, GDExtensionInterfaceGetVariantToTypeConstructor, "get_variant_to_type_constructor");
    LOAD(destructor, GDExtensionInterfaceVariantGetPtrDestructor, "variant_get_ptr_destructor");
    LOAD(new_string, GDExtensionInterfaceStringNewWithUtf8Chars, "string_new_with_utf8_chars");
    LOAD(string_utf8, GDExtensionInterfaceStringToUtf8Chars, "string_to_utf8_chars");
    LOAD(new_name, GDExtensionInterfaceStringNameNewWithUtf8Chars, "string_name_new_with_utf8_chars");
    LOAD(construct_object, GDExtensionInterfaceClassdbConstructObject2, "classdb_construct_object2");
    LOAD(set_instance, GDExtensionInterfaceObjectSetInstance, "object_set_instance");
    LOAD(register_class, GDExtensionInterfaceClassdbRegisterExtensionClass4, "classdb_register_extension_class4");
    LOAD(unregister_class, GDExtensionInterfaceClassdbUnregisterExtensionClass, "classdb_unregister_extension_class");
    LOAD(register_method, GDExtensionInterfaceClassdbRegisterExtensionClassMethod, "classdb_register_extension_class_method");
    LOAD(get_method_bind, GDExtensionInterfaceClassdbGetMethodBind, "classdb_get_method_bind");
    LOAD(object_ptrcall, GDExtensionInterfaceObjectMethodBindPtrcall, "object_method_bind_ptrcall");
    LOAD(packed_bytes, GDExtensionInterfacePackedByteArrayOperatorIndexConst, "packed_byte_array_operator_index_const");
#undef LOAD
    init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    init->initialize = initialize; init->deinitialize = deinitialize; init->userdata = NULL;
    return 1;
}
