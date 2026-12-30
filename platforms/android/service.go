//go:build android

package main

/*
#include <stdlib.h>
void platform_foreground(int active);
void platform_state(const char *state);
*/
import "C"

import (
	"context"
	"net"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
	"unsafe"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/utils"
)

var stateMu sync.Mutex
var server *httpapi.Server
var application *httpapi.Application
var cancelServer context.CancelFunc
var releaseRuntime func()
var applicationDB *database.Database

func (Runner) SupportsAppRouting() bool { return true }

func (Runner) SetState(state string) {
	text := C.CString(state)
	defer C.free(unsafe.Pointer(text))
	C.platform_state(text)
}

func (Runner) SetActive(active bool) {
	if active {
		C.platform_foreground(1)
	} else {
		C.platform_foreground(0)
		resetSessionPower()
	}
}

//export TungoAndroidStart
func TungoAndroidStart(root *C.char) C.int {
	stateMu.Lock()
	defer stateMu.Unlock()
	if server != nil {
		return 1
	}
	path := C.GoString(root)
	unlock, err := utils.LockTungoInstance(path)
	if err != nil {
		return 0
	}
	db, err := database.Open(path)
	if err != nil {
		unlock()
		return 0
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		db.Close()
		unlock()
		return 0
	}
	journal.SilenceCoreLogs()
	// Ordinary lookups use Android's resolver. Probes select the VPN network explicitly.
	net.DefaultResolver = &net.Resolver{PreferGo: false}
	controller, err := httpapi.NewApplication(db, Runner{}, false)
	if err != nil {
		db.Close()
		l.Close()
		unlock()
		return 0
	}
	controller.EnableRecovery()
	s, err := httpapi.New(controller)
	if err != nil {
		controller.Close()
		db.Close()
		l.Close()
		unlock()
		return 0
	}
	s.ConfigureUpdates(filepath.Dir(path), true)
	cleanup, err := utils.WriteTungoInstanceLockInfo(path, s.InstanceLockInfo(l))
	if err != nil {
		s.Close()
		db.Close()
		l.Close()
		unlock()
		return 0
	}
	server = s
	application = controller
	applicationDB = db
	releaseRuntime = func() {
		cleanup()
		unlock()
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancelServer = cancel
	go func() { _ = s.Serve(ctx, l) }()
	return 1
}

//export TungoAndroidEvent
func TungoAndroidEvent(message *C.char, warning C.int) {
	stateMu.Lock()
	defer stateMu.Unlock()
	if application == nil {
		return
	}
	level := "info"
	if warning != 0 {
		level = "warn"
	}
	raw := C.GoString(message)
	entry := journal.PlatformEntry(level, "ANDROID", raw)
	if text, stamp, ok := strings.Cut(raw, " @"); ok && strings.HasPrefix(text, "Android ") && strings.Contains(text, " process: ") {
		if ms, err := strconv.ParseInt(stamp, 10, 64); err == nil {
			entry.Time = utils.UTCTimestamp(time.UnixMilli(ms))
			entry.Level, entry.Message = "error", text+" · platform="+journal.PlatformName()
			entry.ClientID = "android-exit-" + stamp + "-" + strings.Fields(text)[1]
		}
	}
	application.RecordPlatformEvent(entry)
}

//export TungoAndroidStop
func TungoAndroidStop() {
	stateMu.Lock()
	defer stateMu.Unlock()
	if server != nil {
		cancelServer()
		server.Close()
		server = nil
		application = nil
		applicationDB.Close()
		applicationDB = nil
		releaseRuntime()
		releaseRuntime = nil
	}
}

//export TungoAndroidRestore
func TungoAndroidRestore() C.int {
	stateMu.Lock()
	defer stateMu.Unlock()
	if application != nil && application.RestoreInterrupted() {
		return 1
	}
	return 0
}

//export TungoAndroidDisconnect
func TungoAndroidDisconnect() {
	stateMu.Lock()
	defer stateMu.Unlock()
	if server != nil {
		application.Disconnect()
	}
}

func main() {}
