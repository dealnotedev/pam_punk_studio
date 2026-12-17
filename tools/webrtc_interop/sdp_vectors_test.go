// Inputs adapted from the MIT-licensed pion/sdp v3.0.20 tests.
// Copyright (c) 2026 The Pion community <https://pion.ly>
// See ../../packages/pam_punk_webrtc/THIRD_PARTY_NOTICES.md.

package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"os"
	"strings"
	"testing"

	"github.com/pion/sdp/v3"
)

var sdpVectorsOut = flag.String("sdp-vectors-out", "", "write generated SDP vectors to this file for review")

func TestSDPPipe(t *testing.T) {
	var in, out bytes.Buffer
	encoder := json.NewEncoder(&in)
	for _, input := range []string{"v=1\n", "v=0\no=- 1 1 IN\ns=\xff\nt=0 0\n"} {
		if err := encoder.Encode([]byte(input)); err != nil {
			t.Fatal(err)
		}
	}
	if err := runSDP(&in, &out); err != nil {
		t.Fatal(err)
	}
	bad, err := out.ReadString('\n')
	if err != nil || bad != "null\n" {
		t.Fatalf("Expected a null result for invalid SDP, got %q", bad)
	}
	var result struct {
		Wire   []byte
		Size   int
		Codecs map[uint8]string
	}
	if err := json.Unmarshal(out.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	const want = "v=0\r\no=- 1 1 IN IP4 0.0.0.0\r\ns=\xff\r\nt=0 0\r\n"
	if string(result.Wire) != want || result.Size != len(want) || result.Codecs[0] != "0 PCMU/8000/ () []" {
		t.Fatalf("Unexpected SDP result %+v", result)
	}
}

type sdpVector struct {
	Name  string `json:"name,omitempty"`
	Input string `json:"input"`
	Valid bool   `json:"valid"`
	Wire  string `json:"wire,omitempty"`
	Size  int    `json:"size,omitempty"`
}

type codecVectors struct {
	Input     string           `json:"input"`
	Map       map[uint8]string `json:"map"`
	Requested []int            `json:"requested"`
	Selected  []string         `json:"selected"`
}

// Run the real parser against the original bytes, including empty inputs,
// unusual whitespace and missing final newlines. Never normalize before
// recording either acceptance or the canonical serialization.
func TestPionSDPVectors(t *testing.T) {
	var vectors struct {
		Sessions   []sdpVector  `json:"sessions"`
		Directions []sdpVector  `json:"directions"`
		ExtMaps    []sdpVector  `json:"extmaps"`
		JSEP       string       `json:"jsep"`
		Codecs     codecVectors `json:"codecs"`
	}
	addSDPInputs(func(name, input string) {
		var desc sdp.SessionDescription
		vector := sdpVector{Name: name, Input: input}
		if err := desc.UnmarshalString(input); err == nil {
			vector.Valid = true
			vector.Wire = marshalSDP(t, &desc)
			// MarshalSize is a separate API. It differs from the wire length
			// when Pion appends a space after a protocol with no formats.
			vector.Size = desc.MarshalSize()
		}
		vectors.Sessions = append(vectors.Sessions, vector)
	})
	for _, input := range []string{"sendrecv", "recvonly", "sendonly", "inactive", "", "SendRecv", "sendonly ", "unknown"} {
		d, err := sdp.NewDirection(input)
		vectors.Directions = append(vectors.Directions, sdpVector{Input: input, Valid: err == nil, Wire: d.String()})
	}
	for _, input := range []string{
		"extmap:1 http://example.com/082005/ext.htm#ttime",
		"extmap:2/sendrecv http://example.com/082005/ext.htm#xmeta short",
		"extmap:257/sendrecv http://example.com/082005/ext.htm#xmeta short",
		"extmap:2/blorg http://example.com/082005/ext.htm#xmeta short",
		"a=extmap:3/sendonly " + sdp.SDESMidURI,
		"extmap:4/recvonly " + sdp.SDESRTPStreamIDURI,
		"extmap:5/inactive " + sdp.AudioLevelURI + " vad",
		"extmap:6 " + sdp.AudioLevelURI + " one two",
		"extmap:7/sendrecv/extra " + sdp.TransportCCURI,
		"extmap:8/ http://example.com/",
		"other:\t+009\t " + sdp.ABSSendTimeURI + "  ",
		"extmap:246 " + sdp.SDESRepairRTPStreamIDURI,
		"extmap:247 " + sdp.SDESMidURI,
		"extmap:0 " + sdp.SDESMidURI,
		"extmap:99999999999999999999 " + sdp.SDESMidURI,
		"extmap:1 http://example.com/%zz",
		"extmap:1", "extmap 1 example.com", "",
	} {
		var e sdp.ExtMap
		vector := sdpVector{Input: input}
		if err := e.Unmarshal(input); err == nil {
			vector.Valid = true
			vector.Wire = e.Marshal()
		}
		vectors.ExtMaps = append(vectors.ExtMaps, vector)
	}
	vectors.JSEP = buildJSEP(t)
	vectors.Codecs = buildCodecs(t)

	data, err := json.MarshalIndent(vectors, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	data = append(data, '\n')
	if *sdpVectorsOut != "" {
		if err := os.WriteFile(*sdpVectorsOut, data, 0644); err != nil {
			t.Fatal(err)
		}
		return
	}
	want, err := os.ReadFile("../../packages/pam_punk_webrtc/test/fixtures/pion/sdp.json")
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(data, bytes.ReplaceAll(want, []byte("\r\n"), []byte("\n"))) {
		t.Fatal("Pion SDP vectors changed. Regenerate with -sdp-vectors-out and review the diff.")
	}
}

func marshalSDP(t *testing.T, d *sdp.SessionDescription) string {
	t.Helper()
	wire, err := d.Marshal()
	if err != nil {
		t.Fatal(err)
	}
	return string(wire)
}

func buildJSEP(t *testing.T) string {
	t.Helper()
	desc, err := sdp.NewJSEPSessionDescription(true)
	if err != nil {
		t.Fatal(err)
	}
	// Pin only the random session ID and wall-clock version.
	desc.Origin.SessionID, desc.Origin.SessionVersion = 123, 456
	md := sdp.NewJSEPMediaDescription("audio", nil).
		WithValueAttribute("mid", "audio").
		WithPropertyAttribute("sendrecv").
		WithICECredentials("test", "publicTestCredential0001").
		WithFingerprint("sha-256", "CC:DD").
		WithCodec(111, "opus", 48000, 2, "minptime=10").
		WithCodec(0, "PCMU", 8000, 0, "").
		WithMediaSource(42, "source", "stream", "track").
		WithCandidate("1 1 UDP 2113667327 203.0.113.1 54400 typ host").
		WithTransportCCExtMap()
	desc.WithPropertyAttribute("ice-options").
		WithICETrickleAdvertised().
		WithICERenomination().
		WithICESped().
		WithFingerprint("sha-256", "AA:BB").
		WithValueAttribute("group", "BUNDLE audio").
		WithMedia(md)
	return marshalSDP(t, desc)
}

func buildCodecs(t *testing.T) codecVectors {
	t.Helper()
	// Include malformed attributes, static codecs, partial maps, competing
	// values and wildcard feedback spanning multiple media sections.
	input := "v=0\r\no=- 1 1 IN IP4 0.0.0.0\r\ns=-\r\nt=0 0\r\n" +
		"a=rtpmap:127 ignored/1\r\n" +
		"m=video 51372 RTP/AVP 120 121 126 97 98\r\n" +
		"a=fmtp:126 profile-level-id=42e01f;level-asymmetry-allowed=1;packetization-mode=1\r\n" +
		"a=fmtp:97 profile-level-id=42e01f;level-asymmetry-allowed=1\r\n" +
		"a=fmtp:98 profile-level-id=42e01e; packetization-mode=1\r\n" +
		"a=fmtp:120 max-fs=12288;max-fr=60\r\n" +
		"a=fmtp:121 max-fs=12288;max-fr=60\r\n" +
		"a=rtpmap:120 VP8/90000\r\na=rtpmap:121 VP9/90000\r\n" +
		"a=rtpmap:126 H264/90000\r\na=rtpmap:97 H264/90000\r\na=rtpmap:98 H264/90000\r\n" +
		"a=rtcp-fb:97 ccm fir\r\na=rtcp-fb:97 nack\r\na=rtcp-fb:97 nack pli\r\n" +
		"a=rtcp-fb:* transport-cc\r\na=rtcp-fb:* nack\r\n" +
		"m=audio 9 RTP/SAVPF 0 111\r\na=rtpmap:111 opus/48000/2\r\n" +
		"a=rtpmap:111 ignored/1234/3\r\na=rtpmap:0 ignored/32000\r\n" +
		"a=rtpmap:256 overflow/1\r\na=rtpmap:100 Bad/4294967296\r\na=rtpmap:101  Bad/8000\r\n" +
		"a=rtpmap:102 NoClock\r\na=fmtp:103 first\r\na=fmtp:103 second\r\n" +
		"a=rtcp-fb:104 nack\r\na=rtcp-fb:104 nack\r\na=rtcp-fb:* transport-cc\r\n"
	var d sdp.SessionDescription
	if err := d.Unmarshal([]byte(input)); err != nil {
		t.Fatal(err)
	}
	v := codecVectors{Input: input, Map: make(map[uint8]string)}
	for id, codec := range d.GetCodecMap() {
		v.Map[id] = codec.String()
	}
	requested := []uint8{111, 97, 0, 255, 9, 97, 104}
	for _, id := range requested {
		v.Requested = append(v.Requested, int(id)) // []uint8 would encode as base64.
	}
	selected, err := d.GetCodecsForPayloadTypes(requested)
	if err != nil {
		t.Fatal(err)
	}
	for _, codec := range selected {
		v.Selected = append(v.Selected, codec.String())
	}
	return v
}

// Reuse the 29 inputs of pion/sdp's TestRoundTrip, then exercise the same
// exported API at field, state transition and integer boundaries.
func addSDPInputs(add func(name, raw string)) {
	const (
		base       = "v=0\r\no=jdoe 2890844526 2890842807 IN IP4 10.47.16.5\r\ns=SDP Seminar\r\n"
		info       = "i=A Seminar on the session description protocol\r\n"
		uri        = "u=http://www.example.com/seminars/sdp.pdf\r\n"
		email      = "e=j.doe@example.com (Jane Doe)\r\n"
		phone      = "p=+1 617 555-6011\r\n"
		connection = "c=IN IP4 224.2.17.12/127\r\n"
		bandwidth  = "b=X-YZ:128\r\nb=AS:12345\r\n"
		time1      = "t=2873397496 2873404696\r\n"
		time2      = "t=3034423619 3042462419\r\n"
		repeat     = "r=604800 3600 0 90000\r\n"
		zones      = "z=2882844526 -3600 2898848070 0\r\n"
		key        = "k=prompt\r\n"
		candidate  = "a=candidate:0 1 UDP 2113667327 203.0.113.1 54400 typ host\r\n"
		video      = "m=video 51372 RTP/AVP 99\r\n"
		title      = "i=Vivamus a posuere nisl\r\n"
		address    = "c=IN IP4 203.0.113.1\r\n"
		rtpmap     = "a=rtpmap:99 h263-1998/90000\r\n"
		timed      = base + time1
		media      = timed + video + "m=audio 54400 RTP/SAVPF 0 96\r\nm=message 5028 TCP/MSRP *\r\n"
	)
	add("SessionInformationSDPLFOnly", strings.ReplaceAll(base+info+time2, "\r\n", "\n"))
	add("SessionInformationSDPExtraCRLF", strings.ReplaceAll(base, "s=", "\r\ns=")+"\r\n"+info+"\r\n"+time2+"\r\n")
	add("SessionInformation", base+info+time2)
	add("URI", base+uri+time2)
	add("EmailAddress", base+email+time2)
	add("PhoneNumber", base+phone+time2)
	add("RepeatTimesSDPExtraCRLF", timed+repeat+"r=259200 7200 0 75600\r\n\r\n")
	add("SessionConnectionInformation", base+connection+time2)
	add("SessionBandwidth", base+bandwidth+time2)
	add("SessionEncryptionKey", timed+key)
	add("SessionEncryptionKeyExtraCRLF", timed+key+"\r\n")
	add("SessionAttributes", timed+"a=rtpmap:96 opus/48000\r\n")
	add("TimeZonesSDP2ExtraCRLF", timed+zones+"\r\n")
	add("MediaName", media)
	add("MediaNameExtraCRLF", media+"\r\n")
	add("MediaTitle", media+title)
	add("MediaConnectionInformation", media+address)
	add("MediaConnectionInformationExtraCRLF", media+address+"\r\n")
	add("MediaDescriptionOutOfOrder", media+rtpmap+candidate+address+title)
	add("MediaBandwidth", media+bandwidth+"b=TIAS:12345\r\nb=RS:12345\r\nb=RR:12345\r\n")
	add("MediaEncryptionKey", media+key)
	add("MediaEncryptionKeyExtraCRLF", media+key+"\r\n")
	add("MediaAttributes", media+rtpmap+candidate+"a=rtcp-fb:97 ccm fir\r\na=rtcp-fb:97 nack\r\na=rtcp-fb:97 nack pli\r\n")
	add("CanonicalUnmarshal", base+info+uri+email+phone+connection+bandwidth+time1+time2+repeat+zones+key+
		candidate+"a=recvonly\r\nm=audio 49170 RTP/AVP 0\r\n"+title+address+"b=X-YZ:128\r\n"+key+"a=sendrecv\r\n"+video+rtpmap)
	add("MediaBfcpSDP", timed+"m=application 3238 UDP/BFCP *\r\na=sendrecv\r\na=setup:actpass\r\na=connection:new\r\na=floorctrl:c-s\r\n")
	add("MediaCubeSDP", timed+"m=application 2455 UDP/UDT/IX *\r\na=ixmap:0 ping\r\na=ixmap:2 xccp\r\n")
	add("MediaTCPMRCPv2", timed+"m=application 1544 TCP/MRCPv2 1\r\n")
	add("MediaTCPTLSMRCPv2", timed+"m=application 1544 TCP/TLS/MRCPv2 1\r\n")
	add("MediaFEC", timed+"m=application 50178 UDP/FEC *\r\na=fec-repair-flow:encoding-id=8; fssi=E:1234,S:0,m:7\r\na=repair-window:500ms\r\n")

	// Parser acceptance is distinct from validating an actual WebRTC offer.
	add("empty", "")
	add("version only", "v=0\n")
	add("missing version", "o=- 1 2 IN IP4 0.0.0.0\r\n")
	add("bad version", "v=1\r\n")
	add("version syntax", "v=a\r\n")
	add("wrong delimiter", "v:0\r\n")
	add("wrong second field", "v=0\ns=-\n")
	add("wrong third field", "v=0\no=- 1 1 IN\nt=0 0\n")
	add("missing time", base)
	add("CR only", strings.ReplaceAll(timed, "\r\n", "\r"))
	add("leading blank lines and tabs", "\r\n\nv=0\no=-\t1  \t2 IN IP4 0.0.0.0\r\ns=-\nt=0\t0\n")
	add("zero at EOF", base+"t=0 0")
	add("positive at EOF", base+"t=0 1")
	add("line at EOF", timed+"a=sendrecv")
	add("media at EOF", timed+"m=audio 9 RTP/AVP 0")
	add("blank name and absent address", "v=0\r\no=0 0 0 IN IP4 0\r\ns=\r\nc=IN IP4\r\nt=0 0\r\n")
	add("UTF-8 sizes and URI", base+"i=Café Δ\r\nu=https://example.org/my file\r\n"+time1+"a=label:東京\r\n")
	add("bad URI", base+"u=http://example.org/%zz\r\n"+time1)
	for _, origin := range []string{
		"- 1001 1 IN", "- 1001 1 IN IP4", "- 1001 1 IN IP6", "- 1001 1 IN IP4 ",
		"- 1 1 IN IP6 2001:db8::20", "- 1001 1 INVALID IP4 10.0.0.1", "- 1001 1 IN INVALID 10.0.0.1",
		"", "user", "user 1001 1", "user x 1 IN", "user 0 -1 IN",
		"- 18446744073709551615 9223372036854775808 IN", "- 18446744073709551616 1 IN",
	} {
		add("origin ["+origin+"]", "v=0\r\no="+origin+"\r\ns=Test\r\nt=0 0\r\n")
	}
	for _, field := range []string{
		"c=BAD IP4 0", "c=IN BAD 0", "c=IN IP6 ff15::101/3",
		"b=CT:0", "b=X-extra:18446744073709551615", "b=TIAS:18446744073709551616",
		"b=AS:", "b=AS:1:2", "b=BAD:42", "b=RR:-1", "a=before-time", "r=1 1 0",
	} {
		add("session "+field, base+field+"\r\n"+time1)
	}
	add("late email", base+phone+email+time1)
	add("late connection", base+bandwidth+connection+time1)
	add("repeated email", base+email+email+time1)
	add("late session key", timed+candidate+key)
	add("second zone", timed+zones+zones)
	add("time after zone", timed+zones+time2)
	add("invalid start", base+"t=-1 0\r\n")
	add("invalid stop", base+"t=0 NTP\r\n")
	add("uint64 times", base+"t=9223372036854775808 18446744073709551615\r\n")
	for _, field := range []string{
		"r=", "r=1", "r=1 2", "r=3d 2h 0 21h", "r=90m 3s +1 -20s", "r=2882844526 -1h 2898848070 0",
		"r=5 2x 3", "r=1 2 wrong", "r=9223372036854775808 1", "z=not-time -1h", "z=1 bad", "z=1 2h 3",
		"z=2882844526 -1h 2898848070 30m", "a=empty:", "a=:leading", "a=", "x=unsupported",
		"m=bogus 9 RTP/AVP 0", "m=audio 9 BAD 0", "m=video 9 RTP//AVP 99", "m=audio 9 RTP/AVP",
		"m=text 9 RTP/AVPF 98", "m=video 9 RTP/SAVP 99", "m=application 9 UDP/DTLS/SCTP webrtc-datachannel",
	} {
		add("timed "+field, timed+field+"\r\n")
	}
	for _, port := range []string{"-1", "0", "65535", "65536", "---", "49170/2", "9/abc", "9/-1", "9/2/3", "+09"} {
		add("port "+port, timed+"m=video "+port+" RTP/AVP 99\r\n")
	}
	add("repeat with units", timed+repeat+"r=3d 2h 0 21h\r\n")
	add("repeated attributes and embedded colons", timed+"a=foo:1\r\na=foo:2\r\na=bar:a:b:c\r\n"+video+"a=foo:3\r\n")
	add("invalid media connection", timed+video+"c=IN BAD 0\r\n")
	add("invalid media bandwidth", timed+video+"b=AS:nope\r\n")
	add("session field in media", timed+video+phone)
	add("media replacements", timed+video+title+address+key+rtpmap+bandwidth+"c=IN IP6 ::\r\ni=new\r\nk=clear:test\r\n")
}
