//go:build android

package main

/*
#include <stdlib.h>
void platform_foreground(int active);
void platform_state(const char *state);
int platform_initialize(void);
*/
import "C"

import (
	"context"
	"errors"
	"net"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
	"unsafe"

	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/utils"
)

var stateMu sync.Mutex
var server *httpapi.Server
var application *httpapi.Application
var platformDone chan bool
var releaseRuntime func()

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
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		unlock()
		return 0
	}
	journal.SilenceCoreLogs()
	// Ordinary lookups use Android's resolver. Probes select the VPN network explicitly.
	net.DefaultResolver = &net.Resolver{PreferGo: false}
	s, err := httpapi.New(path, Runner{}, false)
	if err != nil {
		l.Close()
		unlock()
		return 0
	}
	s.ConfigurePlatform(initializePlatform)
	s.ConfigureUpdates(filepath.Dir(path), true)
	cleanup, err := utils.WriteTungoInstanceLockInfo(path, s.InstanceLockInfo(l))
	if err != nil {
		s.Close()
		l.Close()
		unlock()
		return 0
	}
	server = s
	releaseRuntime = func() {
		cleanup()
		unlock()
	}
	go func() { _ = s.Serve(context.Background(), l) }()
	return 1
}

// The Android looper owns receiver registration and sticky recovery. It can
// already record diagnostics, but HTTP commands still wait for the first view.
func initializePlatform(ctx context.Context, app *httpapi.Application) error {
	app.EnableRecovery()
	done := make(chan bool, 1)
	stateMu.Lock()
	if server == nil || ctx.Err() != nil {
		stateMu.Unlock()
		return context.Canceled
	}
	application, platformDone = app, done
	stateMu.Unlock()
	if C.platform_initialize() != 0 {
		select {
		case ok := <-done:
			if ok {
				return nil
			}
		case <-ctx.Done():
		}
	}
	stateMu.Lock()
	application, platformDone = nil, nil
	stateMu.Unlock()
	return errors.New("Android platform initialization failed")
}

//export TungoAndroidPlatformReady
func TungoAndroidPlatformReady(ok C.int) {
	stateMu.Lock()
	defer stateMu.Unlock()
	if platformDone != nil {
		platformDone <- ok != 0
		platformDone = nil
	}
}

//export TungoAndroidEvent
func TungoAndroidEvent(message *C.char, warning C.int, origin *C.char) {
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
	entry.Origin = C.GoString(origin)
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
	s, release := server, releaseRuntime
	server, application, releaseRuntime, platformDone = nil, nil, nil, nil
	stateMu.Unlock()
	// Close cancels the startup worker, which may be waiting for this looper.
	if s != nil {
		s.Close()
		release()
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
	if application != nil {
		application.Disconnect()
	}
}

func main() {}
