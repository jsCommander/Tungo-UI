package main

import (
	"os"

	"tungo-app/platforms/windows"
	"tungo-app/vpn-backend/services/journal"
)

func main() {
	journal.SilenceCoreLogs()
	if len(os.Args) >= 2 {
		switch os.Args[1] {
		case "--install-service", "--service", "--stop-service", "--remove-service", "--check-service":
			owner := ""
			if len(os.Args) == 3 {
				owner = os.Args[2]
			}
			if windows.ServiceCommand(os.Args[1], owner) != nil {
				os.Exit(1)
			}
			return
		}
	}
	os.Exit(1)
}
