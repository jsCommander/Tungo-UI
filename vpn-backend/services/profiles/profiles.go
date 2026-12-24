// Package profiles implements import, validation and management of VPN profiles.
// Models live in models; persistence is provided by database.
package profiles

import (
	"cmp"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"sync"
	"unicode"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

const MaxImportBytes = 1024 * 1024

// MaxSessionBytes includes routes added by the backend after profile import.
const MaxSessionBytes = 4 << 20

type Profiles struct {
	mu    sync.RWMutex
	db    *database.Database
	items []models.VPNProfile
}

func New(db *database.Database) (*Profiles, error) {
	items, err := db.Profiles()
	if err != nil {
		return nil, err
	}
	for i, p := range items {
		raw, err := json.Marshal(p.Configuration)
		if err != nil {
			return nil, models.NewError("storage_corrupt", "invalid stored profile")
		}
		config, err := Decode(raw)
		if err != nil {
			return nil, models.NewError("storage_corrupt", "invalid stored profile")
		}
		items[i] = models.VPNProfile{Summary: profileInfo(p.Summary.ID, p.Summary.Name, config), Configuration: config}
	}
	return &Profiles{db: db, items: items}, nil
}

func (s *Profiles) List() []models.VPNProfileSummary {
	s.mu.RLock()
	defer s.mu.RUnlock()
	result := make([]models.VPNProfileSummary, 0, len(s.items))
	for _, p := range s.items {
		result = append(result, p.Summary)
	}
	return result
}

func (s *Profiles) Configuration(id string) (vpn.Configuration, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, p := range s.items {
		if p.Summary.ID == id {
			// Callers receive their own keys/settings slices, not mutable storage.
			raw, err := json.Marshal(p.Configuration)
			if err != nil {
				return vpn.Configuration{}, models.NewError("storage", "could not decode stored profile")
			}
			return vpn.Decode(raw)
		}
	}
	return vpn.Configuration{}, models.NewError("profile_missing", "profile not found")
}

func (s *Profiles) Import(name string, raw []byte) (models.VPNProfileSummary, error) {
	config, err := Decode(raw)
	if err != nil {
		return models.VPNProfileSummary{}, err
	}
	name, err = profileName(name, config)
	if err != nil {
		return models.VPNProfileSummary{}, err
	}
	var random [16]byte
	if _, err := rand.Read(random[:]); err != nil {
		return models.VPNProfileSummary{}, models.NewError("storage", "could not generate profile ID")
	}
	info := profileInfo(hex.EncodeToString(random[:]), name, config)
	p := models.VPNProfile{Summary: info, Configuration: config}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.db.InsertProfile(p); err != nil {
		return models.VPNProfileSummary{}, err
	}
	s.items = append(s.items, p)
	return info, nil
}

func (s *Profiles) Update(id, name string, raw []byte) (models.VPNProfileSummary, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	index := slices.IndexFunc(s.items, func(p models.VPNProfile) bool { return p.Summary.ID == id })
	if index == -1 {
		return models.VPNProfileSummary{}, models.NewError("profile_missing", "profile not found")
	}
	config := s.items[index].Configuration
	var err error
	if len(raw) != 0 {
		config, err = Decode(raw)
		if err != nil {
			return models.VPNProfileSummary{}, err
		}
	}
	name, err = profileName(name, config)
	if err != nil {
		return models.VPNProfileSummary{}, err
	}
	updated := models.VPNProfile{Summary: profileInfo(id, name, config), Configuration: config}
	if err := s.db.UpdateProfile(updated); err != nil {
		return models.VPNProfileSummary{}, err
	}
	s.items[index] = updated
	return updated.Summary, nil
}

func (s *Profiles) Delete(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.db.DeleteProfile(id); err != nil {
		return err
	}
	s.items = slices.DeleteFunc(s.items, func(p models.VPNProfile) bool { return p.Summary.ID == id })
	return nil
}

// Decode applies the application's profile-import policy to the public API.
func Decode(raw []byte) (vpn.Configuration, error) {
	if len(raw) > MaxImportBytes {
		return vpn.Configuration{}, models.NewError("import_size", "profile exceeds 1 MiB")
	}
	return DecodeSession(raw)
}

// DecodeSession validates a configuration received by the tunnel helper.
func DecodeSession(raw []byte) (vpn.Configuration, error) {
	if len(raw) > MaxSessionBytes {
		return vpn.Configuration{}, models.NewError("import_size", "tunnel configuration exceeds 4 MiB")
	}
	config, err := vpn.Decode(raw)
	if err != nil {
		return config, models.NewError("invalid_profile", "invalid TunGo configuration")
	}
	settings := profileSettings(&config)
	if settings == nil {
		return config, models.NewError("unsupported_transport", "only WSS, UDP and TCP profiles are supported")
	}
	for _, resolvers := range [][]string{settings.DNSv4, settings.DNSv6} {
		for i, raw := range resolvers {
			address, err := netip.ParseAddr(strings.TrimSpace(raw))
			if err != nil || address.Zone() != "" {
				return config, models.NewError("invalid_dns", "DNS server must be an IP address without a zone ID")
			}
			resolvers[i] = address.String()
		}
	}
	key, err := ecdh.X25519().NewPrivateKey(config.ClientPrivateKey)
	if err != nil || !slices.Equal(key.PublicKey().Bytes(), config.ClientPublicKey) {
		return config, models.NewError("invalid_keys", "client public and private keys do not match")
	}
	return config, nil
}

func profileSettings(config *vpn.Configuration) *vpn.Settings {
	switch config.Protocol {
	case vpn.WSS:
		return &config.WSSettings
	case vpn.UDP:
		return &config.UDPSettings
	case vpn.TCP:
		return &config.TCPSettings
	default:
		return nil
	}
}

func profileName(name string, config vpn.Configuration) (string, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		name = profileInfo("", "", config).Endpoint
	}
	if len([]rune(name)) > 80 || strings.IndexFunc(name, unicode.IsControl) >= 0 {
		return "", models.NewError("name", "profile name exceeds 80 characters or contains control characters")
	}
	return name, nil
}

func profileInfo(id, name string, c vpn.Configuration) models.VPNProfileSummary {
	settings := profileSettings(&c)
	server := settings.Server
	host := cmp.Or(server.Domain, server.IPv4, server.IPv6)
	transport := strings.ToLower(c.Protocol.String())
	endpoint := transport + "://" + net.JoinHostPort(host, strconv.Itoa(settings.Port))
	if c.Protocol == vpn.WSS {
		endpoint += "/ws"
	}
	return models.VPNProfileSummary{ID: id, Name: name, Endpoint: endpoint, Transport: transport}
}
