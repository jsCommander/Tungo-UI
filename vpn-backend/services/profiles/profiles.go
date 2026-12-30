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
	"unicode"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
	"tungo/vpn"
)

const MaxImportBytes = 1024 * 1024

// MaxSessionBytes includes routes added by the backend after profile import.
const MaxSessionBytes = 4 << 20

type Profiles struct {
	db      *database.Database
	Changes *events.Topic[[]models.VPNProfileSummary]
}

func New(db *database.Database) (*Profiles, error) {
	items, err := db.ProfileSummaries()
	if err != nil {
		return nil, err
	}
	// Refresh legacy summaries once, so publishing traffic changes never reads keys.
	for _, item := range items {
		p, err := db.Profile(item.ID)
		if err != nil {
			return nil, err
		}
		config, err := Decode(p.Configuration)
		if err != nil {
			if p.Summary.Invalid {
				continue
			}
			p.Identity = []byte("invalid:" + p.Summary.ID)
		} else {
			info := profileInfo(p.Summary.ID, p.Summary.Name, config)
			if info == p.Summary {
				continue
			}
			p = storedProfile(info, p.Configuration, config)
		}
		if err := db.UpdateProfile(p.Summary.ID, func(row *models.VPNProfile) error {
			*row = p
			return nil
		}); err != nil {
			return nil, err
		}
	}
	return &Profiles{db: db}, nil
}

func (s *Profiles) Summaries() ([]models.VPNProfileSummary, error) {
	return s.db.ProfileSummaries()
}

func storedConfig(raw []byte) (vpn.Configuration, error) {
	config, err := Decode(raw)
	if err != nil {
		return vpn.Configuration{}, models.NewError("invalid_profile", "invalid stored profile")
	}
	return config, nil
}

func (s *Profiles) Configuration(id string) (vpn.Configuration, error) {
	p, err := s.db.Profile(id)
	if err != nil {
		return vpn.Configuration{}, err
	}
	return storedConfig(p.Configuration)
}

func (s *Profiles) BeginSession(record *models.VPNSessionRecord) (vpn.Configuration, error) {
	var config vpn.Configuration
	err := s.db.BeginSession(record, func(raw []byte) error {
		var err error
		config, err = storedConfig(raw)
		return err
	})
	return config, err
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
	if err := s.db.InsertProfile(p); err != nil {
		return models.VPNProfileSummary{}, err
	}
	s.Changes.Refresh()
	return info, nil
}

func (s *Profiles) Update(id, name string, raw []byte) (models.VPNProfileSummary, error) {
	var updated models.VPNProfile
	if len(raw) != 0 {
		config, err := Decode(raw)
		if err != nil {
			return models.VPNProfileSummary{}, err
		}
		updated = storedProfile(profileInfo(id, name, config), raw, config)
	}
	err := s.db.UpdateProfile(id, func(row *models.VPNProfile) error {
		if len(raw) == 0 {
			updated = *row
		}
		label, err := profileName(name, cmp.Or(updated.Summary.Endpoint, updated.Summary.Name))
		if err != nil {
			return err
		}
		updated.Summary.Name = label
		*row = updated
		return nil
	})
	if err == nil {
		s.Changes.Refresh()
	}
	return updated.Summary, err
}

func (s *Profiles) Delete(id string) (string, error) {
	name, err := s.db.DeleteProfile(id)
	if err == nil {
		s.Changes.Refresh()
	}
	return name, err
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
