package telemetry

import "golang.org/x/sys/unix"

func deviceInfo() (string, string) {
	v, _ := unix.Sysctl("kern.osproductversion")
	return v, ""
}
