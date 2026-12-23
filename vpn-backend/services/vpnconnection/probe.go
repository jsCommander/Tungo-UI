package vpnconnection

import (
	"encoding/json"
	"errors"
	"io"
	"net"
	"time"
)

// ServiceVersion is set by the desktop packager for both ends of the probe.
var ServiceVersion = "development"

const probe = `"tungo-service-version"`
const connect = `"tungo-service-connect"`

// AnswerProbe runs after peer authentication, before decoding a VPN profile.
func AnswerProbe(c net.Conn, raw json.RawMessage) (bool, error) {
	if string(raw) != probe {
		return false, nil
	}
	_ = c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	return true, json.NewEncoder(c).Encode(ServiceVersion)
}

func ProbeService(c net.Conn) error {
	defer c.Close()
	return checkVersion(c, probe)
}

// BeginSession verifies the service on the same connection that will carry the profile.
func BeginSession(c net.Conn) error {
	return checkVersion(c, connect)
}

func checkVersion(c net.Conn, request string) error {
	if err := c.SetDeadline(time.Now().Add(8 * time.Second)); err != nil {
		return err
	}
	if _, err := io.WriteString(c, request+"\n"); err != nil {
		return err
	}
	var version string
	if err := json.NewDecoder(io.LimitReader(c, 128)).Decode(&version); err != nil {
		return err
	}
	if version != ServiceVersion {
		return errors.New("tunnel service version mismatch")
	}
	return c.SetDeadline(time.Time{})
}

// ReadSession handles the installer's standalone probe or a versioned connection.
func ReadSession(c net.Conn, dec *json.Decoder) (json.RawMessage, error) {
	var raw json.RawMessage
	if err := dec.Decode(&raw); err != nil {
		return nil, err
	}
	if handled, err := AnswerProbe(c, raw); handled {
		return nil, err
	}
	if string(raw) != connect {
		return nil, errors.New("missing tunnel service handshake")
	}
	if err := json.NewEncoder(c).Encode(ServiceVersion); err != nil {
		return nil, err
	}
	err := dec.Decode(&raw)
	return raw, err
}
