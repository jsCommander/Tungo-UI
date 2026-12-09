// Package savedconfigs owns saved VPN configurations and their display names.
package savedconfigs

import (
	"crypto/ecdh"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"unicode"

	"tungo-app/vpn-backend/failure"
	clientconfig "tungo/vpn"
)

const MaxImportBytes = 1024 * 1024

type Info struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Endpoint  string `json:"endpoint"`
	Transport string `json:"transport"`
}

type savedProfile struct {
	Info   Info                       `json:"info"`
	Config clientconfig.Configuration `json:"configuration"`
}

type profileFile struct {
	Version  int            `json:"version"`
	Profiles []savedProfile `json:"profiles"`
}

type Store struct {
	directory string
	profiles  []savedProfile
}

func Open(directory string) (*Store, error) {
	if err := os.MkdirAll(directory, 0700); err != nil {
		return nil, failure.New("storage", "Не удалось открыть хранилище профилей.")
	}
	info, err := os.Lstat(directory)
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return nil, failure.New("storage", "Хранилище профилей должно быть обычным каталогом.")
	}
	if err := protectStorageDirectory(directory); err != nil {
		return nil, failure.New("storage", "Не удалось защитить хранилище профилей.")
	}
	s := &Store{directory: directory, profiles: []savedProfile{}}
	path := filepath.Join(directory, "profiles.json")
	if info, err := os.Lstat(path); err == nil && (!info.Mode().IsRegular() || !privateProfileFile(info)) {
		return nil, failure.New("storage", "Небезопасные права файла профилей. Требуется доступ только владельцу (0600).")
	} else if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, failure.New("storage", "Не удалось прочитать профили.")
	}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return s, nil
	}
	if err != nil {
		return nil, failure.New("storage", "Не удалось прочитать профили.")
	}
	var file profileFile
	if json.Unmarshal(data, &file) != nil || file.Version != 1 {
		return nil, failure.New("storage_corrupt", "Хранилище профилей повреждено. Файл сохранён без изменений.")
	}
	ids := map[string]bool{}
	for _, p := range file.Profiles {
		if p.Info.ID == "" || ids[p.Info.ID] {
			return nil, failure.New("storage_corrupt", "Повреждены идентификаторы профилей.")
		}
		ids[p.Info.ID] = true
		raw, _ := json.Marshal(p.Config)
		config, err := Decode(raw)
		if err != nil {
			return nil, failure.New("storage_corrupt", "Сохранённый профиль повреждён. Исходный файл не изменён.")
		}
		p.Config = config
		p.Info = profileInfo(p.Info.ID, p.Info.Name, config)
		s.profiles = append(s.profiles, p)
	}
	return s, nil
}

func (s *Store) Directory() string { return s.directory }

func (s *Store) List() []Info {
	result := make([]Info, 0, len(s.profiles))
	for _, p := range s.profiles {
		result = append(result, p.Info)
	}
	return result
}

func (s *Store) Configuration(id string) (clientconfig.Configuration, error) {
	for _, p := range s.profiles {
		if p.Info.ID == id {
			return p.Config, nil
		}
	}
	return clientconfig.Configuration{}, failure.New("profile_missing", "Профиль не найден. Выберите другой профиль.")
}

func (s *Store) Import(name string, raw []byte) (Info, error) {
	config, err := Decode(raw)
	if err != nil {
		return Info{}, err
	}
	for _, p := range s.profiles {
		if slices.Equal(p.Config.ClientPublicKey, config.ClientPublicKey) && slices.Equal(p.Config.X25519PublicKey, config.X25519PublicKey) {
			return Info{}, failure.New("duplicate", "Этот профиль уже добавлен.")
		}
	}
	name = strings.TrimSpace(name)
	if name == "" {
		name = profileInfo("", "", config).Endpoint
	}
	if len([]rune(name)) > 80 || strings.IndexFunc(name, unicode.IsControl) >= 0 {
		return Info{}, failure.New("name", "Название должно содержать не более 80 символов без управляющих знаков.")
	}
	id, err := randomID()
	if err != nil {
		return Info{}, failure.New("storage", "Не удалось создать идентификатор профиля.")
	}
	info := profileInfo(id, name, config)
	next := append(slices.Clone(s.profiles), savedProfile{info, config})
	if err := s.save(next); err != nil {
		return Info{}, err
	}
	s.profiles = next
	return info, nil
}

