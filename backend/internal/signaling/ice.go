package signaling

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"encoding/base64"
	"errors"
	"net/netip"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

type iceConfig struct {
	stun, turn []string
	secret     string
}

type iceServer struct {
	URLs       []string `json:"urls"`
	Username   string   `json:"username,omitempty"`
	Credential string   `json:"credential,omitempty"`
}

var dnsName = regexp.MustCompile(`^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)*$`)

func validHost(u *url.URL) bool {
	if u.User != nil || strings.HasSuffix(u.Host, ":") {
		return false
	}
	if port := u.Port(); port != "" {
		n, err := strconv.ParseUint(port, 10, 16)
		if err != nil || n == 0 {
			return false
		}
	}
	name := u.Hostname()
	if ip, err := netip.ParseAddr(name); err == nil {
		return ip.Zone() == "" && ip.Is6() == strings.HasPrefix(u.Host, "[")
	}
	return len(name) <= 253 && dnsName.MatchString(name) && !strings.HasPrefix(u.Host, "[")
}

func endpoints(list string, relay bool) ([]string, error) {
	if list == "" {
		return nil, nil
	}
	invalid := errors.New("invalid PAM_STUN_URLS or PAM_TURN_URLS")
	urls := strings.Split(list, ",")
	if len(urls) > 8 || len(list) > 2048 {
		return nil, invalid
	}
	for i, raw := range urls {
		urls[i] = strings.TrimSpace(raw)
		scheme, rest, ok := strings.Cut(urls[i], ":")
		authority, query, hasQuery := strings.Cut(rest, "?")
		u, err := url.Parse("//" + authority)
		if !ok || err != nil || !validHost(u) || u.Host != authority {
			return nil, invalid
		}
		if relay {
			if scheme != "turn" && scheme != "turns" {
				return nil, invalid
			}
			if hasQuery && query != "transport=tcp" && !(scheme == "turn" && query == "transport=udp") {
				return nil, invalid
			}
		} else if scheme != "stun" || hasQuery {
			return nil, invalid
		}
	}
	return urls, nil
}

func iceSettings(cfg Config) (iceConfig, error) {
	stun, err := endpoints(cfg.STUNURLs, false)
	if err != nil {
		return iceConfig{}, err
	}
	turn, err := endpoints(cfg.TURNURLs, true)
	if err != nil {
		return iceConfig{}, err
	}
	if len(turn) > 0 && len(cfg.TURNSecret) < 32 || len(turn) == 0 && cfg.TURNSecret != "" {
		return iceConfig{}, errors.New("configure PAM_TURN_URLS and a PAM_TURN_SECRET of at least 32 bytes together")
	}
	return iceConfig{stun: stun, turn: turn, secret: cfg.TURNSecret}, nil
}

// Generate separate coturn REST credentials only once a receiver has proved
// possession of the invitation. The shared secret stays on the server.
func (c iceConfig) servers() []iceServer {
	var servers []iceServer
	if len(c.stun) > 0 {
		servers = append(servers, iceServer{URLs: c.stun})
	}
	if len(c.turn) > 0 {
		expires := time.Now().Add(10 * time.Minute).Unix()
		name := strconv.FormatInt(expires, 10) + ":" + rand.Text()
		mac := hmac.New(sha1.New, []byte(c.secret))
		mac.Write([]byte(name))
		servers = append(servers, iceServer{URLs: c.turn, Username: name, Credential: base64.StdEncoding.EncodeToString(mac.Sum(nil))})
	}
	return servers
}
