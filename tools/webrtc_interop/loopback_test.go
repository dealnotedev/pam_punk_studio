package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestPionWireFixtures(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	dir := t.TempDir()
	report, err := run(ctx, 0, "", dir)
	if err != nil {
		t.Fatal(err)
	}
	if report.Bytes != 19 || report.Chunks != 2 {
		t.Fatalf("expected a full 16-byte message and a short tail, got %+v", report)
	}
	for _, name := range []string{"offer.sdp", "answer.sdp", "transfer.json"} {
		got, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			t.Fatal(err)
		}
		want, err := os.ReadFile(filepath.Join("../../packages/pam_punk_webrtc/test/fixtures/pion", name))
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(got, want) {
			t.Errorf("Pion output differs from %s. Inspect -fixtures output before updating the reference.", name)
		}
	}
}

func TestLoopbackFileAcrossWindows(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	data := make([]byte, windowBytes+4)
	for i := range data {
		data[i] = byte(i + i/chunkBytes)
	}
	path := filepath.Join(t.TempDir(), "sample.mp4")
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
	got, err := run(ctx, 0, path, "")
	if err != nil {
		t.Fatal(err)
	}
	want := result{Bytes: len(data), Chunks: windowBytes/chunkBytes + 1, SHA256: fmt.Sprintf("%x", sha256.Sum256(data))}
	if got != want {
		t.Fatalf("got %+v, want %+v", got, want)
	}
}

func TestInvalidSizeAndCancellation(t *testing.T) {
	for _, size := range []int{-1, 0, maxBytes + 1} {
		if _, err := run(t.Context(), size, "", ""); err == nil {
			t.Errorf("accepted invalid size %d", size)
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if _, err := run(ctx, 1, "", ""); !errors.Is(err, context.Canceled) {
		t.Fatalf("expected cancelled connection, got %v", err)
	}
}
