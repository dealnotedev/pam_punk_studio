package main

import (
	"bufio"
	"encoding/json"
	"io"

	"github.com/pion/sdp/v3"
)

// Test-only pipe. Never submit real credentials or log real descriptions.
func runSDP(in io.Reader, out io.Writer) error {
	lines := bufio.NewScanner(in)
	encoder := json.NewEncoder(out)
	for lines.Scan() {
		var input []byte
		if err := json.Unmarshal(lines.Bytes(), &input); err != nil {
			return err
		}
		var session sdp.SessionDescription
		if err := session.Unmarshal(input); err != nil {
			if err := encoder.Encode(nil); err != nil {
				return err
			}
			continue
		}
		wire, err := session.Marshal()
		if err != nil {
			return err
		}
		codecs := map[uint8]string{}
		for pt, codec := range session.GetCodecMap() {
			codecs[pt] = codec.String()
		}
		if err := encoder.Encode(map[string]any{
			"wire": wire, "size": session.MarshalSize(), "codecs": codecs,
		}); err != nil {
			return err
		}
	}
	return lines.Err()
}
