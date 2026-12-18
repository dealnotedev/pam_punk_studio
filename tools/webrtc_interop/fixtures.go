package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// JSON uses base64 only in the fixture. DataChannel binary messages are raw.
type frame struct {
	From   string `json:"from"`
	Text   string `json:"text,omitempty"`
	Binary []byte `json:"binary,omitempty"`
}

type fixtures struct {
	frames []frame
}

func (f *fixtures) write(dir, offer, answer string) error {
	data, err := json.MarshalIndent(f.frames, "", "  ")
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	for name, content := range map[string][]byte{
		"offer.sdp":     []byte(sanitize(offer, 1)),
		"answer.sdp":    []byte(sanitize(answer, 2)),
		"transfer.json": append(data, '\n'),
	} {
		if err := os.WriteFile(filepath.Join(dir, name), content, 0644); err != nil {
			return err
		}
	}
	return nil
}

// Redact ephemeral values only after the real handshake. Preserve Pion line
// ordering, transport attributes and CRLF for the Dart parser fixtures.
func sanitize(sdp string, role int) string {
	ufrag := fmt.Sprintf("fixture%d", role)
	lines := strings.Split(sdp, "\r\n")
	for i, line := range lines {
		switch {
		case strings.HasPrefix(line, "o="):
			lines[i] = fmt.Sprintf("o=- %d 1 IN IP4 0.0.0.0", role)
		case strings.HasPrefix(line, "a=ice-ufrag:"):
			lines[i] = "a=ice-ufrag:" + ufrag
		case strings.HasPrefix(line, "a=ice-pwd:"):
			lines[i] = fmt.Sprintf("a=ice-pwd:publicTestCredential000%d", role)
		case strings.HasPrefix(line, "a=fingerprint:"):
			lines[i] = "a=fingerprint:sha-256 " + strings.TrimSuffix(strings.Repeat(fmt.Sprintf("%02X:", role), 32), ":")
		case strings.HasPrefix(line, "a=candidate:"):
			fields := strings.Fields(line)
			fields[5] = fmt.Sprint(49000 + role)
			for j := 8; j+1 < len(fields); j += 2 {
				if fields[j] == "ufrag" {
					fields[j+1] = ufrag
				}
			}
			lines[i] = strings.Join(fields, " ")
		}
	}
	return strings.Join(lines, "\r\n")
}
