package telemetry

/*
#include <sys/system_properties.h>
static void device(char *version, char *model) {
    __system_property_get("ro.build.version.release", version);
    __system_property_get("ro.product.model", model);
}
*/
import "C"
import "regexp"

func deviceInfo() (string, string) {
	var version, model [C.PROP_VALUE_MAX]C.char
	C.device(&version[0], &model[0])
	clean := regexp.MustCompile(`[^a-zA-Z0-9_. +()-]`)
	return clean.ReplaceAllString(C.GoString(&version[0]), ""), clean.ReplaceAllString(C.GoString(&model[0]), "")
}
