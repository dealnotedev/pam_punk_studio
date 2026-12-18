package signaling

import (
	"testing"
	"time"
)

const statsFrame = `{"type":"stats","sample":{"ms":0,"pairIn":2147483647}}`

func TestStatsDecoder(t *testing.T) {
	m, ok := parse([]byte(statsFrame))
	if !ok || len(m.Sample) != 2 || m.Sample["pairIn"] != 2147483647 {
		t.Fatal("expected bounded counters")
	}
	for _, sample := range []string{
		`{}`, `null`, `42`, `[]`, `{"address":1}`, `{"MS":1}`,
		`{"ms":null}`, `{"ms":false}`, `{"ms":"1"}`, `{"ms":[]}`, `{"ms":{"ms":1}}`,
		`{"ms":1.1}`, `{"ms":1e1}`, `{"ms":-1}`, `{"ms":2147483648}`,
		`{"ms":0,"ms":1}`, `{"ms":0,"\u006ds":1}`,
	} {
		if _, ok := parse([]byte(`{"type":"stats","sample":` + sample + `}`)); ok {
			t.Errorf("accepted invalid sample %s", sample)
		}
	}
	for _, frame := range []string{
		`{"type":"createStats"}`, `{"type":"createStats","version":1,"sample":{"ms":1}}`,
		`{"type":"join","version":1,"sdp":"v=0","sample":{"ms":1}}`,
		`{"type":"stats","sample":{"ms":0},"sample":{"ms":1}}`,
		`{"type":"stats","sample":{"ms":0},"sdp":"v=0"}`,
	} {
		if _, ok := parse([]byte(frame)); ok {
			t.Errorf("accepted invalid frame %s", frame)
		}
	}
}

func statsPair(t *testing.T) (socket, socket) {
	t.Helper()
	f := serve(t, Config{})
	pc, phone := f.connect(false), f.connect(true)
	pc.send(`{"type":"createStats","version":1}`)
	created := pc.read("created")
	ticket := created["ticket"].(string)
	phone.prepare(ticket)
	phone.read("prepared")
	phone.join(ticket)
	pc.read("offer")
	pc.send(`{"type":"answer","sdp":"v=0"}`)
	phone.read("answer")
	phone.send(`{"type":"applied"}`)
	for _, c := range []socket{pc, phone} {
		if paired := c.read("paired"); paired["stats"] != true || len(paired) != 2 {
			t.Fatal("missing diagnostic flag")
		}
	}
	return pc, phone
}

func TestStatsRelayBound(t *testing.T) {
	pc, phone := statsPair(t)
	for n := 0; n < maxSamples; n++ {
		phone.send(statsFrame)
		m := pc.read("stats")
		sample := m["sample"].(map[string]any)
		if len(m) != 2 || len(sample) != 2 || sample["ms"] != float64(0) || sample["pairIn"] != float64(2147483647) {
			t.Fatal("unexpected stats reply")
		}
	}
	phone.send(statsFrame)
	pc.reject("protocol")
	phone.reject("protocol")
}

func TestStatsRequirePairedBrowserAndDiagnosticInvitation(t *testing.T) {
	f := serve(t, Config{})
	browser := f.connect(true)
	browser.send(`{"type":"createStats","version":1}`)
	browser.reject("protocol")
	pc, phone := f.connect(false), f.connect(true)
	phone.join(pc.create())
	pc.read("offer")
	phone.send(statsFrame)
	pc.reject("protocol")
	phone.reject("protocol")

	pc, phone = statsPair(t)
	pc.send(statsFrame)
	phone.reject("protocol")
	pc.reject("protocol")
}

func TestStatsDisconnectAndCancel(t *testing.T) {
	pc, phone := statsPair(t)
	pc.send(`{"type":"cancel"}`)
	phone.read("cancel")
	pc.read("cancel")
	pc, phone = statsPair(t)
	phone.CloseNow()
	pc.reject("disconnected")
}

func TestStatsSlowSenderAndFixedDeadline(t *testing.T) {
	b := &broker{active: 1, totals: make(map[string]aggregate)}
	pc := &peer{out: make(chan reply, 6)}
	phone := &peer{browser: true, out: make(chan reply, 6)}
	i := &invitation{stats: true, phase: "answered", sender: pc, receiver: phone, started: time.Now(), deadline: time.Now().Add(time.Second)}
	pc.pair, phone.pair = i, i
	defer b.disconnect(pc)
	b.receive(phone, message{Type: "applied"})
	deadline := i.deadline
	if deadline.Before(i.started.Add(time.Minute)) || deadline.After(time.Now().Add(time.Minute)) {
		t.Fatal("expected a one-minute diagnostic window")
	}
	sample, _ := parse([]byte(statsFrame))
	for range maxSamples {
		if !b.receive(phone, sample) {
			t.Fatal("a slow sender ended the session early")
		}
	}
	if i.deadline != deadline || len(pc.out) != cap(pc.out)-1 {
		t.Fatal("samples extended the session or filled the terminal slot")
	}
	i.deadline = time.Now().Add(-time.Second)
	if b.receive(phone, sample) || b.active != 0 || pc.pair != nil || phone.pair != nil {
		t.Fatal("expired session did not release both peers")
	}
	for len(pc.out) > 1 {
		<-pc.out
	}
	if terminal := <-pc.out; terminal.Code != "timeout" {
		t.Fatal("missing terminal reply")
	}
}