func (s *Store) Delete(id string) error {
	i := slices.IndexFunc(s.profiles, func(p savedProfile) bool { return p.Info.ID == id })
	if i < 0 {
		return failure.New("profile_missing", "Профиль не найден.")
	}
	next := slices.Delete(slices.Clone(s.profiles), i, i+1)
	if err := s.save(next); err != nil {
		return err
	}
	s.profiles = next
	return nil
}

// Decode applies the graphical application's import policy on top of vpn.Decode.
func Decode(raw []byte) (clientconfig.Configuration, error) {
	if len(raw) > MaxImportBytes {
		return clientconfig.Configuration{}, failure.New("import_size", "Профиль превышает 1 МиБ.")
	}
	config, err := clientconfig.Decode(raw)
	if err != nil {
		return config, failure.New("invalid_profile", "Некорректный JSON TunGo: проверьте ClientID, ключи, адрес сервера и сетевые настройки.")
	}
	if config.Protocol != clientconfig.WSS {
		return config, failure.New("unsupported_transport", "Первая версия приложения поддерживает профили WSS.")
	}
	// scutil receives DNS addresses as tokens, not shell arguments. Reject zones
	// and normalize whitespace here before a profile crosses the privilege boundary.
	for _, resolvers := range [][]string{config.WSSettings.DNSv4, config.WSSettings.DNSv6} {
		for index, raw := range resolvers {
			address, err := netip.ParseAddr(strings.TrimSpace(raw))
			if err != nil || address.Zone() != "" {
				return config, failure.New("invalid_dns", "DNS должен содержать IP-адреса без zone ID.")
			}
			resolvers[index] = address.String()
		}
	}
	key, err := ecdh.X25519().NewPrivateKey(config.ClientPrivateKey)
	if err != nil || !slices.Equal(key.PublicKey().Bytes(), config.ClientPublicKey) {
		return config, failure.New("invalid_keys", "Открытый и закрытый ключи клиента не соответствуют друг другу.")
	}
	return config, nil
}

func profileInfo(id, name string, c clientconfig.Configuration) Info {
	host := c.WSSettings.Server.Domain
	if host == "" {
		host = c.WSSettings.Server.IPv4
	}
	if host == "" {
		host = c.WSSettings.Server.IPv6
	}
	endpoint := "wss://" + net.JoinHostPort(host, strconv.Itoa(c.WSSettings.Port)) + "/ws"
	return Info{id, name, endpoint, "wss"}
}

func (s *Store) save(profiles []savedProfile) error {
	data, err := json.Marshal(profileFile{1, profiles})
	if err != nil {
		return failure.New("storage", "Не удалось подготовить профили к сохранению.")
	}
	f, err := os.CreateTemp(s.directory, ".profiles-*")
	if err != nil {
		return failure.New("storage", "Не удалось сохранить профили.")
	}
	defer os.Remove(f.Name())
	err = f.Chmod(0600)
	if err == nil {
		_, err = f.Write(data)
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err == nil {
		err = closeErr
	}
	if err == nil {
		err = os.Rename(f.Name(), filepath.Join(s.directory, "profiles.json"))
	}
	if err != nil {
		return failure.New("storage", "Не удалось сохранить профили. Предыдущие данные не изменены.")
	}
	return nil
}

func randomID() (string, error) {
	var data [16]byte
	if _, err := rand.Read(data[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(data[:]), nil
}
