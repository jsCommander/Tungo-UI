// Package profiles implements import, validation and management of VPN profiles.
// Models live in models; persistence is provided by database.
package profiles

import (
	"cmp"
	"crypto/mlkem"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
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
		config, err := Decode(p.Configuration)
		if err != nil {
			items[i].Summary.Invalid = true
			continue
		}
		items[i].Summary = profileInfo(p.Summary.ID, p.Summary.Name, config)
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
			if p.Summary.Invalid {
				return vpn.Configuration{}, models.NewError("invalid_profile", "invalid stored profile")
			}
			return Decode(p.Configuration)
		}
	}
	return vpn.Configuration{}, models.NewError("profile_missing", "profile not found")
}

func (s *Profiles) Import(name string, raw []byte) (models.VPNProfileSummary, error) {
	config, err := Decode(raw)
	if err != nil {
		return models.VPNProfileSummary{}, err
	}
	name, err = profileName(name, profileInfo("", "", config).Endpoint)
	if err != nil {
		return models.VPNProfileSummary{}, err
	}
	var random [16]byte
	if _, err := rand.Read(random[:]); err != nil {
		return models.VPNProfileSummary{}, models.NewError("storage", "could not generate profile ID")
	}
	info := profileInfo(hex.EncodeToString(random[:]), name, config)
	p := storedProfile(info, raw, config)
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
	updated := s.items[index]
	if len(raw) != 0 {
		config, err := Decode(raw)
		if err != nil {
			return models.VPNProfileSummary{}, err
		}
		updated = storedProfile(profileInfo(id, name, config), raw, config)
	}
	name, err := profileName(name, cmp.Or(updated.Summary.Endpoint, updated.Summary.Name))
	if err != nil {
		return models.VPNProfileSummary{}, err
	}
	updated.Summary.Name = name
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
	key, err := mlkem.NewDecapsulationKey1024(config.ClientMLKEMPrivateKey)
	if err != nil || !slices.Equal(key.EncapsulationKey().Bytes(), config.ClientMLKEMPublicKey) {
		return config, models.NewError("invalid_keys", "client public and private keys do not match")
	}
	if _, err := mlkem.NewEncapsulationKey1024(config.ServerMLKEMPublicKey); err != nil {
		return config, models.NewError("invalid_profile", "invalid server public key")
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

func storedProfile(info models.VPNProfileSummary, raw []byte, config vpn.Configuration) models.VPNProfile {
	// Both public keys have a fixed size. Keep the unique index compact.
	h := sha256.New()
	h.Write(config.ClientMLKEMPublicKey)
	h.Write(config.ServerMLKEMPublicKey)
	return models.VPNProfile{Summary: info, Configuration: slices.Clone(raw), Identity: h.Sum(nil)}
}

func profileName(name, fallback string) (string, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		name = fallback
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
